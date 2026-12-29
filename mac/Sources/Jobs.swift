// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit
import IOKit.ps
import UserNotifications

extension Notification.Name {
    static let jobsChanged = Notification.Name("SchijfcatalogusJobsChanged")
}

/// Indexeren op de achtergrond: schijven bij het insteken, en de Mac één keer per dag.
/// Er loopt altijd maar één taak tegelijk.
final class Jobs {
    static let shared = Jobs()
    private let queue = DispatchQueue(label: "be.fredraket.schijfcatalogus.index", qos: .utility)
    /// Kaarten apart: een kaart controleren mag niet wachten op het indexeren van een grote schijf.
    private let cardQueue = DispatchQueue(label: "be.fredraket.schijfcatalogus.card", qos: .userInitiated)
    private var cardCancel = false
    private(set) var cardStatus: String = ""
    private var cancelFlag = false
    private var presenceTimer: Timer?
    private var dailyTimer: Timer?
    private var pendingTimer: Timer?

    /// Wat er nu gebeurt (voor de menubalk), bv. "WERK SSD: 12.345 bestanden".
    private(set) var status: String = ""
    private(set) var running = false
    private(set) var percent: Int? = nil
    /// Schijven die klaar zijn en uitgeworpen mogen worden: naam -> plaats
    private(set) var readyToEject: [String: URL] = [:]
    private var queued: Set<String> = []

    // MARK: start

    func start() {
        appLog("App gestart, versie \(appVersion). Kaarten automatisch: \(Prefs.autoCard), schijven automatisch: \(Prefs.autoIndex)")
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(didMount(_:)), name: NSWorkspace.didMountNotification, object: nil)
        nc.addObserver(self, selector: #selector(didUnmount(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
        EjectGuard.shared.start()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        dailyTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in self?.dailyCheck() }
        pendingTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.sendPending() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { DiskWatcher.shared.refresh(); self.reportPresence() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { Staging.recover() }     // een kopie die niet afgemaakt is
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if Jobs.mountedCards().isEmpty { self.cleanupCards() } }
        presenceTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.reportPresence() }
        // een kaart die al in de Mac zat toen de app opstartte: ook inlezen
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard Prefs.autoCard else { return }
            for u in Jobs.mountedCards() { self?.checkCard(u) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.sendPending()
            self?.dailyCheck()
        }
        // schijven die al aangesloten waren toen de app opstartte
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.indexAlreadyMounted() }
    }

    /// Schijven die al aan de Mac hingen voor Free Space opstartte (of voor het welkomstscherm klaar was):
    /// nieuwe schijven inlezen, en gekende schijven als ze sinds de vorige keer veranderd zijn.
    func indexAlreadyMounted() {
        guard Prefs.autoIndex, Prefs.welcomed else { return }
        for u in Jobs.mountedDisks() {
            let name = Jobs.volumeName(u)
            if let p = Prefs.disk(name) {
                if p.mode != "auto" { continue }
                // gekend: alleen als er iets veranderde sinds de laatste keer inlezen
                guard let last = UserDefaults.standard.object(forKey: "indexed." + name) as? Date else {
                    UserDefaults.standard.set(Date(), forKey: "indexed." + name)     // eerste keer met deze versie: niet alles opnieuw
                    continue
                }
                let changed = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture
                if changed <= last { continue }
            }
            appLog("Schijf \(name): hing al aan de Mac bij het opstarten")
            volume(u, manual: false)
        }
    }

    // MARK: schijven

    @objc private func didMount(_ n: Notification) {
        guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
        if Volumes.isNetwork(url) { return appLog("Netwerkmap aangesloten, niets mee te doen: \(url.path)") }
        EjectGuard.shared.mounted(url)
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsReadOnlyKey, .volumeIsRootFileSystemKey, .volumeIsBrowsableKey]
        let v = try? url.resourceValues(forKeys: keys)
        appLog("Aangesloten: \(url.path) intern=\(String(describing: v?.volumeIsInternal)) lokaal=\(String(describing: v?.volumeIsLocal)) alleenLezen=\(String(describing: v?.volumeIsReadOnly)) kaart=\(Jobs.isCard(url)) geschikt=\(Jobs.eligible(url))")
        // even wachten: macOS is soms nog bezig met de schijf
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.volume(url, manual: false); DiskWatcher.shared.refresh(); self.reportPresence(); Staging.recover() }
    }

    @objc private func didUnmount(_ n: Notification) {
        guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
        // kaart eruit: uit de catalogus halen (de catalogus toont nooit bestanden van een kaart die er niet in zit)
        if let ci = cardImports.removeValue(forKey: url.lastPathComponent) {
            let target = ci.0, uuid = ci.1
            DispatchQueue.global(qos: .utility).async {
                self.removeCards(at: target, keep: nil, onlyUUID: uuid)
                DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.main.pushMounted() }
            }
        }
        readyToEject = readyToEject.filter { $0.value.standardizedFileURL != url.standardizedFileURL }
        changed()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { DiskWatcher.shared.refresh(); self.reportPresence() }
        // laatste kaart eruit: de werkkopie mag weer bijgewerkt worden vanuit Home Assistant
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if LocalServer.shared.pinned && Jobs.mountedCards().isEmpty {
                LocalServer.shared.pinned = false
                if let c = CatalogStore.shared.selected, c.keepLocal { SyncManager.shared.sync(c) }
            }
        }
    }

    /// Vrije plaats op het volume van deze map. macOS geeft bij externe schijven en kaarten (exFAT) voor
    /// "important usage" soms 0 terug; daarom de grootste van de twee waarden nemen.
    static func freeSpace(_ url: URL) -> Int64? {
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let a = v?.volumeAvailableCapacityForImportantUsage ?? 0
        let b = Int64(v?.volumeAvailableCapacity ?? 0)
        if v == nil { return nil }
        return max(a, b)
    }

    /// Schijven die nu aangesloten zijn en in aanmerking komen (voor het menu).
    static func mountedDisks() -> [URL] {
        return Volumes.local().filter { eligible($0) && !isCard($0) }
    }

    static func eligible(_ url: URL) -> Bool {
        if Volumes.isNetwork(url) { return false }
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeIsReadOnlyKey,
                                         .volumeIsRootFileSystemKey, .volumeIsBrowsableKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return false }
        if v.volumeIsRootFileSystem == true || v.volumeIsInternal == true { return false }
        if v.volumeIsLocal == false { return false }               // netwerkschijf
        if v.volumeIsReadOnly == true { return false }             // bv. een installatieschijf (dmg)
        if v.volumeIsBrowsable == false { return false }
        let fm = FileManager.default
        for tm in ["Backups.backupdb", ".timemachine", "Backups of"] {
            if fm.fileExists(atPath: url.appendingPathComponent(tm).path) { return false }   // Time Machine
        }
        return true
    }

    /// Een geheugenkaart van een camera (komt in een volgende versie).
    static func isCard(_ url: URL) -> Bool {
        if Volumes.isNetwork(url) { return false }                 // nooit een kaart, en de server kan weg zijn
        let fm = FileManager.default
        for m in ["DCIM", "PRIVATE", "AVCHD", "CONTENTS", "XDROOT", "MISC"] {
            if fm.fileExists(atPath: url.appendingPathComponent(m).path) { return true }
        }
        if let items = try? fm.contentsOfDirectory(atPath: url.path), items.contains(where: { $0.uppercased().hasSuffix(".RDM") }) {
            return true                                             // RED
        }
        return false
    }

    static func volumeName(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? url.lastPathComponent
    }

    /// Een schijf indexeren. manual: via het menu gevraagd (dan geen automatische regels).
    func volume(_ url: URL, manual: Bool) {
        // Kaarten eerst: de ingebouwde kaartlezer van een MacBook telt als "intern", en een kaart kan op slot staan.
        if Jobs.isCard(url) && Jobs.cardOK(url) {
            appLog("Kaart herkend: \(url.path) (automatisch: \(Prefs.autoCard))")
            if manual || Prefs.autoCard { checkCard(url) }
            return
        }
        guard Jobs.eligible(url) else {
            appLog("Overgeslagen (niet geschikt): \(url.path)")
            if manual { alert("Deze schijf kan niet geïndexeerd worden", "Het is een netwerkschijf, een Time Machine-schijf of een schijf die alleen gelezen kan worden.") }
            return
        }
        let name = Jobs.volumeName(url)
        if !manual {
            if !Prefs.autoIndex { return }
            if Prefs.disk(name)?.mode == "never" { return }
        }
        if queued.contains(name) { return }
        if !queued.isEmpty { appLog("Schijf \(name): wacht tot \(queued.sorted().joined(separator: ", ")) klaar is") }
        queued.insert(name)
        queue.async { self.runVolume(url, name: name, manual: manual) }
    }

    private func runVolume(_ url: URL, name: String, manual: Bool) {
        appLog("Schijf \(name): gestart")
        defer { appLog("Schijf \(name): gedaan") }
        defer { DispatchQueue.main.async { self.queued.remove(name) } }
        let store = CatalogStore.shared
        let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeLocalizedFormatDescriptionKey, .volumeUUIDStringKey])
        // de echte ID van de schijf, zodat twee schijven met dezelfde naam uit elkaar gehouden worden
        // (zonder volume-UUID, bv. sommige FAT-schijven: zoals vroeger op naam)
        let uuid = v?.volumeUUIDString.map { "vol:" + $0 } ?? ("web:" + name)
        var info: [String: Any] = ["uuid": uuid, "name": name, "is_mount": true,
                                   "fs": v?.volumeLocalizedFormatDescription.map { $0 as Any } ?? NSNull(),
                                   "capacity": v?.volumeTotalCapacity.map { $0 as Any } ?? NSNull(),
                                   "free": v?.volumeAvailableCapacity.map { $0 as Any } ?? NSNull(),
                                   "kind": NSNull()]
        var pref = Prefs.disk(name)
        var catalog: Catalog? = pref.flatMap { p in store.catalogs.first { $0.id == p.catalogID } }
        var newThumbs: Bool? = nil
        var decision = catalog == nil ? "new" : "same"
        var sameNameTip = false     // andere schijf met dezelfde naam: na het inlezen een tip tonen

        if !manual, pref?.mode == "ask" {
            let ok = onMain { self.confirm("\(name) indexeren?", "Deze schijf is net aangesloten.", yes: "Indexeren", no: "Nu niet") }
            if !ok { return }
        }

        if let c = catalog, let base = checkBase(c) {
            // bekende schijf: kijken of de catalogus ze nog kent
            if let r = try? API.post(base, "api/check", ["info": info]), let st = r["status"] as? String {
                if st == "known" { decision = "same" }
                else if st == "name_match" {
                    let cand = (r["candidate"] as? [String: Any]) ?? [:]
                    let other = Jobs.candidateUUID(base, cand)
                    if other?.hasPrefix("web:") == true {
                        // schijf uit een vorige versie, alleen op naam gekend: de echte ID wordt nu gekoppeld
                        appLog("Schijf \(name): ID gekoppeld aan de bestaande schijf in \(c.name)")
                        decision = "same"
                    } else if other != nil {
                        // andere ID: zeker een andere schijf met dezelfde naam, apart toevoegen
                        appLog("Schijf \(name): andere schijf met dezelfde naam als in \(c.name), apart toegevoegd")
                        decision = "new"
                        info["kind"] = cand["kind"] ?? NSNull()
                        sameNameTip = true
                    } else {
                        appLog("Schijf \(name): ID van \(name) in \(c.name) onbekend, wacht op antwoord in het venster")
                        let same = onMain { self.confirm("Is dit dezelfde schijf als \(name) in \(c.name)?",
                                                         "In \(c.name) staat al een schijf met de naam \(name). Kies Nee als dit een andere schijf is: ze komt er dan apart bij, als \(name) (2).",
                                                         yes: "Ja, dezelfde schijf", no: "Nee, een andere") }
                        decision = same ? "same" : "new"
                        sameNameTip = !same
                    }
                }
            }
        } else if catalog == nil {
            // nog niet gekend in de app: in de bereikbare catalogi zoeken
            setStatus("\(name): zoeken in welke catalogus deze schijf staat…")
            var found: [(Catalog, String, [String: Any])] = []
            for c in store.catalogs {
                guard let base = checkBase(c),
                      let r = try? API.post(base, "api/check", ["info": info]), let st = r["status"] as? String else { continue }
                found.append((c, st, (r["candidate"] as? [String: Any]) ?? [:]))
            }
            setStatus("")
            if let k = found.first(where: { $0.1 == "known" }) {
                catalog = k.0
                decision = "same"
            } else if let m = found.first(where: { $0.1 == "name_match" }), let mb = checkBase(m.0),
                      Jobs.candidateUUID(mb, m.2).map({ !$0.hasPrefix("web:") }) == true {
                // in die catalogus staat een andere schijf met dezelfde naam (andere ID): dit is een nieuwe schijf
                appLog("Schijf \(name): andere schijf met dezelfde naam als in \(m.0.name)")
                sameNameTip = true
            } else if let m = found.first(where: { $0.1 == "name_match" }) {
                appLog("Schijf \(name): naam bestaat al in \(m.0.name), wacht op antwoord in het venster")
                let same = onMain { self.confirm("Is dit \(name) uit de catalogus \(m.0.name)?",
                                                 "Er staat al een schijf met deze naam in \(m.0.name).", yes: "Ja, dezelfde schijf", no: "Nee, een andere") }
                if same { catalog = m.0; decision = "same" }
            }
            if catalog == nil {
                let reachable = found.map { $0.0 }
                guard !reachable.isEmpty else {
                    if manual { onMain { self.alert("Geen catalogus bereikbaar", "Om een nieuwe schijf toe te voegen moet de app verbonden zijn met Home Assistant.") } }
                    return
                }
                appLog("Schijf \(name): nieuwe schijf, wacht op antwoord in het venster")
                setStatus("\(name): nieuwe schijf, kies in het venster wat ermee moet gebeuren")
                guard let answer = onMain({ self.newDiskDialog(name: name, catalogs: reachable) }) else { return }
                if answer.never {
                    Prefs.setDisk(name, DiskPref(catalogID: answer.catalog.id, mode: "never"))
                    return
                }
                catalog = answer.catalog
                info["kind"] = answer.kind
                decision = "new"
                newThumbs = answer.thumbs
            }
            if let c = catalog {
                pref = DiskPref(catalogID: c.id, mode: pref?.mode ?? "auto", thumbs: newThumbs ?? pref?.thumbs)
                Prefs.setDisk(name, pref)
            }
        }
        guard let cat = catalog else { return }
        guard let user = ensureUser(cat) else { return }
        var fresh: [Entry] = []
        Prefs.setThumbsDone(name, false)       // na een nieuwe indexering kunnen er nieuwe bestanden zijn
        EjectGuard.shared.hold(url) {
            index(label: name, catalog: cat, info: info, user: user, decision: decision, ejectURL: url) {
                fresh = try Indexer.scan(url, progress: { files, bytes, _ in
                    self.setStatus("\(name): \(Jobs.num(files)) bestanden, \(Jobs.bytes(bytes))")
                }, cancelled: { self.cancelFlag || EjectGuard.shared.stops(url) })
                return fresh
            }
        }
        if EjectGuard.shared.stops(url) { return }
        DispatchQueue.main.async { DiskWatcher.shared.refresh() }
        if sameNameTip && !cancelFlag {
            notify("\(name): andere schijf met dezelfde naam",
                   "Ze staat apart in \(cat.name), met een nummer achter de naam. Tip: geef elke schijf een eigen naam en zet die op een label op de schijf.")
        }
        if !cancelFlag { UserDefaults.standard.set(Date(), forKey: "indexed." + name) }
        if !fresh.isEmpty && !cancelFlag { say("\(name) is ingelezen: \(Jobs.num(fresh.filter { !$0.isDir }.count)) bestanden") }
        if !fresh.isEmpty && !cancelFlag { ThumbJobs.shared.readPlaces(url, name: name, entries: fresh) }
        if Prefs.disk(name)?.thumbs == true && !cancelFlag {
            DispatchQueue.main.async { ThumbJobs.shared.start(url, name: name) }
        }
    }

    /// Waar opzoeken welke schijf dit is: Home Assistant, of anders de werkkopie op deze Mac.
    private func checkBase(_ c: Catalog) -> URL? {
        if let b = c.baseURL, API.reachable(b) { return b }
        guard c.keepLocal else { return nil }
        return DispatchQueue.main.sync { LocalServer.shared.url(for: c.id) }
    }

    // MARK: geheugenkaarten

    /// Kaarten die nu aangesloten zijn (voor het menu).
    static func mountedCards() -> [URL] {
        return Volumes.local().filter { cardOK($0) && isCard($0) }
    }

    /// Een kaart mag ook in de ingebouwde kaartlezer zitten (telt als intern) of op slot staan.
    static func cardOK(_ url: URL) -> Bool {
        if Volumes.isNetwork(url) { return false }
        guard let v = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsRootFileSystemKey]) else { return false }
        return v.volumeIsRootFileSystem != true && v.volumeIsLocal != false && url.path.hasPrefix("/Volumes/")
    }

    /// Kaarten die nu in de catalogus staan: naam -> (catalogus, uuid). Bij uitwerpen worden ze er weer uit gehaald.
    private var cardImports: [String: (URL, String)] = [:]

    func checkCard(_ url: URL) {
        // naam van de map onder /Volumes: twee Canon-kaarten tegelijk heten "EOS_DIGITAL" en "EOS_DIGITAL 1"
        let name = url.lastPathComponent
        let key = "#kaart:" + name
        if queued.contains(key) { return }
        queued.insert(key)
        appLog("Kaart \(name): in de rij gezet")
        cardQueue.async { EjectGuard.shared.hold(url) {
            defer { DispatchQueue.main.async { self.queued.remove(key) } }
            self.cardCancel = false
            let setCard: (String) -> Void = { t in DispatchQueue.main.async { self.cardStatus = t; self.changed() } }
            defer { setCard("") }
            // Kaarten bij voorkeur lokaal: uit de kopie van de catalogus op deze Mac (snel, ook zonder Home Assistant).
            let store = CatalogStore.shared
            guard let cat = store.selected else { return }
            var base: URL? = nil
            var local = false
            if cat.keepLocal && store.hasLocalCopy(cat.id) {
                let sem = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { LocalServer.shared.ensure(cat) { u in base = u; sem.signal() } }
                sem.wait()
                local = base != nil
            }
            if base == nil { base = DispatchQueue.main.sync(execute: { (NSApp.delegate as? AppDelegate)?.main.activeURL }) }
            guard let target = base else {
                self.notify("Kaart \(name)", "Geen catalogus beschikbaar: verbind met Home Assistant, of bewaar een kopie op deze Mac.")
                return
            }
            if local { DispatchQueue.main.sync { LocalServer.shared.pinned = true } }
            let progress: (String) -> Void = { t in setCard(t.isEmpty ? "" : "Kaart \(name): \(t)") }
            do {
                appLog("Kaart \(name): inlezen gestart (\(local ? "lokaal op deze Mac" : "via Home Assistant"))")
                progress("inlezen…")
                let entries = try Indexer.scan(url, skipDirs: Indexer.cardSkip, progress: { n, _, _ in progress("\(Jobs.num(n)) bestanden") }, cancelled: { self.cardCancel || EjectGuard.shared.stops(url) })
                let user = Prefs.userName ?? "?"
                // grootte en vrije plaats van de kaart (om te zien of ze bijna vol is)
                let rv = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
                // elke kaart apart herkennen (alle Canon-kaarten heten EOS_DIGITAL): het volume-ID verandert bij elke formattering
                let vid = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? name
                let uuid = "kaart:" + vid
                // een vorige kaart met dezelfde naam eerst weghalen, zodat je nooit bestanden van een andere kaart ziet
                self.removeCards(at: target, keep: uuid, onlyName: name)
                DispatchQueue.main.sync { self.cardImports[name] = (target, uuid) }
                let info: [String: Any] = ["uuid": uuid, "name": name, "kind": "kaart", "is_mount": true,
                                           "fs": NSNull(), "capacity": (rv?.volumeTotalCapacity).map { $0 as Any } ?? NSNull(),
                                           "free": (rv?.volumeAvailableCapacity).map { $0 as Any } ?? NSNull()]
                let chunk = 20_000
                let n = (entries.count + chunk - 1) / chunk
                _ = try API.upload(target, info: info, user: user, decision: "new", chunks: n, chunk: { i in
                    entries[(i * chunk)..<min((i + 1) * chunk, entries.count)].map { $0.row }
                }, progress: { _ in }, cancelled: { self.cardCancel || EjectGuard.shared.stops(url) })
                appLog("Kaart \(name): \(entries.count) items ingelezen")
                // wachten tot er uitgerekend is wat al ergens staat (meestal een paar seconden)
                for _ in 0..<30 {
                    if let st = try? API.get(target, "api/status"), let bg = st["bg"] as? [String: Any], (bg["running"] as? Bool) == false { break }
                    Thread.sleep(forTimeInterval: 0.5)
                }
                // sterren en sleuteltjes uit de camera (ook naar Home Assistant, zodat ze bij de kopieën zichtbaar zijn)
                progress("sterren lezen…")
                var rTargets = [target]
                if local, let b = cat.baseURL, API.reachable(b) { rTargets.append(b) }
                CameraRating.send(url, entries: entries, to: rTargets, cancelled: { self.cardCancel || EjectGuard.shared.stops(url) })
                DispatchQueue.main.async {
                    let main = (NSApp.delegate as? AppDelegate)?.main
                    main?.openCard(name)
                }
                if let r = try? API.post(target, "api/check", ["info": info]), let cand = r["candidate"] as? [String: Any],
                   let id = cand["id"] as? Int, let d = try? API.get(target, "api/disks"),
                   let list = d["list"] as? [[String: Any]], let me = list.first(where: { ($0["id"] as? Int) == id }) {
                    let files = me["root_files"] as? Int ?? 0, ok = me["root_elsewhere_files"] as? Int ?? 0
                    self.notify("Kaart \(name)", files - ok > 0 ? "\(Jobs.num(files - ok)) bestanden staan nog nergens anders." : "Alles staat al op een andere schijf.")
                }
                let items = CardCheck.mediaItems(url, entries: entries)
                let ha = local ? [cat.baseURL].compactMap { $0 } : []
                CardCheck.thumbs(url, items: items, writable: [target], show: { _, _ in }, status: progress,
                                 cancelled: { self.cardCancel || EjectGuard.shared.stops(url) }, later: ha)
            } catch is CancelledError {
                appLog("Kaart \(name): gestopt")
            } catch {
                appLog("Kaart \(name): fout \(error)")
                self.notify("Kaart \(name): inlezen mislukt", error.localizedDescription)
            }
        } }
    }

    // MARK: de Mac zelf

    func indexMac(manual: Bool, fromMenu: Bool = false) {
        if queued.contains("#mac") {
            if fromMenu { say("Deze Mac wordt al bijgewerkt") }
            return
        }
        if fromMenu { setStatus("Deze Mac bijwerken…") }
        queued.insert("#mac")
        queue.async {
            defer { DispatchQueue.main.async { self.queued.remove("#mac") } }
            self.runMac(manual: manual, fromMenu: fromMenu)
        }
    }

    private func dailyCheck() {
        guard Prefs.macDaily, Prefs.welcomed, !running, Jobs.onACPower() else { return }
        if let last = Prefs.lastMacIndex, Date().timeIntervalSince(last) < 20 * 3600 { return }
        indexMac(manual: false)
    }

    static func onACPower() -> Bool {
        guard let t = IOPSGetProvidingPowerSourceType(nil) else { return true }
        return (t.takeUnretainedValue() as String) == "AC Power"
    }

    private func runMac(manual: Bool, fromMenu: Bool = false) {
        if Prefs.macIndexOff {
            appLog("Mac bijwerken overgeslagen: deze Mac wordt niet ingelezen (alleen live getoond)")
            if fromMenu { onMain { self.alert("Deze Mac wordt niet ingelezen", "In het menu bij Deze Mac staat \"Niet inlezen (alleen live tonen)\". Kies daar een catalogus als je ze toch wil laten inlezen.") } }
            return
        }
        appLog("Mac bijwerken gestart (\(manual ? "met de hand" : "dagelijks"))")
        defer { appLog("Mac bijwerken gedaan"); if !running { setStatus("") } }
        let store = CatalogStore.shared
        // in welke catalogus staat deze Mac?
        var cat = Prefs.macCatalogID.flatMap { id in store.catalogs.first { $0.id == id } }
        if cat == nil { cat = store.catalogs.first { $0.keepLocal } ?? store.selected }
        guard let c = cat, let base = c.baseURL else { return }
        let online = API.reachable(base)
        if !online && !manual { return }                  // dagelijkse update: wachten tot we verbonden zijn
        // Macs alleen inlezen als de catalogus dat toelaat (Teaminstellingen: "Macs inlezen en overal tonen")
        if !c.isLocalOnly, online, let t = try? API.get(base, "api/team"), (t["share_macs"] as? Bool) != true {
            appLog("Mac bijwerken overgeslagen: in \(c.name) worden Macs niet ingelezen, de Mac wordt alleen live getoond")
            if fromMenu { onMain { self.alert("Deze Mac wordt niet ingelezen", "In \(c.name) staat \"Macs inlezen en overal tonen\" uit. Je eigen Mac zie je live in de app. Zet het aan via Teaminstellingen als je alleen werkt en je Mac ook op andere toestellen wil zien.") } }
            return
        }
        var name = Prefs.macName
        var folders: [[String: Any]] = [["name": "Desktop", "label": "Bureaublad", "startIn": "desktop"],
                                         ["name": "Documents", "label": "Documenten", "startIn": "documents"]]
        // de lijst met Macs: van Home Assistant, of anders uit de werkkopie op deze Mac
        // Wacht er nog een wijziging (bv. een map die net toegevoegd is), dan heeft de werkkopie de juiste lijst.
        let localList = c.keepLocal && pendingCount(c) > 0 ? DispatchQueue.main.sync { LocalServer.shared.url(for: c.id) } : nil
        let listBase: URL? = localList ?? (online ? base : (c.keepLocal ? DispatchQueue.main.sync { LocalServer.shared.url(for: c.id) } : nil))
        if name == nil && listBase == nil {
            // zonder lijst geen nieuwe naam verzinnen (anders komt dezelfde Mac er twee keer in)
            appLog("Mac bijwerken: naam onbekend en geen catalogus bereikbaar, overgeslagen")
            if manual { onMain { self.alert("Even geduld", "Verbind eerst met \(c.name), zodat de app kan zien welke Mac dit is.") } }
            return
        }
        if let lb = listBase, let r = try? API.get(lb, "api/disks"), let list = r["list"] as? [[String: Any]] {
            let macs = list.filter { ($0["kind"] as? String) == "intern" }
            if name == nil {
                if macs.count == 1 { name = macs[0]["name"] as? String }
                else if macs.count > 1 {
                    let names = macs.compactMap { $0["name"] as? String }
                    name = onMain { self.choose("Welke Mac is dit?", "In de catalogus \(c.name) staan meerdere Macs.", names) }
                    if name == nil { return }
                }
            }
            if let me = macs.first(where: { ($0["name"] as? String) == name }),
               let fs = me["folders"] as? String, let data = fs.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !arr.isEmpty {
                folders = arr
            }
        }
        let macName = name ?? (Host.current().localizedName ?? "Mac")
        Prefs.macName = macName
        Prefs.macCatalogID = c.id
        guard let user = ensureUser(c) else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let info: [String: Any] = ["uuid": "mac:" + macName, "name": macName, "kind": "intern", "is_mount": true,
                                   "fs": NSNull(), "capacity": NSNull(), "free": NSNull(), "folders": folders]
        var fresh: [Entry] = []
        index(label: macName, catalog: c, info: info, user: user, decision: "new", ejectURL: nil) {
            var parts: [(String, [Entry])] = []
            for f in folders {
                guard let fname = f["name"] as? String else { continue }
                let u = home.appendingPathComponent(fname, isDirectory: true)
                guard FileManager.default.fileExists(atPath: u.path) else { continue }
                let label = (f["label"] as? String) ?? fname
                let part = try Indexer.scan(u, progress: { files, bytes, _ in
                    self.setStatus("\(macName) (\(label)): \(Jobs.num(files)) bestanden, \(Jobs.bytes(bytes))")
                }, cancelled: { self.cancelFlag })
                parts.append((fname, part))
            }
            fresh = Indexer.merge(parts)
            return fresh
        }
        if !fresh.isEmpty && !cancelFlag { say("\(macName) is bijgewerkt: \(Jobs.num(fresh.filter { !$0.isDir }.count)) bestanden") }
        if !fresh.isEmpty && !cancelFlag { ThumbJobs.shared.readPlaces(home, name: macName, entries: fresh) }
        Prefs.lastMacIndex = Date()
    }

    // MARK: inlezen en versturen

    private func index(label: String, catalog: Catalog, info: [String: Any], user: String, decision: String,
                       ejectURL: URL?, scan: () throws -> [Entry]) {
        cancelFlag = false
        DispatchQueue.main.sync { running = true; percent = nil }
        setStatus("\(label): inlezen…")
        defer {
            DispatchQueue.main.sync { running = false; percent = nil }
            setStatus("")
        }
        let entries: [Entry]
        do { entries = try scan() } catch is CancelledError {
            if let u = ejectURL, EjectGuard.shared.stops(u) {
                appLog("\(label): uitgeworpen tijdens het inlezen, niets gewijzigd (de volgende keer opnieuw)")
                return
            }
            notify("\(label): gestopt", "Er werd niets gewijzigd in de catalogus.")
            return
        } catch {
            notify("\(label): inlezen mislukt", error.localizedDescription)
            return
        }
        let files = entries.filter { !$0.isDir }.count
        if files == 0 && decision == "new" {
            notify("\(label) is leeg", "Een lege nieuwe schijf wordt niet toegevoegd.")
            return
        }
        guard let base = catalog.baseURL else { return }
        if catalog.keepLocal {
            // Op deze Mac werken: eerst de werkkopie bijwerken (meteen zichtbaar), dan via de wachtrij naar Home Assistant.
            updateLocal(catalog: catalog, label: label, info: info, user: user, decision: decision, entries: entries)
            savePending(catalog: catalog, label: label, info: info, user: user, decision: decision, entries: entries)
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.main.reloadIfShowing(catalog.id) }
            if let u = ejectURL { DispatchQueue.main.async { self.readyToEject[label] = u; self.changed() } }
            if API.reachable(base) {
                sendPendingNow()
            } else {
                notify("\(label) ingelezen", "\(catalog.name) is nu niet bereikbaar. Het staat al in de catalogus op deze Mac en wordt doorgegeven zodra er verbinding is.")
            }
            return
        }
        if !API.reachable(base) {
            updateLocal(catalog: catalog, label: label, info: info, user: user, decision: decision, entries: entries)
            savePending(catalog: catalog, label: label, info: info, user: user, decision: decision, entries: entries)
            notify("\(label) ingelezen", "\(catalog.name) is nu niet bereikbaar. De gegevens worden doorgestuurd zodra er verbinding is.")
            if let u = ejectURL { DispatchQueue.main.async { self.readyToEject[label] = u; self.changed() } }
            return
        }
        do {
            setStatus("\(label): versturen naar \(catalog.name)…")
            let chunk = 20_000
            let n = (entries.count + chunk - 1) / chunk
            let r = try API.upload(base, info: info, user: user, decision: decision, chunks: n, chunk: { i in
                entries[(i * chunk)..<min((i + 1) * chunk, entries.count)].map { $0.row }
            }, progress: { p in
                DispatchQueue.main.async { self.percent = Int(p * 100) }
                self.setStatus(Jobs.sendText(label, "versturen", p, catalog))
            }, cancelled: { self.cancelFlag })
            updateLocal(catalog: catalog, label: label, info: info, user: user, decision: decision, entries: entries)
            finished(label: label, catalog: catalog, result: r, ejectURL: ejectURL)
        } catch is CancelledError {
            notify("\(label): gestopt", "Er werd niets gewijzigd in de catalogus.")
        } catch {
            notify("\(label): versturen mislukt", error.localizedDescription)
        }
    }

    /// Draait de kopie op deze Mac (bv. omdat er een kaart getoond wordt), dan ook die meteen bijwerken,
    /// zodat de bolletjes op de kaart meteen kloppen.
    private func updateLocal(catalog: Catalog, label: String, info: [String: Any], user: String, decision: String, entries: [Entry]) {
        guard let local = DispatchQueue.main.sync(execute: { LocalServer.shared.url(for: catalog.id) }) else { return }
        let chunk = 20_000
        let n = (entries.count + chunk - 1) / chunk
        do {
            _ = try API.upload(local, info: info, user: user, decision: decision, chunks: n, chunk: { i in
                entries[(i * chunk)..<min((i + 1) * chunk, entries.count)].map { $0.row }
            }, progress: { _ in }, cancelled: { false }, localUpdate: true)
            appLog("\(label): ook de kopie op deze Mac bijgewerkt")
        } catch {
            appLog("\(label): kopie op deze Mac bijwerken mislukt: \(error)")
        }
    }

    private func finished(label: String, catalog: Catalog, result r: [String: Any], ejectURL: URL?, sync: Bool = true) {
        var text = "\(Jobs.num(r["files"] as? Int ?? 0)) bestanden"
        if let ch = r["changes"] as? [String: Any] {
            let nieuw = ch["nieuw"] as? Int ?? 0, weg = ch["verwijderd"] as? Int ?? 0, verpl = ch["verplaatst"] as? Int ?? 0
            text += nieuw + weg + verpl == 0 ? ", geen wijzigingen" : ": \(nieuw) nieuw, \(weg) verwijderd, \(verpl) verplaatst"
        } else {
            text += ", eerste keer"
        }
        notify("\(label) bijgewerkt in \(catalog.name)", text + (ejectURL != nil ? ". Klaar om uit te werpen." : ""))
        DispatchQueue.main.async {
            if let u = ejectURL { self.readyToEject[label] = u }
            self.changed()
            if sync && catalog.keepLocal { SyncManager.shared.sync(catalog) }
            (NSApp.delegate as? AppDelegate)?.main.reloadIfShowing(catalog.id)
            NotificationCenter.default.post(name: .jobsChanged, object: nil)
        }
    }

    func cancel() { cancelFlag = true; cardCancel = true; Offload.shared.cancel() }

    func eject(_ name: String) {
        guard let u = readyToEject[name] else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: u)
            readyToEject.removeValue(forKey: name)
            changed()
        } catch {
            alert("\(name) kan niet uitgeworpen worden", "Een programma gebruikt de schijf nog (bv. Finder, Premiere of Resolve). Sluit dat en probeer opnieuw.")
        }
    }

    /// Kaarten uit een catalogus halen. onlyUUID: alleen die kaart; onlyName: alle kaarten met die naam behalve keep;
    /// zonder beide: alle kaarten die nu niet in deze Mac zitten (opruimen bij het starten).
    func removeCards(at base: URL, keep: String?, onlyUUID: String? = nil, onlyName: String? = nil) {
        guard let r = try? API.get(base, "api/disks"), let list = r["list"] as? [[String: Any]] else { return }
        let mounted = Set(Jobs.mountedCards().map { $0.lastPathComponent })
        for d in list where (d["kind"] as? String) == "kaart" {
            guard let id = d["id"] as? Int else { continue }
            let uuid = d["uuid"] as? String, nm = d["name"] as? String ?? ""
            if let k = keep, uuid == k { continue }
            if let u = onlyUUID, uuid != u { continue }
            if let n = onlyName, nm != n { continue }
            if onlyUUID == nil && onlyName == nil && mounted.contains(nm) { continue }
            _ = try? API.post(base, "api/delete_disk", ["disk": id])
            appLog("Kaart \(nm) uit de catalogus gehaald")
        }
    }

    /// Bij het starten: kaarten die niet meer in de Mac zitten uit de geopende catalogus halen.
    func cleanupCards() {
        guard let base = (NSApp.delegate as? AppDelegate)?.main.activeURL else { return }
        DispatchQueue.global(qos: .utility).async { self.removeCards(at: base, keep: nil) }
    }

    /// Home Assistant laten weten welke schijven nu aan deze Mac hangen (groen bolletje in de browser).
    func reportPresence() {
        let names = (Jobs.mountedDisks() + Jobs.mountedCards()).map { Jobs.volumeName($0) }
        let mac = Prefs.macName ?? Host.current().localizedName ?? "Mac"
        let bases = CatalogStore.shared.catalogs.compactMap { $0.baseURL }
        DispatchQueue.global(qos: .utility).async {
            var others: [String: String] = [:]
            for b in bases where API.reachable(b) {
                _ = try? API.post(b, "api/presence", ["mac": mac, "disks": names])
                // en omgekeerd: welke schijven hangen aan een andere Mac?
                if let r = try? API.get(b, "api/disks", timeout: 10), let list = r["list"] as? [[String: Any]] {
                    for d in list {
                        if let n = d["name"] as? String, let m = d["online_mac"] as? String, !m.isEmpty, m != mac { others[n] = m }
                    }
                }
            }
            DispatchQueue.main.async {
                if others != self.othersOnline { self.othersOnline = others; self.changed() }
            }
        }
    }

    /// Schijven die nu aan een andere Mac hangen: naam -> naam van die Mac.
    private(set) var othersOnline: [String: String] = [:]

    /// Uitwerpknop in de zijbalk: een aangesloten schijf of kaart uitwerpen, net als in de Finder.
    func ejectVolume(_ name: String) {
        let vols = Volumes.local()
        let found = readyToEject[name] ?? vols.first(where: { u in
            u.path.hasPrefix("/Volumes/") && (u.lastPathComponent == name || (try? u.resourceValues(forKeys: [.volumeNameKey]).volumeName) == name)
        })
        guard let u = found else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: u)
                appLog("\(name) uitgeworpen")
                DispatchQueue.main.async { self.readyToEject.removeValue(forKey: name); self.changed() }
            } catch {
                DispatchQueue.main.async {
                    self.alert("\(name) kan niet uitgeworpen worden", "Een programma gebruikt de schijf nog (bv. Finder, Premiere of Resolve), of de app is ze nog aan het inlezen. Sluit dat en probeer opnieuw.")
                }
            }
        }
    }

    // MARK: offline: bewaren en later doorsturen

    private func pendingDir(_ c: Catalog) -> URL {
        let u = CatalogStore.shared.folder(for: c.id).appendingPathComponent("wachtrij", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func savePending(catalog: Catalog, label: String, info: [String: Any], user: String, decision: String, entries: [Entry]) {
        let safe = label.replacingOccurrences(of: "/", with: "_")
        let dir = pendingDir(catalog).appendingPathComponent(safe, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)                 // oudere versie van dezelfde schijf vervangen
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let chunk = 20_000
        var i = 0, k = 0
        while i < entries.count {
            let rows = entries[i..<min(i + chunk, entries.count)].map { $0.row }
            if let data = try? JSONSerialization.data(withJSONObject: rows) {
                try? data.write(to: dir.appendingPathComponent(String(format: "deel-%04d.json", k)))
            }
            i += chunk
            k += 1
        }
        let meta: [String: Any] = ["info": info, "user": user, "decision": decision, "label": label, "parts": k,
                                   "time": Date().timeIntervalSince1970]
        if let data = try? JSONSerialization.data(withJSONObject: meta) {
            try? data.write(to: dir.appendingPathComponent("meta.json"))
        }
        changed()
    }

    func pendingCount() -> Int {
        CatalogStore.shared.catalogs.reduce(0) { $0 + pendingCount($1) }
    }

    static func isDir(_ u: URL) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: u.path, isDirectory: &d) && d.boolValue
    }

    func pendingCount(_ c: Catalog) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: pendingDir(c).path)) ?? [])
            .filter { !$0.hasPrefix(".") && !$0.hasSuffix(".tmp") }.count
    }

    /// Tekst tijdens het doorgeven. Bij 100% is alles verstuurd, maar de catalogus moet het dan nog verwerken: bij een
    /// grote schijf duurt dat op een Pi meer dan een minuut. Zeg dat, anders lijkt het vast te zitten.
    static func sendText(_ label: String, _ what: String, _ p: Double, _ c: Catalog) -> String {
        p < 1 ? "\(label): \(what) \(Int(p * 100))%"
              : "\(label): alles verstuurd, \(c.isLocalOnly ? "de catalogus" : "Home Assistant") verwerkt het nog…"
    }

    /// Bezig met doorgeven aan Home Assistant?
    private(set) var sending = false

    /// Alles in de wachtrij doorgeven aan Home Assistant, in de volgorde waarin het gebeurde:
    /// indexeringen (mappen) en kleine wijzigingen (op-*.json). Daarna de nieuwste catalogus ophalen.
    func sendPending() {
        queue.async { self.sendPendingNow() }
    }

    /// Alleen aanroepen op `queue`.
    private func sendPendingNow() {
        for c in CatalogStore.shared.catalogs {
            let root = self.pendingDir(c)
            let items = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
                .filter { !$0.lastPathComponent.hasPrefix(".") && !$0.lastPathComponent.hasSuffix(".tmp") }
            guard !items.isEmpty, let base = c.baseURL, API.reachable(base) else { continue }
            DispatchQueue.main.sync { self.sending = true; self.running = true }
            var sent = 0, failed = false
            // volgorde: tijdstip uit meta.json of uit het op-bestand
            let ordered = items.map { u -> (URL, Double) in
                let f = Jobs.isDir(u) ? u.appendingPathComponent("meta.json") : u
                let t = (try? Data(contentsOf: f)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["time"] as? Double
                return (u, t ?? 0)
            }.sorted { $0.1 < $1.1 }.map { $0.0 }
            var haDisks: [[String: Any]]? = nil
            for item in ordered {
                if failed { break }
                if !Jobs.isDir(item) {
                    // kleine wijziging
                    guard let d = try? Data(contentsOf: item),
                          let rec = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                          let op = rec["op"] as? String, var body = rec["body"] as? [String: Any] else {
                        try? FileManager.default.removeItem(at: item)
                        continue
                    }
                    if let disk = rec["disk"] as? [String: Any] {
                        // schijf-id's verschillen tussen de Mac en Home Assistant: opzoeken op uuid, anders op naam
                        if haDisks == nil { haDisks = (try? API.get(base, "api/disks"))?["list"] as? [[String: Any]] ?? [] }
                        let byUUID = haDisks?.first(where: { ($0["uuid"] as? String) == (disk["uuid"] as? String) })
                        let match = byUUID ?? haDisks?.first(where: { ($0["name"] as? String) == (disk["name"] as? String) })
                        guard let id = match?["id"] as? Int else {
                            appLog("\(c.name): \(op) overgeslagen, schijf \((disk["name"] as? String) ?? "?") niet gevonden")
                            try? FileManager.default.removeItem(at: item)
                            continue
                        }
                        body["disk"] = id
                    }
                    do {
                        _ = try API.post(base, String(op.dropFirst()), body)
                        try? FileManager.default.removeItem(at: item)
                        appLog("\(c.name): \(op) doorgegeven")
                        sent += 1
                        if op == "/api/delete_disk" { haDisks = nil }
                    } catch let e as APIError {
                        appLog("\(c.name): \(op) geweigerd: \(e.message)")
                        try? FileManager.default.removeItem(at: item)      // Home Assistant zegt nee: niet blijven proberen
                    } catch {
                        failed = true
                    }
                    continue
                }
                // een indexering
                let dir = item
                let metaURL = dir.appendingPathComponent("meta.json")
                if !FileManager.default.fileExists(atPath: metaURL.path) {
                    // wordt misschien nog geschreven: pas na 10 minuten als kapot beschouwen
                    let made = (try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
                    if Date().timeIntervalSince(made) > 600 { try? FileManager.default.removeItem(at: dir) }
                    continue
                }
                guard let md = try? Data(contentsOf: metaURL),
                      let meta = try? JSONSerialization.jsonObject(with: md) as? [String: Any],
                      let info = meta["info"] as? [String: Any], let user = meta["user"] as? String,
                      let decision = meta["decision"] as? String, let parts = meta["parts"] as? Int else {
                    try? FileManager.default.removeItem(at: dir)
                    continue
                }
                let label = meta["label"] as? String ?? (info["name"] as? String ?? "?")
                self.setStatus("\(label): doorgeven aan \(c.name)…")
                do {
                    let r = try API.upload(base, info: info, user: user, decision: decision, chunks: parts, chunk: { i in
                        let data = try Data(contentsOf: dir.appendingPathComponent(String(format: "deel-%04d.json", i)))
                        return (try JSONSerialization.jsonObject(with: data) as? [[Any]]) ?? []
                    }, progress: { p in self.setStatus(Jobs.sendText(label, "doorgeven aan \(c.name)", p, c)) }, cancelled: { false })
                    try? FileManager.default.removeItem(at: dir)
                    haDisks = nil
                    sent += 1
                    self.finished(label: label, catalog: c, result: r, ejectURL: nil, sync: false)
                } catch let e as APIError {
                    self.notify("\(label): doorgeven mislukt", e.message)
                    try? FileManager.default.removeItem(at: dir)
                } catch {
                    self.notify("\(label): doorgeven mislukt", "Wordt later opnieuw geprobeerd. (\(error.localizedDescription))")
                    failed = true
                }
            }
            DispatchQueue.main.sync { self.sending = false; self.running = false }
            self.setStatus("")
            if sent > 0 {
                appLog("\(c.name): \(sent) wijziging(en) doorgegeven")
                SyncManager.shared.wantFresh(c.id)
            }
            if !failed && self.pendingCount(c) == 0 {
                DispatchQueue.main.async { SyncManager.shared.sync(c) }
            }
            self.changed()
        }
    }

    // MARK: vragen aan de gebruiker

    /// "Wie ben je?" wordt één keer gevraagd en dan onthouden.
    private func ensureUser(_ c: Catalog) -> String? {
        if let u = Prefs.userName, !u.isEmpty { return u }
        var users: [String] = []
        if let base = c.baseURL, let st = try? API.get(base, "api/status") { users = st["users"] as? [String] ?? [] }
        let u = onMain { self.choose("Wie ben je?", "Bij elke indexering wordt bijgehouden wie het deed. Dit wordt maar één keer gevraagd.", users, allowOther: true) }
        if let u = u, !u.isEmpty { Prefs.userName = u }
        return u
    }

    struct NewDiskAnswer { let catalog: Catalog; let kind: String; let never: Bool; var thumbs = false }

    private func newDiskDialog(name: String, catalogs: [Catalog]) -> NewDiskAnswer? {
        let cat = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        for c in catalogs { cat.addItem(withTitle: c.name) }
        if let i = catalogs.firstIndex(where: { $0.id == CatalogStore.shared.selectedID }) { cat.selectItem(at: i) }
        let kind = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 220, height: 26), pullsDown: false)
        kind.addItems(withTitles: ["SSD (werkschijf)", "HDD (archief)"])
        let thumbs = NSButton(checkboxWithTitle: "Miniaturen maken (op de achtergrond, na het indexeren)", target: nil, action: nil)
        thumbs.state = .on
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Catalogus"), cat],
                                      [NSTextField(labelWithString: "Type"), kind],
                                      [NSGridCell.emptyContentView, thumbs]])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.frame = NSRect(x: 0, y: 0, width: 420, height: 92)
        let a = NSAlert()
        a.messageText = "Nieuwe schijf: \(name)"
        a.informativeText = "Deze schijf staat nog in geen enkele catalogus. Waar hoort ze bij?"
        a.accessoryView = grid
        a.addButton(withTitle: "Indexeren")
        a.addButton(withTitle: "Nu niet")
        a.addButton(withTitle: "Nooit voor deze schijf")
        NSApp.activate(ignoringOtherApps: true)
        let r = a.runModal()
        let c = catalogs[max(0, cat.indexOfSelectedItem)]
        if r == .alertThirdButtonReturn { return NewDiskAnswer(catalog: c, kind: "", never: true) }
        guard r == .alertFirstButtonReturn else { return nil }
        return NewDiskAnswer(catalog: c, kind: kind.indexOfSelectedItem == 0 ? "ssd" : "hdd", never: false, thumbs: thumbs.state == .on)
    }

    private func choose(_ title: String, _ text: String, _ options: [String], allowOther: Bool = false) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        var field: NSTextField? = nil
        var pop: NSPopUpButton? = nil
        if options.isEmpty {
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
            a.accessoryView = f
            field = f
        } else {
            let p = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 240, height: 26), pullsDown: false)
            p.addItems(withTitles: options)
            a.accessoryView = p
            pop = p
        }
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annuleren")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        if let f = field { return f.stringValue.trimmingCharacters(in: .whitespaces) }
        return pop?.titleOfSelectedItem
    }

    /// ID van de schijf in de catalogus met dezelfde naam. "web:..." = nog alleen op naam gekend
    /// (van voor de echte volume-ID). nil = niet op te vragen.
    static func candidateUUID(_ base: URL, _ cand: [String: Any]) -> String? {
        guard let id = cand["id"] as? Int,
              let list = (try? API.get(base, "api/disks"))?["list"] as? [[String: Any]],
              let d = list.first(where: { ($0["id"] as? Int) == id }) else { return nil }
        return d["uuid"] as? String
    }

    private func confirm(_ title: String, _ text: String, yes: String, no: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: yes)
        a.addButton(withTitle: no)
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertFirstButtonReturn
    }

    private func alert(_ title: String, _ text: String) {
        let show = {
            let a = NSAlert()
            a.messageText = title
            a.informativeText = text
            a.runModal()
        }
        if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
    }

    private func onMain<T>(_ f: @escaping () -> T) -> T {
        if Thread.isMainThread { return f() }
        var out: T!
        DispatchQueue.main.sync { out = f() }
        return out
    }

    // MARK: status en meldingen

    /// Kort bericht in het venster (verdwijnt vanzelf). Alleen op de hoofdthread lezen.
    private(set) var said: (id: Int, text: String) = (0, "")
    func say(_ text: String) {
        DispatchQueue.main.async {
            self.said = (self.said.id + 1, text)
            self.changed()
        }
    }

    /// Wat er bezig is, voor de pagina: inlezen (duidelijk zichtbaar) en toestel en plaats lezen (rustig onderaan).
    func pageState() -> [String: Any] {
        ["job": status, "back": ThumbJobs.shared.placeStatus, "said": said.text, "sid": said.id]
    }

    private func setStatus(_ s: String) {
        DispatchQueue.main.async {
            self.status = s
            self.changed()
        }
    }

    private func changed() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: .jobsChanged, object: nil)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .jobsChanged, object: nil) }
        }
    }

    func notifyPublic(_ title: String, _ body: String) { notify(title, body) }

    private func notify(_ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    static func num(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "nl_BE")
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    static func bytes(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}

/// Logboek voor het uitzoeken van problemen: ~/Schijfcatalogus-app/app.log (alleen als die map bestaat).
/// Waar het logboek staat: in de ontwikkelmap als die bestaat, anders in ~/Library/Logs/Free Space.
let appLogDir: URL = {
    let fm = FileManager.default
    let dev = fm.homeDirectoryForCurrentUser.appendingPathComponent("Schijfcatalogus-app")
    if fm.fileExists(atPath: dev.path) { return dev }
    let logs = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Free Space")
    try? fm.createDirectory(at: logs, withIntermediateDirectories: true)
    return logs
}()

func appLog(_ s: String) {
    let dir = appLogDir
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let line = "\(f.string(from: Date())) \(s)\n"
    let url = dir.appendingPathComponent("app.log")
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        try? h.close()
    } else {
        try? line.data(using: .utf8)?.write(to: url)
    }
}


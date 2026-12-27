// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit

/// Bestanden van een kaart (of schijf) kopiëren: naar het klembord, een project of een eigen bestemming.
/// Er wordt nooit iets gewist of overschreven.
final class Offload {
    static let shared = Offload()
    private let queue = DispatchQueue(label: "be.fredraket.schijfcatalogus.offload", qos: .userInitiated)
    private var cancelFlag = false
    private(set) var status = ""

    /// Systeembestandjes van camera's: niet meekopiëren.
    static let junkExt: Set<String> = ["thm", "ctg", "ind", "bim", "cpi", "mpl", "bdm", "tdt", "tid", "lrv"]
    static let junkNames: Set<String> = ["MEDIAPRO.XML", "CUEUP.XML", "STATUS.BIN", "AVIN0001.BNP", "AVIN0001.INT"]

    /// Waar hangt een schijf met deze naam? (/Volumes/...)
    static func mount(_ name: String) -> URL? {
        // deze Mac zelf: de mappen staan in je thuismap (Desktop, Documents, ...)
        if name == Prefs.macShownName { return FileManager.default.homeDirectoryForCurrentUser }
        // "/": absolute paden (map vergelijken met een map die niet in de catalogus staat)
        if name == "/" { return URL(fileURLWithPath: "/", isDirectory: true) }
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: []) ?? []
        return urls.first { Jobs.volumeName($0) == name } ?? urls.first { $0.lastPathComponent == name }
    }

    // MARK: berichten van de pagina

    func handle(_ msg: [String: Any]) {
        if msg["cmd"] as? String == "finderDrop" { return finderDrop(msg) }
        if msg["cmd"] as? String == "showCopy" { return CopyProgressWindow.show(msg["id"] as? Int ?? 0) }
        if msg["cmd"] as? String == "macFolder" { return pickMacFolder() }
        if msg["cmd"] as? String == "macNow" { return Jobs.shared.indexMac(manual: true, fromMenu: true) }
        if msg["cmd"] as? String == "pickPlace" { return pickPlace(second: msg["n"] as? Int == 2) }
        guard let cmd = msg["cmd"] as? String, let diskName = msg["disk"] as? String,
              let items = msg["items"] as? [[String: Any]] else { return }
        guard let root = Offload.mount(diskName) else {
            return alert("\(diskName) is niet aangesloten", "Sluit de kaart of schijf aan en probeer opnieuw.")
        }
        let urls: [URL] = items.compactMap { it in
            guard let p = it["path"] as? String else { return nil }
            return root.appendingPathComponent(String(p.drop(while: { $0 == "/" })))
        }
        if cmd == "paste" {
            // plakken in Free Space: wat in Finder (of hier) gekopieerd is, gecontroleerd naar deze map
            let pb = NSPasteboard.general
            let src = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            guard !src.isEmpty else { return alert("Niets om te plakken", "Kopieer eerst bestanden of mappen, in Finder of in Free Space.") }
            let dest = root.appendingPathComponent(String((msg["path"] as? String ?? "/").drop(while: { $0 == "/" })), isDirectory: true)
            let dp = dest.standardizedFileURL.path
            let ok = src.filter { u in
                let sp = u.standardizedFileURL.path
                return !(dp == sp || dp.hasPrefix(sp + "/")) && u.deletingLastPathComponent().standardizedFileURL.path != dp
            }
            guard !ok.isEmpty else { return alert("Niet geplakt", "De bestanden staan al in deze map, of je plakt een map in zichzelf.") }
            run(ok, title: msg["name"] as? String ?? dest.lastPathComponent, rescan: Offload.volumeRoot(dest), mhlRoot: dest, keepAll: true,
                destFor: Offload.keepStructure(ok, into: dest))
            return
        }
        if cmd == "mhl" {
            // MHL-rapport op vraag: uit de controlegetallen in de catalogus, in de gekozen map
            let path = msg["path"] as? String ?? "/"
            let folder = root.appendingPathComponent(String(path.drop(while: { $0 == "/" })), isDirectory: true)
            DispatchQueue.global().async {
                guard let base = HashStore.base(),
                      var c = URLComponents(url: base.appendingPathComponent("api/mhl"), resolvingAgainstBaseURL: false) else { return }
                c.queryItems = [URLQueryItem(name: "disk", value: diskName), URLQueryItem(name: "path", value: path)]
                guard let u = c.url, let data = try? Data(contentsOf: u), data.starts(with: Array("<?xml".utf8)) else {
                    return self.alert("Geen MHL-rapport", "Voor deze map zijn nog geen controlegetallen bewaard. Die komen er bij elke kopie met Free Space.")
                }
                let f = DateFormatter()
                f.dateFormat = "yyMMdd_HHmmss"
                let out = folder.appendingPathComponent("FreeSpace_\(f.string(from: Date())).mhl")
                do {
                    try data.write(to: out)
                    appLog("MHL-rapport op vraag: \(out.path)")
                    DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([out]) }
                } catch {
                    self.alert("MHL-rapport niet bewaard", error.localizedDescription)
                }
            }
            return
        }
        if cmd == "reveal" {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
            return
        }
        if cmd == "copy" {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects(urls.map { $0 as NSURL })
            notify("Gekopieerd", "\(urls.count) items staan klaar. Plak ze in Finder met Cmd+V.")
            return
        }
        guard cmd == "offload", let target = msg["target"] as? [String: Any], let type = target["type"] as? String else { return }
        switch type {
        case "project":
            guard let dn = target["disk"] as? String, let path = target["path"] as? String, let vol = Offload.mount(dn) else {
                return alert("Schijf niet aangesloten", "Sluit de schijf van dit project aan.")
            }
            let proj = vol.appendingPathComponent(String(path.drop(while: { $0 == "/" })))
            let fm = FileManager.default
            var media = proj
            var perCamera = false
            // mediamappen van de soorten in de instellingen (de pagina stuurt ze mee), anders de standaard
            let medias = (target["medias"] as? [String] ?? []) + ["02_MEDIA", "02_RAW_FOTOS"]
            let camMedias = Set(target["camMedias"] as? [String] ?? [])
            for m in medias where !m.isEmpty && !m.contains("..") && fm.fileExists(atPath: proj.appendingPathComponent(m).path) {
                media = proj.appendingPathComponent(m)
                perCamera = camMedias.contains(m)
                break
            }
            run(urls, title: target["name"] as? String ?? proj.lastPathComponent, rescan: Offload.volumeRoot(vol), mhlRoot: media,
                backup: target["backup"] as? String, perCamera: perCamera, mhl: target["mhl"] as? Bool) { _ in media }
        case "new":
            guard let folder = target["folder"] as? String else { return }
            if target["placed"] as? Bool == true {
                // plaatsen al gekozen in het venster Nieuw project (de pagina stuurt geen pad mee)
                guard let u = place1 else { return }
                newProject(urls, target: target, folder: folder, vol: u, rescan: Offload.volumeRoot(u),
                           backupIn: target["second"] as? Bool == true ? place2 : nil)
            } else if target["pick"] as? Bool == true {
                // zelf een plek kiezen in Finder (ook op deze Mac), als blad aan het venster:
                // runModal vanuit de pagina kon de app laten vastlopen (draaiend bolletje)
                let p = NSOpenPanel()
                p.canChooseDirectories = true
                p.canChooseFiles = false
                p.canCreateDirectories = true
                p.prompt = "Hier maken"
                p.message = "Kies de map waarin het project \(folder) moet komen"
                if let last = UserDefaults.standard.string(forKey: "lastProjectDir"), Offload.reachableWithoutWaiting(last) {
                    p.directoryURL = URL(fileURLWithPath: last)
                } else {
                    p.directoryURL = URL(fileURLWithPath: "/Volumes")
                }
                let done: (URL?) -> Void = { u in
                    guard let u = u else { return }
                    UserDefaults.standard.set(u.path, forKey: "lastProjectDir")
                    self.newProject(urls, target: target, folder: folder, vol: u, rescan: Offload.volumeRoot(u))
                }
                if let w = (NSApp.delegate as? AppDelegate)?.main.window {
                    p.beginSheetModal(for: w) { r in done(r == .OK ? p.url : nil) }
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    done(p.runModal() == .OK ? p.url : nil)
                }
            } else {
                guard let dn = target["disk"] as? String, let v = Offload.mount(dn) else {
                    return alert("Schijf niet aangesloten", "Sluit de SSD aan.")
                }
                newProject(urls, target: target, folder: folder, vol: v, rescan: Offload.volumeRoot(v))
            }
        case "dest":
            guard let id = target["id"] as? String, let d = Prefs.dests.first(where: { $0.id == id }) else { return }
            let base = URL(fileURLWithPath: d.path, isDirectory: true)
            let name = (target["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            // per opnamedag een map: 260815_Italië (of alleen 260815)
            run(urls, title: d.name, rescan: Offload.volumeRoot(base), mhlRoot: base, mhl: target["mhl"] as? Bool) { file in
                let day = Offload.yymmdd(file.mtime)
                return base.appendingPathComponent(name.isEmpty ? day : "\(day)_\(name)", isDirectory: true)
            }
        case "folder":
            // slepen in Free Space: naar een map, kopiëren (gecontroleerd) of met Cmd verplaatsen
            guard let dn = target["disk"] as? String, let dstVol = Offload.mount(dn) else {
                return alert("\(target["disk"] as? String ?? "De schijf") is niet aangesloten", "Sluit de schijf aan en sleep opnieuw.")
            }
            let move = target["move"] as? Bool ?? false
            let dest = dstVol.appendingPathComponent(String((target["path"] as? String ?? "/").drop(while: { $0 == "/" })), isDirectory: true)
            let dp = dest.standardizedFileURL.path
            let picked = urls.filter { u in
                let sp = u.standardizedFileURL.path
                return !(dp == sp || dp.hasPrefix(sp + "/")) && u.deletingLastPathComponent().standardizedFileURL.path != dp
            }
            guard !picked.isEmpty else { return alert("Niets te doen", "Dat staat al in deze map, of je sleept een map in zichzelf.") }
            let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
            let srcRoot = Offload.volumeRoot(root) ?? home, dstRoot = Offload.volumeRoot(dest) ?? home
            if move && srcRoot.standardizedFileURL.path == dstRoot.standardizedFileURL.path {
                // zelfde schijf: gewoon verplaatsen, zoals in Finder (meteen, niets wordt gekopieerd)
                let fm = FileManager.default
                var moved = 0, clash: [String] = []
                try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
                for u in picked {
                    let to = dest.appendingPathComponent(u.lastPathComponent)
                    if fm.fileExists(atPath: to.path) { clash.append(u.lastPathComponent); continue }
                    do { try fm.moveItem(at: u, to: to); moved += 1 } catch { clash.append(u.lastPathComponent) }
                }
                appLog("Verplaatst naar \(dest.path): \(moved), niet gelukt: \(clash.count)")
                if dstRoot.path == home.path { Jobs.shared.indexMac(manual: true) } else { Jobs.shared.volume(dstRoot, manual: true) }
                if !clash.isEmpty {
                    alert("Niet alles verplaatst", "Er staat al iets met dezelfde naam, er wordt nooit iets overschreven: \(clash.prefix(5).joined(separator: ", "))\(clash.count > 5 ? " …" : "")")
                } else {
                    notify("Verplaatst", "\(moved) naar \(target["name"] as? String ?? dest.lastPathComponent)")
                }
                return
            }
            run(picked, title: target["name"] as? String ?? dest.lastPathComponent, rescan: Offload.volumeRoot(dest), mhlRoot: dest, keepAll: true,
                moveAfter: move, destFor: Offload.keepStructure(picked, into: dest))
        case "tree":
            // map vergelijken: ontbrekende bestanden naar dezelfde plek in de andere map
            guard let dn = target["disk"] as? String, let dstVol = Offload.mount(dn) else {
                return alert("\(target["disk"] as? String ?? "De andere schijf") is niet aangesloten", "Sluit de schijf aan waar de bestanden naartoe moeten.")
            }
            let strip = { (p: String) in String(p.drop(while: { $0 == "/" })) }
            let srcBase = root.appendingPathComponent(strip(target["src_root"] as? String ?? ""), isDirectory: true)
            let dstBase = dstVol.appendingPathComponent(strip(target["dst_root"] as? String ?? ""), isDirectory: true)
            let sp = srcBase.standardizedFileURL.path
            run(urls, title: target["name"] as? String ?? dstBase.lastPathComponent, rescan: Offload.volumeRoot(dstBase),
                mhlRoot: dstBase, keepAll: true) { file in
                guard let u = file.url else { return dstBase }
                let up = u.deletingLastPathComponent().standardizedFileURL.path
                if up.hasPrefix(sp + "/") { return dstBase.appendingPathComponent(String(up.dropFirst(sp.count + 1)), isDirectory: true) }
                return dstBase
            }
        default:
            break
        }
    }

    /// Nieuw project maken (mappen van de soort) en de bestanden erin kopiëren.
    /// "Map toevoegen" bij de Mac zelf: een map in de thuismap kiezen, bv. Downloads. Het antwoord gaat naar
    /// de pagina (macFolderPicked), die de lijst bewaart in de catalogus.
    private func pickMacFolder() {
        guard let main = (NSApp.delegate as? AppDelegate)?.main, let w = main.window else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Toevoegen"
        p.message = "Kies een map in je thuismap die mee ingelezen moet worden, bv. Downloads"
        p.directoryURL = home
        p.beginSheetModal(for: w) { r in
            guard r == .OK, let u = p.url else { return }
            guard let name = Offload.homeFolder(u, home: home) else {
                return self.alert("Deze map kan niet", "Kies een map die rechtstreeks in je thuismap staat, zoals Downloads, Films of Afbeeldingen. Submappen worden altijd mee ingelezen.")
            }
            let label = FileManager.default.displayName(atPath: u.path)
            main.runJS("if(window.macFolderPicked) macFolderPicked(\(Welcome.json(["name": name, "label": label])));")
        }
    }

    /// Naam van een map die rechtstreeks in de thuismap staat, anders nil (Library: alleen instellingen van programma's).
    static func homeFolder(_ u: URL, home: URL) -> String? {
        let h = home.resolvingSymlinksInPath().pathComponents, c = u.resolvingSymlinksInPath().pathComponents
        guard c.count == h.count + 1, Array(c.prefix(h.count)) == h, let n = c.last, n != "Library", !n.hasPrefix(".") else { return nil }
        return n
    }

    /// Gekozen in het venster Nieuw project: waar het project komt en, als dat gevraagd is, de backup.
    private var place1: URL?
    private var place2: URL?

    /// Locatie 1 of 2 kiezen in Finder, als blad aan het venster. Het antwoord gaat naar de pagina (npPlace).
    private func pickPlace(second: Bool) {
        guard let main = (NSApp.delegate as? AppDelegate)?.main, let w = main.window else { return }
        let key = second ? "lastBackupDir" : "lastProjectDir"
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Kiezen"
        p.message = second ? "Locatie 2: kies de map waarin de backup van het project komt" : "Locatie 1: kies de map waarin het project komt"
        if let last = UserDefaults.standard.string(forKey: key), Offload.reachableWithoutWaiting(last) {
            p.directoryURL = URL(fileURLWithPath: last)
        } else {
            p.directoryURL = URL(fileURLWithPath: "/Volumes")
        }
        p.beginSheetModal(for: w) { r in
            guard r == .OK, let u = p.url else { return }
            UserDefaults.standard.set(u.path, forKey: key)
            if second { self.place2 = u } else { self.place1 = u }
            let vol = Offload.volumeRoot(u)
            let disk = vol.map { Jobs.volumeName($0) } ?? (Prefs.macName ?? "deze Mac")
            let inside = vol.flatMap { Offload.relPath(u, $0) } ?? FileManager.default.displayName(atPath: u.path)
            let info: [String: Any] = ["n": second ? 2 : 1, "disk": disk, "root": vol?.path ?? "/", "path": u.path,
                                       "folder": inside == "/" ? "" : inside.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                                       "free": Jobs.freeSpace(u) ?? 0]
            main.runJS("if(window.npPlace) npPlace(\(Welcome.json(info)));")
        }
    }

    private func newProject(_ urls: [URL], target: [String: Any], folder: String, vol: URL, rescan: URL?, backupIn: URL? = nil) {
        let ptype = target["ptype"] as? String ?? "video"
        // de pagina stuurt de mappen mee (ook voor eigen soorten); anders de mappen van deze Mac
        var tpl = Prefs.templates[ptype] ?? Prefs.templates["los"]!
        if let f = target["folders"] as? [String] {
            tpl = (f.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }.filter { !$0.isEmpty && !$0.contains("..") },
                   (target["media"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/ ")))
        }
        let proj = vol.appendingPathComponent(folder, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
            for f in tpl.folders {
                try FileManager.default.createDirectory(at: proj.appendingPathComponent(f), withIntermediateDirectories: true)
            }
        } catch {
            return alert("Project kon niet gemaakt worden", error.localizedDescription)
        }
        let media = tpl.media.isEmpty ? proj : proj.appendingPathComponent(tpl.media)
        try? FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var pair: (main: URL, backup: URL)? = nil
        var bkName = target["backup"] as? String
        if let b = backupIn {
            pair = (vol, b)
            // dezelfde projectmappen, ook de lege (niet als het dezelfde schijf is: dan komt er geen backup)
            if Offload.volumeRoot(b)?.path != Offload.volumeRoot(vol)?.path {
                for f in [""] + tpl.folders {
                    try? FileManager.default.createDirectory(at: b.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(f), withIntermediateDirectories: true)
                }
            }
            bkName = Offload.volumeRoot(b).map { Jobs.volumeName($0) } ?? (Prefs.macName ?? "deze Mac")
        }
        run(urls, title: folder, rescan: rescan, mhlRoot: media, backup: bkName, backupPair: pair,
            perCamera: target["perCamera"] as? Bool == true, mhl: target["mhl"] as? Bool) { _ in media }
    }

    /// Kan het Finder-venster hier beginnen zonder te wachten? Op deze Mac, of op een schijf die nu
    /// aangesloten is (zonder de schijf zelf aan te spreken: een weggevallen netwerkschijf kan lang blokkeren).
    static func reachableWithoutWaiting(_ path: String) -> Bool {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard parts.count >= 3, parts[1] == "Volumes" else { return path.hasPrefix(NSHomeDirectory()) }
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        guard let vol = mounted.first(where: { $0.standardizedFileURL.pathComponents.count >= 3 && $0.standardizedFileURL.pathComponents[2] == parts[2] }) else { return false }
        return (try? vol.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
    }

    /// Een hele kaart of map kopiëren met Wrangle, met de voortgang in het kopieervenster.
    private func runWrangle(_ src: URL, dests: [URL], title: String, rescan: URL?, mainRoot: URL, backupRoot: URL?,
                            backupName: String?, home: URL, win: CopyProgressWindow) {
        let name = Offload.volumeRoot(src).map { $0.standardizedFileURL.path == src.standardizedFileURL.path ? Jobs.volumeName($0) : src.lastPathComponent }
            ?? src.lastPathComponent
        let srcName = Offload.volumeRoot(src).map { Jobs.volumeName($0) } ?? ""
        let dstName = Offload.volumeRoot(dests[0]).map { Jobs.volumeName($0) } ?? (Prefs.macName ?? "deze Mac")
        let bkName = backupRoot.map { $0.path == home.path ? (Prefs.macName ?? "deze Mac") : Jobs.volumeName($0) }
        DispatchQueue.main.async { win.setRoute("\(srcName.isEmpty ? "" : srcName + "  →  ")\(dstName) / \(title)\(bkName.map { "  +  backup op " + $0 } ?? "")  ·  Wrangle", to: dests.map { Offload.volumeRoot($0) }) }
        appLog("Kopiëren met Wrangle naar \(title): \(src.path)\(bkName.map { ", met backup op " + $0 } ?? "")")
        var files = 0
        var bytes: Int64 = 0
        var speed = 0.0
        let eta0 = CopyEta(Offload.files(src).map { (path: Staging.relative($0.0.path, to: src.path), size: $0.1) })
        let r = Wrangle.offload(src, to: dests, name: name, scanned: { f, b in files = f; bytes = b }, progress: { stage, done, tot, bps, eta in
            var st = CopyStats()
            let f = tot > 0 ? Double(done) / Double(tot) : 0
            let verify = stage.hasPrefix("verif")
            st.phase = verify ? "Controleren" : "Kopiëren"
            // klopt onze lijst niet met die van Wrangle, dan de schatting van Wrangle zelf
            let known = bytes > 0 && eta0.bytes == bytes && eta0.files == files
            let mine = known ? eta0.left(verify: verify, fraction: f) : eta.map { verify ? $0 : $0 * 2 }
            let n = known ? eta0.filesDone(Int64(f * Double(bytes))) : 0
            st.file = verify ? "Kopieën worden teruggelezen\(known ? ": \(n) van \(files)" : "")" : "\(files) bestanden"
            st.fileFrac = verify ? 0.5 + f * 0.5 : f * 0.5
            st.total = verify ? 0.5 + f * 0.5 : f * 0.5
            st.bytesDone = verify ? (bytes > 0 ? bytes : tot) : Int64(f * Double(bytes > 0 ? bytes : tot))
            st.filesDone = verify ? files : n
            st.bytesTotal = bytes > 0 ? bytes : tot
            st.filesTotal = files
            speed = speed == 0 ? bps : speed * 0.85 + bps * 0.15
            st.speed = speed
            st.left = mine
            let snap = st
            DispatchQueue.main.async { win.update(snap) }
            self.setStatus("Kopiëren naar \(title): \(Int(st.total * 100))%")
        }, stopped: { self.cancelFlag || win.stopped })
        self.setStatus("")
        let stopped = self.cancelFlag || win.stopped || r.outcome == "cancelled"

        // controlegetallen naar de catalogus, per schijf alleen wat daar gecontroleerd is
        let roots = r.roots.count == dests.count ? r.roots : dests.map { $0.appendingPathComponent(name, isDirectory: true) }
        var okMain = 0, okBk = 0
        var failed: [String] = r.failedNames
        for (i, root) in roots.enumerated() {
            let base = i == 0 ? mainRoot : (backupRoot ?? home)
            var recs: [[String: Any]] = []
            var good = 0          // ook wat buiten de thuismap staat (dat komt niet in de catalogus)
            for f in r.files {
                guard i < f.ok.count, f.ok[i], let h = f.hash else {
                    if i == 0 && (f.ok.first ?? false) == false { failed.append((f.path as NSString).lastPathComponent) }
                    continue
                }
                good += 1
                let to = root.appendingPathComponent(f.path)
                if let p = Offload.relPath(to, base) {
                    let m = (try? to.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                    recs.append(["path": p, "size": f.size, "mtime": m.timeIntervalSince1970, "hash": h])
                }
            }
            if i == 0 { okMain = good } else { okBk = good }
            let disk = base.standardizedFileURL.path == home.standardizedFileURL.path ? (Prefs.macName ?? "") : Jobs.volumeName(base)
            HashStore.save(disk: disk, recs)
        }
        failed = Array(Set(failed)).sorted()
        let ok = (r.outcome == "verified") && failed.isEmpty && !stopped
        var text: String
        if r.files.isEmpty && !r.message.isEmpty {
            text = "Wrangle kopieerde niets: \(r.message)"
        } else {
            text = "\(okMain) gekopieerd en gecontroleerd met Wrangle (xxHash64), in de map \(roots.first?.lastPathComponent ?? name)"
            if let bn = bkName { text += ". Backup op \(bn): \(okBk) gecontroleerd" }
            if !failed.isEmpty { text += ". MISLUKT: \(failed.prefix(10).joined(separator: ", "))\(failed.count > 10 ? " …" : "")" }
            if r.outcome == "partial" { text += ". Een schijf viel weg tijdens het kopiëren: niet alles staat erop." }
            if r.safe { text += ". Veilig om te formatteren: twee gecontroleerde kopieën op aparte schijven." }
        }
        if stopped { text = "Gestopt. " + text }
        appLog("Kopiëren met Wrangle naar \(title) klaar: \(r.outcome), \(okMain) op \(dstName)\(bkName.map { ", \(okBk) op " + $0 } ?? ""), \(failed.count) mislukt\(r.message.isEmpty ? "" : ", " + r.message)")
        self.notify("Kopiëren naar \(title) klaar", text)
        if win.notifyWanted {
            HANotify.send(ok ? (bkName != nil ? "Kopie en backup geslaagd" : "Kopiëren geslaagd") : "Kopiëren: niet alles gelukt", "\(title): " + text)
        }
        DispatchQueue.main.async {
            win.finish(ok: ok, text: text, folder: roots.first?.path, stay: true)   // een kaart: blijft staan tot je het gezien hebt
            if let v = rescan { Jobs.shared.volume(v, manual: true) } else { Jobs.shared.indexMac(manual: true) }
            if let br = backupRoot, okBk > 0 {
                if br.path == home.path { Jobs.shared.indexMac(manual: true) } else { Jobs.shared.volume(br, manual: true) }
            }
        }
    }

    /// Externe schijf (/Volumes/X) van een plek, of nil als het op de Mac zelf staat.
    static func volumeRoot(_ u: URL) -> URL? {
        let parts = u.standardizedFileURL.pathComponents
        guard parts.count >= 3, parts[1] == "Volumes" else { return nil }
        return URL(fileURLWithPath: "/Volumes/" + parts[2], isDirectory: true)
    }

    // MARK: kopiëren

    struct Source {
        let url: URL
        let isDir: Bool        // bv. een RED-clip (.RDC): als geheel kopiëren
        let size: Int64
        let mtime: Date
        var mtimeSec: Double { mtime.timeIntervalSince1970 }
    }

    /// De selectie uitpakken tot losse bestanden (mappen worden doorlopen, pakketten zoals .RDC blijven heel).
    static func expand(_ urls: [URL], keepAll: Bool = false) -> [Source] {
        var out: [Source] = []
        let fm = FileManager.default
        func add(_ u: URL) {
            let name = u.lastPathComponent
            if Indexer.skip.contains(name) || name.hasPrefix("._") { return }
            if !keepAll && junkNames.contains(name.uppercased()) { return }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { return }
            let mtime = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if isDir.boolValue {
                if Indexer.isBundle(name) {
                    out.append(Source(url: u, isDir: true, size: Indexer.bundleSize(u), mtime: mtime))
                    return
                }
                if !keepAll && CardCheck.systemDirs.contains(name.uppercased()) { return }
                let kids = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil)) ?? []
                for k in kids.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) { add(k) }
            } else {
                if !keepAll && junkExt.contains(Indexer.ext(name)) { return }
                let size = Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                out.append(Source(url: u, isDir: false, size: size, mtime: mtime))
            }
        }
        for u in urls { add(u) }
        return out
    }

    static func yymmdd(_ t: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyMMdd"
        return f.string(from: Date(timeIntervalSince1970: t))
    }

    struct Hashed { let rel: String; let size: Int64; let mtime: Date; let hash: String }

    /// Uit Finder (of het bureaublad) slepen naar een map of schijf in Free Space.
    /// Gewoon slepen = kopiëren, gecontroleerd. Met Cmd = verplaatsen: op dezelfde schijf meteen,
    /// naar een andere schijf eerst kopiëren en controleren, daarna gaan de originelen naar de prullenbak.
    /// Wat uit Finder losgelaten werd (de app vangt de drop op, de pagina zegt waar naartoe).
    var pendingDrop: [URL] = []

    private func finderDrop(_ msg: [String: Any]) {
        var src = pendingDrop
        pendingDrop = []
        if src.isEmpty {
            src = (NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        }
        guard !src.isEmpty else { return alert("Niets ontvangen", "Sleep bestanden of mappen uit Finder en probeer opnieuw.") }
        guard let dn = msg["disk"] as? String, let dstVol = Offload.mount(dn) else {
            return alert("\(msg["disk"] as? String ?? "De schijf") is niet aangesloten", "Sluit de schijf aan en sleep opnieuw.")
        }
        let move = msg["move"] as? Bool ?? false
        let dest = dstVol.appendingPathComponent(String((msg["path"] as? String ?? "/").drop(while: { $0 == "/" })), isDirectory: true)
        let title = msg["name"] as? String ?? dest.lastPathComponent
        let dp = dest.standardizedFileURL.path
        let picked = src.filter { u in
            let sp = u.standardizedFileURL.path
            return !(dp == sp || dp.hasPrefix(sp + "/")) && u.deletingLastPathComponent().standardizedFileURL.path != dp
        }
        guard !picked.isEmpty else { return alert("Niets te doen", "Dat staat al in deze map, of je sleept een map in zichzelf.") }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let dstRoot = (Offload.volumeRoot(dest) ?? home).standardizedFileURL.path
        let rootOf = { (u: URL) in (Offload.volumeRoot(u) ?? home).standardizedFileURL.path }
        appLog("Uit Finder gesleept naar \(dest.path): \(picked.count) items, \(move ? "verplaatsen" : "kopiëren")")
        var copyThese = picked
        if move {
            // wat al op dezelfde schijf staat: meteen verplaatsen, zoals Finder
            let same = picked.filter { rootOf($0) == dstRoot }
            copyThese = picked.filter { rootOf($0) != dstRoot }
            if !same.isEmpty {
                let fm = FileManager.default
                var moved = 0, clash: [String] = []
                try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
                for u in same {
                    let to = dest.appendingPathComponent(u.lastPathComponent)
                    if fm.fileExists(atPath: to.path) { clash.append(u.lastPathComponent); continue }
                    do { try fm.moveItem(at: u, to: to); moved += 1 } catch { clash.append(u.lastPathComponent) }
                }
                appLog("Verplaatst naar \(dest.path): \(moved), niet gelukt: \(clash.count)")
                if copyThese.isEmpty {
                    if dstRoot == home.path { Jobs.shared.indexMac(manual: true) } else { Jobs.shared.volume(URL(fileURLWithPath: dstRoot), manual: true) }
                }
                if !clash.isEmpty {
                    alert("Niet alles verplaatst", "Er staat al iets met dezelfde naam, er wordt nooit iets overschreven: \(clash.prefix(5).joined(separator: ", "))\(clash.count > 5 ? " …" : "")")
                } else if copyThese.isEmpty {
                    notify("Verplaatst", "\(moved) naar \(title)")
                }
            }
        }
        guard !copyThese.isEmpty else { return }
        run(copyThese, title: title, rescan: Offload.volumeRoot(dest), mhlRoot: dest, keepAll: true,
            moveAfter: move, destFor: Offload.keepStructure(copyThese, into: dest))
    }

    private func run(_ urls: [URL], title: String, rescan: URL?, mhlRoot: URL, keepAll: Bool = false, backup: String? = nil, backupPair: (main: URL, backup: URL)? = nil,
                     moveAfter: Bool = false, perCamera: Bool = false, mhl: Bool? = nil, destFor baseDest: @escaping (FileInfo) -> URL) {
        cancelFlag = false
        let withMHL = mhl ?? Prefs.mhlAlways      // vinkje in het venster, anders de standaardkeuze
        let win: CopyProgressWindow = Thread.isMainThread ? CopyProgressWindow.open(title: title)
            : DispatchQueue.main.sync { CopyProgressWindow.open(title: title) }
        queue.async {
            let srcs = Offload.expand(urls, keepAll: keepAll)
            if srcs.isEmpty {
                DispatchQueue.main.async { win.close() }
                return self.alert("Niets te kopiëren", "In de selectie staan geen bestanden (systeembestandjes van de camera worden overgeslagen).")
            }
            let total = srcs.reduce(Int64(0)) { $0 + $1.size }
            // submap per camera: de camera uit elk bestand zelf (een kaart zit niet altijd in dezelfde camera);
            // niet te lezen: de naam van de kaart
            var destFor = baseDest
            if perCamera {
                self.setStatus("Camera's herkennen…")
                let sorter = CameraID.Sorter(sources: srcs.map { ($0.url, $0.isDir) }) { u in
                    Offload.volumeRoot(u).map { Jobs.volumeName($0) } ?? "Andere"
                }
                destFor = { fi in
                    let d = baseDest(fi)
                    guard let u = fi.url else { return d }
                    return d.appendingPathComponent(sorter.name(for: u), isDirectory: true)
                }
            }
            let firstDest = destFor(FileInfo(mtime: srcs[0].mtimeSec, url: srcs[0].url))
            try? FileManager.default.createDirectory(at: firstDest, withIntermediateDirectories: true)
            if let free = Jobs.freeSpace(firstDest), free > 0, free < total {
                DispatchQueue.main.async { win.close() }
                return self.alert("Te weinig plaats", "Er is \(Jobs.bytes(free)) vrij, maar je selectie is \(Jobs.bytes(total)).")
            }
            // tweede schijf (backup): dezelfde mappen als op de eerste, daarna gevuld vanaf de eerste kopie
            let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
            let mainRoot = Offload.volumeRoot(firstDest) ?? home
            var backupRoot: URL? = nil
            if let bn = backup, !bn.isEmpty {
                if let bv = backupPair.map({ FileManager.default.fileExists(atPath: $0.backup.path) ? $0.backup : nil }) ?? Offload.mount(bn) {
                    let br = Offload.volumeRoot(bv) ?? home
                    if br.standardizedFileURL.path == mainRoot.standardizedFileURL.path {
                        self.notify("Geen backup gemaakt", "\(bn) is dezelfde schijf als waar het project staat.")
                    } else if let free = Jobs.freeSpace(br), free > 0, free < total {
                        DispatchQueue.main.async { win.close() }
                        return self.alert("Te weinig plaats op \(bn)", "Er is \(Jobs.bytes(free)) vrij, maar je selectie is \(Jobs.bytes(total)).")
                    } else {
                        backupRoot = br
                    }
                } else {
                    DispatchQueue.main.async { win.close() }
                    return self.alert("\(bn) is niet aangesloten", "Sluit de backup-schijf aan, of kies geen backup.")
                }
            }
            let mirror: (URL) -> URL? = { u in
                guard let root = backupRoot else { return nil }
                // twee gekozen locaties: van de ene map naar de andere; anders dezelfde mappen op de backup-schijf
                let br = backupPair?.backup ?? root
                let mp = (backupPair?.main ?? mainRoot).standardizedFileURL.path, up = u.standardizedFileURL.path
                guard up.hasPrefix(mp) else { return nil }
                return br.appendingPathComponent(String(up.dropFirst(mp.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")))
            }
            // de hele kaart in een project of bestemming: als kaartmap via Wrangle (naar de schijf en de backup tegelijk)
            if !keepAll && !moveAfter && !perCamera && Wrangle.wholeCard(urls) {
                let dests = [firstDest] + (mirror(firstDest).map { [$0] } ?? [])
                if let bd = dests.dropFirst().first { try? FileManager.default.createDirectory(at: bd, withIntermediateDirectories: true) }
                self.runWrangle(urls[0], dests: dests, title: title, rescan: rescan, mainRoot: mainRoot, backupRoot: backupRoot,
                                backupName: backup, home: home, win: win)
                return
            }
            appLog("Kopiëren naar \(title): \(srcs.count) items, \(Jobs.bytes(total))\(backupRoot != nil ? ", met backup op \(backup ?? "")" : "")")
            let fm = FileManager.default
            let stamp: String = {
                let f = DateFormatter()
                f.dateFormat = "yyMMdd_HHmm"
                return f.string(from: Date())
            }()
            var copied = 0, skipped = 0, conflicts = 0, failed: [String] = []
            var hashes: [Hashed] = []
            var mainRecs: [[String: Any]] = [], bkRecs: [[String: Any]] = []    // controlegetallen voor de catalogus
            var okSources: [URL] = []          // bronbestanden die nu veilig op de bestemming staan
            var done: Int64 = 0            // bytes gekopieerd + gecontroleerd (telt dus dubbel, met backup vier keer)
            let factor: Int64 = backupRoot == nil ? 2 : 4
            let work = max(total * factor, 1)
            var mainFiles: [(to: URL, hash: String?, size: Int64)] = []   // wat op de eerste schijf staat, voor de backup
            let t0 = Date()
            var dirsUsed = Set<String>()
            var lastUI = Date.distantPast
            var lastDone: Int64 = 0
            var lastT = Date()
            var speed = 0.0                    // afgevlakt: geen cijfers die alle kanten op springen
            // van waar naar waar
            let srcName = urls.first.flatMap { Offload.volumeRoot($0) }.map { Jobs.volumeName($0) } ?? ""
            let dstName = Offload.volumeRoot(firstDest).map { Jobs.volumeName($0) } ?? (Prefs.macName ?? "deze Mac")
            let bkName = backupRoot.map { $0.path == home.path ? (Prefs.macName ?? "deze Mac") : Jobs.volumeName($0) }
            let what = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) items"
            let from = srcName.isEmpty || srcName == what ? what : srcName + " / " + what
            DispatchQueue.main.async { win.setRoute("\(from)  →  \(title == dstName ? dstName : dstName + " / " + title)\(bkName.map { "  +  backup op " + $0 } ?? "")", to: [Offload.volumeRoot(firstDest)] + (backupRoot.map { [Offload.volumeRoot($0)] } ?? [])) }
            let report: (String, String, Int64, Int64) -> Void = { phase, file, fileDone, fileSize in
                let now = Date()
                if now.timeIntervalSince(lastUI) < 0.25 { return }
                lastUI = now
                let dt = now.timeIntervalSince(lastT)
                if dt >= 0.5 {
                    let inst = Double(done - lastDone) / dt
                    speed = speed == 0 ? inst : speed * 0.85 + inst * 0.15
                    lastDone = done
                    lastT = now
                }
                let el = now.timeIntervalSince(t0)
                let avg = el > 3 ? Double(done) / el : 0
                var st = CopyStats()
                st.phase = phase
                st.file = file
                let f = fileSize > 0 ? Double(fileDone) / Double(fileSize) : 1
                st.fileFrac = phase == "Kopiëren" ? f * 0.5 : 0.5 + f * 0.5
                st.total = min(Double(done) / Double(work), 1)
                st.bytesDone = done / factor
                st.bytesTotal = total
                st.filesDone = copied + skipped
                st.filesTotal = srcs.count
                st.speed = speed
                st.left = avg > 0 ? Double(work - done) / avg : nil
                let snap = st
                DispatchQueue.main.async { win.update(snap) }
                self.setStatus("Kopiëren naar \(title): \(Int(st.total * 100))%")
            }
            // alle bestanden van een bron: het bestand zelf, of alles in een pakket (bv. een RED-clip)
            let partsOf: (Source, URL) -> [(URL, URL)] = { s, dst in
                guard s.isDir else { return [(s.url, dst)] }
                return Offload.files(s.url).map { ($0.0, dst.appendingPathComponent(Staging.relative($0.0.path, to: s.url.path))) }
            }
            // eerst via Wrangle naar een tijdelijke map op dezelfde schijf(en); hieronder krijgt elk bestand zijn plek
            var ready = Staging.Ready()
            if Wrangle.canSelect {
                var want: [Staging.File] = []
                for s in srcs {
                    let dst = destFor(FileInfo(mtime: s.mtimeSec, url: s.url)).appendingPathComponent(s.url.lastPathComponent)
                    if fm.fileExists(atPath: dst.path) && Offload.same(dst, s) { continue }
                    for (from, to) in partsOf(s, dst) {
                        let v = try? from.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                        want.append(Staging.File(from: from, to: to, size: Int64(v?.fileSize ?? 0), mtime: v?.contentModificationDate?.timeIntervalSince1970 ?? 0))
                    }
                }
                let bytes = want.reduce(Int64(0)) { $0 + $1.size }
                var bps = 0.0
                let count = want.count
                if !want.isEmpty {
                    ready = Staging.copy(want, mainRoot: mainRoot, backupRoot: backupRoot, title: title, progress: { phase, f, n, speedNow, left in
                        bps = bps == 0 ? speedNow : bps * 0.85 + speedNow * 0.15
                        var st = CopyStats()
                        st.phase = phase
                        let copying = phase == "Kopiëren"
                        st.file = copying ? "\(count) bestanden" : "Kopieën worden teruggelezen: \(n) van \(count)"
                        st.fileFrac = f
                        st.total = f
                        // f telt kopiëren en controleren samen; hier staat wat al gekopieerd is
                        st.bytesDone = copying ? min(Int64(f * 2 * Double(bytes)), bytes) : bytes
                        st.bytesTotal = bytes
                        st.filesDone = copying ? n : count
                        st.filesTotal = count
                        st.speed = bps
                        st.left = left
                        let snap = st
                        DispatchQueue.main.async { win.update(snap) }
                        self.setStatus("Kopiëren naar \(title): \(Int(f * 100))%")
                    }, stopped: { self.cancelFlag || win.stopped })
                    done = ready.bytes * factor
                }
            }
            defer { Staging.clean(ready.dirs) }
            var viaWrangle = 0
            var bkReady: [String: URL] = [:]       // plek op de eerste schijf -> gecontroleerde kopie op de backup
            var bkPlaced: Set<String> = []         // staat op de backup al op zijn plek (hele map tegelijk verplaatst)
            let readyTotal = ready.main.count
            var lastPlace = Date.distantPast
            let placing: () -> Void = {
                guard readyTotal > 0, viaWrangle > 0, Date().timeIntervalSince(lastPlace) > 0.25 else { return }
                lastPlace = Date()
                let n = viaWrangle
                DispatchQueue.main.async { win.placing(n, of: readyTotal) }
            }
            for s in srcs {
                var dir = destFor(FileInfo(mtime: s.mtimeSec, url: s.url))
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    var dst = dir.appendingPathComponent(s.url.lastPathComponent)
                    if fm.fileExists(atPath: dst.path) {
                        if Offload.same(dst, s) { skipped += 1; done += s.size * 2; okSources.append(s.url); mainFiles += Offload.files(dst).map { (to: $0.0, hash: String?.none, size: $0.1) }; continue }
                        // zelfde naam, ander bestand: in een submapje met datum en uur, nooit overschrijven
                        dir = dir.appendingPathComponent(stamp, isDirectory: true)
                        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                        dst = dir.appendingPathComponent(s.url.lastPathComponent)
                        if fm.fileExists(atPath: dst.path) {
                            if Offload.same(dst, s) { skipped += 1; done += s.size * 2; okSources.append(s.url); mainFiles += Offload.files(dst).map { (to: $0.0, hash: String?.none, size: $0.1) }; continue }
                            failed.append(s.url.lastPathComponent)
                            continue
                        }
                        conflicts += 1
                    }
                    let parts = partsOf(s, dst)
                    if parts.contains(where: { ready.failed.contains($0.0.path) }) { failed.append(s.url.lastPathComponent); continue }
                    // gestopt, of de kaart viel weg: alleen wat al helemaal gecontroleerd is, krijgt nog zijn plek
                    // (na het wegvallen gaat de rest vanzelf verder, zie Staging.recover)
                    if (self.cancelFlag || win.stopped || ready.paused) && (parts.isEmpty || !parts.allSatisfy({ ready.main[$0.0.path] != nil })) { continue }
                    dirsUsed.insert(dir.path)
                    // een heel pakket (Lightroom, RED-clip) dat klaarstaat: in één keer op zijn plek, niet bestand per bestand
                    var folderPlaced = false
                    if s.isDir, !parts.isEmpty, parts.allSatisfy({ ready.main[$0.0.path] != nil }) {
                        let rels = parts.map { Staging.relative($0.1.path, to: dst.path) }
                        folderPlaced = Staging.placeFolder(zip(rels, parts).map { ($0, ready.main[$1.0.path]!.url) }, to: dst)
                        if folderPlaced, parts.allSatisfy({ ready.backup[$0.0.path] != nil }), let b = mirror(dst), !fm.fileExists(atPath: b.path) {
                            try? fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
                            if Staging.placeFolder(zip(rels, parts).map { ($0, ready.backup[$1.0.path]!) }, to: b) { bkPlaced.formUnion(parts.map { $0.1.path }) }
                        }
                    }
                    // bestanden (ook die in een RED-map) één voor één kopiëren
                    if s.isDir {
                        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
                        if let en = fm.enumerator(at: s.url, includingPropertiesForKeys: [.isDirectoryKey]) {
                            for case let f as URL in en where (try? f.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                                try fm.createDirectory(at: dst.appendingPathComponent(Staging.relative(f.path, to: s.url.path)), withIntermediateDirectories: true)
                            }
                        }
                    }
                    for (from, to) in parts {
                        // grootte en datum van de gecontroleerde kopie als die er is (de kaart kan er al uit zijn)
                        let info = try? (folderPlaced ? to : ready.main[from.path]?.url ?? from).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                        let size = Int64(info?.fileSize ?? 0)
                        let hash: String
                        if let x = ready.main[from.path], folderPlaced || (try? Staging.place(x.url, to)) != nil {
                            hash = x.hash
                            viaWrangle += 1
                            placing()
                            if let b = ready.backup[from.path] { bkReady[to.path] = b }
                        } else {
                            if self.cancelFlag || win.stopped { throw CancelledError() }
                            hash = try Offload.copyVerified(from, to, onBytes: { n, phase, fileDone in
                                done += Int64(n)
                                report(phase, from.lastPathComponent, fileDone, size)
                            }, cancelled: { self.cancelFlag || win.stopped })
                        }
                        let rel = String(to.path.dropFirst(mhlRoot.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        let m = info?.contentModificationDate ?? Date()
                        hashes.append(Hashed(rel: rel, size: size, mtime: m, hash: hash))
                        if let p = Offload.relPath(to, mainRoot) {
                            mainRecs.append(["path": p, "size": size, "mtime": m.timeIntervalSince1970, "hash": hash])
                        }
                        let shown = from.lastPathComponent
                        DispatchQueue.main.async { win.verified(shown, hash: hash) }
                        okSources.append(from)
                        mainFiles.append((to: to, hash: hash, size: size))
                    }
                    // een pakket krijgt de datum van het origineel: zo wordt het de volgende keer herkend en overgeslagen
                    if s.isDir { try? fm.setAttributes([.modificationDate: s.mtime], ofItemAtPath: dst.path) }
                    copied += 1
                } catch is CancelledError {
                    break
                } catch {
                    failed.append(s.url.lastPathComponent)
                    appLog("Kopiëren mislukt: \(s.url.path): \(error)")
                }
            }
            // de controlegetallen gaan naar de catalogus; een .mhl-bestand alleen als dat aangezet is
            if !hashes.isEmpty && withMHL { Offload.writeMHL(hashes, root: mhlRoot, title: title) }
            // backup: van de eerste kopie (sneller dan de kaart, en de kaart is al vrij), met hetzelfde controlegetal
            var bkCopied = 0, bkSkipped = 0, bkFailed: [String] = []
            if backupRoot != nil && (!bkReady.isEmpty || !(self.cancelFlag || win.stopped)) {
                if bkReady.count < mainFiles.count { DispatchQueue.main.async { win.backupPhase() } }
                for f in mainFiles {
                    if (self.cancelFlag || win.stopped) && bkReady[f.to.path] == nil { continue }
                    guard let b = mirror(f.to) else { done += f.size * 2; continue }
                    if bkPlaced.contains(f.to.path), let h = f.hash {
                        bkCopied += 1
                        if let br = backupRoot, let p = Offload.relPath(b, br) {
                            bkRecs.append(["path": p, "size": f.size, "mtime": Date().timeIntervalSince1970, "hash": h])
                        }
                        continue
                    }
                    do {
                        try fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if fm.fileExists(atPath: b.path) {
                            let bs = Int64((try? b.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
                            if bs == f.size { bkSkipped += 1; done += f.size * 2; continue }
                            bkFailed.append(f.to.lastPathComponent + " (staat er al, ander bestand)")
                            done += f.size * 2
                            continue
                        }
                        if let x = bkReady[f.to.path], let h = f.hash, (try? Staging.place(x, b)) != nil {
                            bkCopied += 1
                            if let br = backupRoot, let p = Offload.relPath(b, br) {
                                bkRecs.append(["path": p, "size": f.size, "mtime": Date().timeIntervalSince1970, "hash": h])
                            }
                            continue
                        }
                        if self.cancelFlag || win.stopped { throw CancelledError() }
                        let h = try Offload.copyVerified(f.to, b, onBytes: { n, phase, fileDone in
                            done += Int64(n)
                            report(phase, "Backup: " + f.to.lastPathComponent, fileDone, f.size)
                        }, cancelled: { self.cancelFlag || win.stopped })
                        if let want = f.hash, want != h {
                            try? fm.removeItem(at: b)
                            bkFailed.append(f.to.lastPathComponent)
                            appLog("Backup: controlegetal klopt niet voor \(f.to.path)")
                            continue
                        }
                        bkCopied += 1
                        if let br = backupRoot, let p = Offload.relPath(b, br) {
                            bkRecs.append(["path": p, "size": f.size, "mtime": Date().timeIntervalSince1970, "hash": h])
                        }
                    } catch is CancelledError {
                        break
                    } catch {
                        bkFailed.append(f.to.lastPathComponent)
                        appLog("Backup mislukt: \(f.to.path): \(error)")
                    }
                }
                if !hashes.isEmpty && withMHL, let bm = mirror(mhlRoot) { Offload.writeMHL(hashes, root: bm, title: title) }
                appLog("Backup naar \(bkName ?? ""): \(bkCopied) gekopieerd, \(bkSkipped) al aanwezig, \(bkFailed.count) mislukt")
            }
            Staging.clean(ready.dirs)       // alles staat op zijn plek
            self.setStatus("")
            let stopped = self.cancelFlag || win.stopped
            appLog("Kopiëren naar \(title) klaar: \(copied) gekopieerd, \(skipped) al aanwezig, \(conflicts) dubbele naam, \(failed.count) mislukt, \(viaWrangle) bestanden via Wrangle\(stopped ? " (gestopt)" : "")\(ready.paused ? " (onderbroken)" : "")")
            // in bestanden, zoals het venster en de backup (een pakket telt hierboven als één item)
            let newFiles = mainFiles.filter { $0.hash != nil }.count
            var text = "\(newFiles) \(newFiles == 1 ? "bestand" : "bestanden") gekopieerd en gecontroleerd\(viaWrangle > 0 ? " met Wrangle" : "") (xxHash64)"
            if ready.paused { text = "Onderbroken: de kaart of een schijf viel weg. Sluit alles opnieuw aan, dan gaat Free Space vanzelf verder" }
            if skipped > 0 { text += ", \(skipped) stonden er al" }
            if conflicts > 0 { text += ", \(conflicts) met dezelfde naam maar een ander bestand (in submap \(stamp))" }
            if !failed.isEmpty { text += ". MISLUKT: \(failed.prefix(10).joined(separator: ", "))\(failed.count > 10 ? " …" : "")" }
            if let bn = bkName {
                text += ". Backup op \(bn): \(bkCopied) gekopieerd en gecontroleerd"
                if bkSkipped > 0 { text += ", \(bkSkipped) stonden er al" }
                if !bkFailed.isEmpty { text += ", MISLUKT: \(bkFailed.prefix(5).joined(separator: ", "))\(bkFailed.count > 5 ? " …" : "")" }
            }
            let mainName = mainRoot.standardizedFileURL.path == home.standardizedFileURL.path ? (Prefs.macName ?? "") : Jobs.volumeName(mainRoot)
            HashStore.save(disk: mainName, mainRecs)
            if let bn = bkName { HashStore.save(disk: bn, bkRecs) }
            if moveAfter && !stopped && !ready.paused {
                // verplaatsen naar een andere schijf: pas nu alles gekopieerd en gecontroleerd is, gaan de originelen
                // naar de prullenbak (ze zijn dus nog terug te halen). Lukte niet alles, dan alleen wat gelukt is.
                let fm = FileManager.default
                let gone = failed.isEmpty ? urls : okSources
                var trashed = 0
                for u in gone { if (try? fm.trashItem(at: u, resultingItemURL: nil)) != nil { trashed += 1 } }
                appLog("Verplaatsen: \(trashed) originelen naar de prullenbak")
                text += ". Originelen naar de prullenbak: \(trashed)"
                if let first = urls.first {
                    let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
                    if let r = Offload.volumeRoot(first) { Jobs.shared.volume(r, manual: true) } else if first.path.hasPrefix(home.path) { Jobs.shared.indexMac(manual: true) }
                }
            }
            if stopped { text = "Gestopt. " + text }
            self.notify("Kopiëren naar \(title) klaar", text)
            let okAll = failed.isEmpty && bkFailed.isEmpty && !stopped && !ready.paused
            if win.notifyWanted {      // vinkje in het kopieervenster, standaard uit
                HANotify.send(okAll ? (bkName != nil ? "Kopie en backup geslaagd" : "Kopiëren geslaagd") : "Kopiëren: niet alles gelukt",
                              "\(title): " + text)
            }
            DispatchQueue.main.async {
                win.finish(ok: okAll, text: text, folder: dirsUsed.sorted().first, stay: conflicts > 0)
                // wat erbij kwam meteen in de open kolommen tonen (het opnieuw inlezen duurt even)
                let destRoot = Offload.volumeRoot(firstDest) ?? FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
                let destName = Offload.volumeRoot(firstDest).map { Jobs.volumeName($0) } ?? (Prefs.macName ?? "")
                let added: [[String: Any]] = mainFiles.filter { $0.hash != nil }.prefix(5000).compactMap { f -> [String: Any]? in
                    let rp = destRoot.standardizedFileURL.path, fp = f.to.standardizedFileURL.path
                    guard fp.hasPrefix(rp) else { return nil }
                    return ["path": "/" + String(fp.dropFirst(rp.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")),
                            "size": f.size, "mtime": Date().timeIntervalSince1970]
                }
                if !added.isEmpty, let d = try? JSONSerialization.data(withJSONObject: [destName, added]), let js = String(data: d, encoding: .utf8) {
                    (NSApp.delegate as? AppDelegate)?.main.runJS("if(window.addCopied) addCopied.apply(null, \(js));")
                }
                // meteen tonen dat deze bestanden nu ook ergens anders staan (de echte gegevens volgen na het inlezen)
                if let first = okSources.first, let root = Offload.volumeRoot(first) {
                    let rels = okSources.map { "/" + String($0.path.dropFirst(root.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
                    if let d = try? JSONSerialization.data(withJSONObject: [Jobs.volumeName(root), rels]), let js = String(data: d, encoding: .utf8) {
                        (NSApp.delegate as? AppDelegate)?.main.runJS("if(window.markCopied) markCopied.apply(null, \(js));")
                    }
                }
                if let v = rescan { Jobs.shared.volume(v, manual: true) } else { Jobs.shared.indexMac(manual: true) }
                if let br = backupRoot, bkCopied > 0 {
                    if br.path == home.path { Jobs.shared.indexMac(manual: true) } else { Jobs.shared.volume(br, manual: true) }
                }
            }
        }
    }

    /// Kopiëren met controlegetal (xxHash64). Lezen en schrijven lopen tegelijk (de ene thread leest het volgende
    /// stuk terwijl de andere schrijft), het controlegetal van het origineel wordt onderweg berekend.
    /// Daarna wordt de kopie opnieuw van de schijf gelezen (zonder cache) en vergeleken.
    /// Pas als alles klopt, krijgt het bestand zijn echte naam.
    static func copyVerified(_ from: URL, _ to: URL, onBytes: (Int, String, Int64) -> Void, cancelled: @escaping () -> Bool) throws -> String {
        let tmp = to.deletingLastPathComponent().appendingPathComponent("." + to.lastPathComponent + ".kopie")
        let fm = FileManager.default
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: nil) else { throw APIError(message: "Kan niet schrijven in \(tmp.deletingLastPathComponent().path)") }
        let input = try FileHandle(forReadingFrom: from)
        let output = try FileHandle(forWritingTo: tmp)
        _ = fcntl(input.fileDescriptor, F_NOCACHE, 1)
        _ = fcntl(output.fileDescriptor, F_NOCACHE, 1)
        let chunk = 16 << 20
        let pipe = ChunkPipe(slots: 4)
        let src = HashBox()
        let readerDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            while !pipe.stopped {
                do {
                    let data = try autoreleasepool { () throws -> Data in try input.read(upToCount: chunk) ?? Data() }
                    if data.isEmpty { break }
                    src.hash.update(data)
                    pipe.put(data)
                } catch {
                    src.error = error
                    break
                }
            }
            pipe.put(nil)
            readerDone.signal()
        }
        var fileDone: Int64 = 0
        var writeError: Error? = nil
        var wasCancelled = false
        while let data = pipe.take() {
            if writeError != nil || wasCancelled { continue }          // de lezer afmaken, dan stoppen
            if cancelled() { wasCancelled = true; pipe.stop(); continue }
            do {
                try output.write(contentsOf: data)
                fileDone += Int64(data.count)
                onBytes(data.count, "Kopiëren", fileDone)
            } catch {
                writeError = error
                pipe.stop()
            }
        }
        readerDone.wait()
        if writeError == nil && !wasCancelled && src.error == nil {
            do { try output.synchronize() } catch { writeError = error }
        }
        try? output.close()
        try? input.close()
        if wasCancelled { try? fm.removeItem(at: tmp); throw CancelledError() }
        if let e = src.error ?? writeError { try? fm.removeItem(at: tmp); throw e }
        // controle: de kopie opnieuw lezen, rechtstreeks van de schijf
        let check = try FileHandle(forReadingFrom: tmp)
        _ = fcntl(check.fileDescriptor, F_NOCACHE, 1)
        var h2 = XXH64()
        var vDone: Int64 = 0
        while true {
            if cancelled() { try? check.close(); try? fm.removeItem(at: tmp); throw CancelledError() }
            let data = try autoreleasepool { () throws -> Data in try check.read(upToCount: chunk) ?? Data() }
            if data.isEmpty { break }
            h2.update(data)
            vDone += Int64(data.count)
            onBytes(data.count, "Controleren", vDone)
        }
        try? check.close()
        let a = src.hash.hex()
        let b = h2.hex()
        guard a == b, vDone == fileDone else {
            try? fm.removeItem(at: tmp)
            throw APIError(message: "Controle mislukt voor \(from.lastPathComponent): de kopie is niet gelijk aan het origineel")
        }
        if let m = (try? from.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate {
            try? fm.setAttributes([.modificationDate: m], ofItemAtPath: tmp.path)
        }
        try fm.moveItem(at: tmp, to: to)
        return a
    }

    /// Rapport met de controlegetallen (MHL 1.1, leesbaar voor o.a. Silverstack en ShotPut).
    static func writeMHL(_ items: [Hashed], root: URL, title: String) {
        let iso = ISO8601DateFormatter()
        let esc: (String) -> String = { $0.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<hashlist version=\"1.1\">\n"
        x += "  <creatorinfo>\n    <name>\(esc(Prefs.userName ?? ""))</name>\n    <hostname>\(esc(Host.current().localizedName ?? ""))</hostname>\n"
        x += "    <tool>Free Space \(appVersion)</tool>\n    <startdate>\(iso.string(from: Date()))</startdate>\n"
        x += "    <finishdate>\(iso.string(from: Date()))</finishdate>\n  </creatorinfo>\n"
        for h in items {
            x += "  <hash>\n    <file>\(esc(h.rel))</file>\n    <size>\(h.size)</size>\n"
            x += "    <lastmodificationdate>\(iso.string(from: h.mtime))</lastmodificationdate>\n"
            x += "    <xxhash64be>\(h.hash)</xxhash64be>\n    <hashdate>\(iso.string(from: Date()))</hashdate>\n  </hash>\n"
        }
        x += "</hashlist>\n"
        let f = DateFormatter()
        f.dateFormat = "yyMMdd_HHmmss"
        let url = root.appendingPathComponent("FreeSpace_\(f.string(from: Date())).mhl")
        try? x.data(using: .utf8)?.write(to: url)
        appLog("MHL-rapport: \(url.path)")
    }

    static func duration(_ s: Double) -> String {
        if s < 60 { return "\(Int(s)) s" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        return "\(Int(s / 3600)) u \(Int(s.truncatingRemainder(dividingBy: 3600) / 60)) min"
    }

    struct FileInfo { let mtime: Double; var url: URL? = nil }

    /// Zelfde bestand: zelfde grootte en (bijna) dezelfde datum.
    /// Pad binnen de schijf (of binnen je thuismap voor de Mac), zoals de catalogus het kent: "/map/bestand".
    static func relPath(_ u: URL, _ root: URL) -> String? {
        // meestal genoeg: de twee paden vergelijken. standardizedFileURL vraagt elke map op bij de schijf,
        // dat kost op ExFAT meer tijd dan het hernoemen zelf (duizenden bestanden na een kopie).
        let r = root.path, p = u.path
        if r != "/", p.hasPrefix(r + "/"), !p.contains("/../"), !p.contains("/./"), !p.contains("//"), !p.hasSuffix("/..") {
            return String(p.dropFirst(r.count))
        }
        let rp = root.standardizedFileURL.path, up = u.standardizedFileURL.path
        guard up == rp || rp == "/" || up.hasPrefix(rp + "/") else { return nil }
        return "/" + String(up.dropFirst(rp.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Mappen behouden hun structuur: de bovenste gekozen map komt in de doelmap, met alles erin.
    static func keepStructure(_ picked: [URL], into dest: URL) -> (FileInfo) -> URL {
        let dirs = picked.filter { $0.hasDirectoryPath || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        return { file in
            guard let u = file.url else { return dest }
            let up = u.deletingLastPathComponent().standardizedFileURL.path
            for d in dirs {
                let sp = d.standardizedFileURL.path
                if up == sp || up.hasPrefix(sp + "/") {
                    return dest.appendingPathComponent(d.lastPathComponent + String(up.dropFirst(sp.count)), isDirectory: true)
                }
            }
            return dest
        }
    }

    /// Alle bestanden onder dit pad (één bestand, of alles in een map zoals een RED-clip), met grootte.
    static func files(_ u: URL) -> [(URL, Int64)] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { return [] }
        if !isDir.boolValue { return [(u, Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))] }
        var out: [(URL, Int64)] = []
        if let en = fm.enumerator(at: u, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) {
            for case let f as URL in en where !f.lastPathComponent.hasPrefix("._") {
                let v = try? f.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if v?.isDirectory != true { out.append((f, Int64(v?.fileSize ?? 0))) }
            }
        }
        return out
    }

    static func same(_ dst: URL, _ s: Source) -> Bool {
        let size: Int64 = s.isDir ? Indexer.bundleSize(dst) : Int64((try? dst.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
        let m = (try? dst.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        return size == s.size && abs(m - s.mtimeSec) < 3
    }

    func cancel() { cancelFlag = true }

    private func setStatus(_ s: String) {
        DispatchQueue.main.async {
            self.status = s
            NotificationCenter.default.post(name: .jobsChanged, object: nil)
        }
    }

    private func alert(_ t: String, _ x: String) {
        DispatchQueue.main.async {
            let a = NSAlert()
            a.messageText = t
            a.informativeText = x
            a.runModal()
        }
    }

    private func notify(_ title: String, _ body: String) {
        Jobs.shared.notifyPublic(title, body)
    }
}

/// Stukken van een bestand van de lees-thread naar de schrijf-thread, met een vast aantal plaatsen
/// (zo blijft het geheugengebruik beperkt). nil = einde.
final class ChunkPipe {
    private var items: [Data?] = []
    private let lock = NSLock()
    private let filled = DispatchSemaphore(value: 0)
    private let free: DispatchSemaphore
    private var _stopped = false
    init(slots: Int) { free = DispatchSemaphore(value: slots) }
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return _stopped }
    func stop() { lock.lock(); _stopped = true; lock.unlock() }
    func put(_ d: Data?) {
        free.wait()
        lock.lock(); items.append(d); lock.unlock()
        filled.signal()
    }
    func take() -> Data? {
        filled.wait()
        lock.lock(); let d = items.removeFirst(); lock.unlock()
        free.signal()
        return d
    }
}

/// Controlegetal en fout van de lees-thread (pas gelezen als die klaar is).
final class HashBox {
    var hash = XXH64()
    var error: Error?
}

/// Controlegetallen naar de catalogus (in plaats van .mhl-bestanden tussen de beelden).
enum HashStore {
    /// De catalogus die nu open is (Home Assistant, of de werkkopie op deze Mac die het later doorgeeft).
    static func base() -> URL? {
        let get = { (NSApp.delegate as? AppDelegate)?.main.activeURL }
        return Thread.isMainThread ? get() : DispatchQueue.main.sync(execute: get)
    }

    static func save(disk: String, _ items: [[String: Any]]) {
        guard !disk.isEmpty, !items.isEmpty, let b = base() else { return }
        let user = Prefs.userName ?? ""
        DispatchQueue.global(qos: .utility).async {
            var i = 0
            while i < items.count {
                let part = Array(items[i..<min(i + 2000, items.count)])
                do { _ = try API.post(b, "api/hashes", ["disk": disk, "items": part, "algo": "xxhash64be", "by": user]) }
                catch { appLog("Controlegetallen naar de catalogus mislukt: \(error)"); return }
                i += 2000
            }
            appLog("Controlegetallen bewaard in de catalogus: \(items.count) voor \(disk)")
        }
    }
}

// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

/// Losse bestanden, mappen en een submap per camera via Wrangle, zonder de mappenindeling te veranderen.
/// Wrangle kopieert en controleert de selectie naar een tijdelijke map op dezelfde schijf (`.freespace-kopie`),
/// daarna krijgt elk gecontroleerd bestand zijn echte plek door het te hernoemen: er wordt niets opnieuw gekopieerd.
/// Bij elke tijdelijke map staat een plan (plan.json). Valt de app of de Mac uit, dan maakt `recover` het af.
enum Staging {
    static let folder = ".freespace-kopie"

    struct Item: Codable {
        let src: String        // pad binnen de bron, zoals in het verslag van Wrangle
        let to: String         // waar het moet komen, vanaf de hoofdmap van de schijf (of je thuismap)
        let size: Int64
        let mtime: Double
    }
    struct Plan: Codable {
        var job: String        // leeg = net gestart, nummer nog niet bekend
        let source: String     // de map waar Wrangle uit kopieert
        let started: Double
        let mac: String        // een schijf kan intussen aan een andere Mac hangen: die blijft eraf
        let index: Int         // de hoeveelste bestemming van de opdracht (0 = project, 1 = backup)
        let title: String
        let items: [Item]
    }
    struct File { let from: URL; let to: URL; let size: Int64; let mtime: Double }

    /// Wat er klaarstaat na het kopiëren.
    struct Ready {
        var main: [String: (url: URL, hash: String)] = [:]     // bronpad -> gecontroleerde kopie op de schijf
        var backup: [String: URL] = [:]                        // bronpad -> gecontroleerde kopie op de backup
        var failed: Set<String> = []                           // door Wrangle geprobeerd en niet gelukt
        var dirs: [URL] = []
        var bytes: Int64 = 0
        var paused = false                                     // de kaart viel weg: later verder
    }

    private static let macID: String = {
        var id = [UInt8](repeating: 0, count: 16)
        var wait = timespec(tv_sec: 2, tv_nsec: 0)
        return gethostuuid(&id, &wait) == 0 ? id.map { String(format: "%02x", $0) }.joined() : (Prefs.macName ?? "Mac")
    }()

    private static let lock = NSLock()
    private static var active: Set<String> = []                // tijdelijke mappen waar nu aan gewerkt wordt
    private static var told: Set<String> = []                  // hierover is al een melding gegeven
    private static let queue = DispatchQueue(label: "onderbroken-kopie", qos: .utility)

    private static func setActive(_ d: URL, _ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        if on { active.insert(d.lastPathComponent) } else { active.remove(d.lastPathComponent) }
    }
    private static func isActive(_ d: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return active.contains(d.lastPathComponent)
    }

    // MARK: verplaatsen naar de echte plek

    /// Hernoemen zonder ooit te overschrijven. Een fout als er al iets staat.
    static func place(_ from: URL, _ to: URL) throws {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return }
        let e = errno
        // niet elk bestandssysteem kent "alleen als er niets staat": moveItem weigert ook als er iets staat
        if e == ENOTSUP || e == EINVAL { try FileManager.default.moveItem(at: from, to: to); return }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(e))
    }

    /// Een heel pakket in één keer op zijn plek zetten. parts: pad binnen het pakket en waar de gecontroleerde kopie staat.
    /// Alleen als er nog niets staat en de tijdelijke map precies deze bestanden bevat; anders false (dan bestand per bestand).
    static func placeFolder(_ parts: [(rel: String, at: URL)], to: URL) -> Bool {
        let fm = FileManager.default
        guard let p = parts.first, p.at.path.hasSuffix("/" + p.rel) else { return false }
        let from = String(p.at.path.dropLast(p.rel.count + 1))
        // niet de map van Wrangle zelf (daar staat ook ascmhl in): die heeft altijd de tijdelijke map als ouder
        let c = (from as NSString).pathComponents
        guard let i = c.lastIndex(of: folder), c.count > i + 3 else { return false }
        guard parts.allSatisfy({ $0.at.path == from + "/" + $0.rel }), !fm.fileExists(atPath: to.path) else { return false }
        let have = Offload.files(URL(fileURLWithPath: from, isDirectory: true)).map { relative($0.0.path, to: from) }
        guard Set(have) == Set(parts.map { $0.rel }) else { return false }
        return (try? place(URL(fileURLWithPath: from, isDirectory: true), to)) != nil
    }

    /// Tijdelijke mappen weghalen (alleen onze eigen map, met kopieën en de ascmhl van Wrangle).
    static func clean(_ dirs: [URL]) {
        for d in dirs {
            let parent = d.deletingLastPathComponent()
            guard parent.lastPathComponent == folder else { continue }
            try? FileManager.default.removeItem(at: d)
            rmdir(parent.path)          // alleen als ze leeg is
            setActive(d, false)
        }
    }

    // MARK: kopiëren

    /// Groepen met een gemeenschappelijke map: Wrangle kopieert altijd vanuit één map. Per schijf minstens één groep,
    /// en niet meer dan ongeveer 400 kB aan paden per opdracht (grens van macOS voor een opdrachtregel).
    static func groups(_ files: [File]) -> [(base: String, files: [File])] {
        var out: [(base: String, files: [File])] = []
        let perDisk = Dictionary(grouping: files) { Offload.volumeRoot($0.from)?.path ?? "/" }
        for key in perDisk.keys.sorted() {
            var part: [File] = [], len = 0
            func flush() {
                guard let f = part.first else { return }
                var base = f.from.deletingLastPathComponent().pathComponents
                for x in part {
                    let c = x.from.deletingLastPathComponent().pathComponents
                    base = Array(zip(base, c).prefix { $0 == $1 }.map { $0.0 })
                }
                out.append((NSString.path(withComponents: base), part))
                part = []; len = 0
            }
            for f in perDisk[key]! {
                let n = f.from.path.utf8.count + 16
                if len + n > 400_000 { flush() }
                part.append(f); len += n
            }
            flush()
        }
        return out
    }

    static func relative(_ path: String, to base: String) -> String {
        base == "/" ? String(path.dropFirst()) : String(path.dropFirst(base.count + 1))
    }

    /// Bestanden kopiëren naar de tijdelijke map op de schijf (en op de backup tegelijk).
    /// Wat Wrangle niet aankan (weigert vooraf), komt niet terug in `main` of `failed`: dat kopieert Free Space zelf.
    static func copy(_ files: [File], mainRoot: URL, backupRoot: URL?, title: String,
                     progress: @escaping (String, Double, Int, Double, Double?) -> Void, stopped: @escaping () -> Bool) -> Ready {
        var ready = Ready()
        let fm = FileManager.default
        var filesBefore = 0
        let total = max(files.reduce(Int64(0)) { $0 + $1.size }, 1)
        var before: Int64 = 0
        let roots = [mainRoot] + (backupRoot.map { [$0] } ?? [])
        for g in groups(files) {
            if stopped() || ready.paused { break }
            let size = g.files.reduce(Int64(0)) { $0 + $1.size }
            defer { before += size; filesBefore += g.files.count }
            let id = UUID().uuidString
            let dirs = roots.map { $0.appendingPathComponent(folder, isDirectory: true).appendingPathComponent(id, isDirectory: true) }
            var items: [Item] = []
            for f in g.files {
                guard let to = Offload.relPath(f.to, mainRoot) else { break }
                items.append(Item(src: relative(f.from.path, to: g.base), to: to, size: f.size, mtime: f.mtime))
            }
            guard items.count == g.files.count else { continue }
            for d in dirs { setActive(d, true) }
            // het plan staat er voor Wrangle begint: valt alles uit, dan is altijd te vinden wat dit was
            let started = Date().timeIntervalSince1970
            func save(_ job: String) throws {
                for (i, d) in dirs.enumerated() {
                    let p = Plan(job: job, source: g.base, started: started, mac: macID, index: i, title: title, items: items)
                    try JSONEncoder().encode(p).write(to: d.appendingPathComponent("plan.json"), options: .atomic)
                }
            }
            do {
                for d in dirs { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
                try save("")
            } catch {
                appLog("Tijdelijke map maken lukt niet: \(error.localizedDescription)")
                clean(dirs)
                continue
            }
            let est = CopyEta(items.map { (path: $0.src, size: $0.size) })
            let r = Wrangle.offload(URL(fileURLWithPath: g.base, isDirectory: true), to: dirs, name: "kopie", only: items.map { $0.src },
                                    onJob: { job in
                do { try save(job) } catch { appLog("Plan bewaren lukt niet: \(error.localizedDescription)") }
            }, scanned: { _, _ in }, progress: { stage, done, tot, bps, _ in
                let f = tot > 0 ? Double(done) / Double(tot) : 0
                let verify = stage.hasPrefix("verif")
                let part = verify ? 0.5 + f * 0.5 : f * 0.5
                progress(verify ? "Controleren" : "Kopiëren", (Double(before) + part * Double(size)) / Double(total),
                         filesBefore + est.filesDone(Int64(f * Double(est.bytes))), bps, est.left(verify: verify, fraction: f))
            }, stopped: stopped)
            if r.outcome == "paused" {
                // de kaart viel weg: alles laten staan, het gaat verder zodra ze er weer in zit
                ready.paused = true
                for d in dirs { setActive(d, false) }
                continue
            }
            if r.files.isEmpty {
                if !stopped() { appLog("Wrangle kopieerde deze selectie niet (\(r.outcome): \(r.message)), Free Space kopieert zelf") }
                clean(dirs)
                continue
            }
            ready.dirs += dirs
            let byRel = Dictionary(r.files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            for (f, it) in zip(g.files, items) {
                guard let x = byRel[it.src] else { continue }
                if x.ok.first == true, let h = x.hash, let root = r.roots.first {
                    ready.main[f.from.path] = (root.appendingPathComponent(it.src), h)
                    ready.bytes += f.size
                    if x.ok.count > 1, x.ok[1], r.roots.count > 1 { ready.backup[f.from.path] = r.roots[1].appendingPathComponent(it.src) }
                } else if !stopped() {
                    ready.failed.insert(f.from.path)
                }
            }
        }
        return ready
    }

    // MARK: een onderbroken kopie afmaken

    /// Zoekt op alle aangesloten schijven (en in je thuismap) naar een kopie die niet afgemaakt is.
    /// Bij het starten van de app en telkens er een schijf of kaart bijkomt.
    static func recover() {
        queue.async {
            guard Wrangle.tool != nil else { return }
            let fm = FileManager.default
            let vols = fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
            let roots = [fm.homeDirectoryForCurrentUser] + vols.filter { $0.path.hasPrefix("/Volumes/") }
            for root in roots {
                let box = root.appendingPathComponent(folder, isDirectory: true)
                for d in (try? fm.contentsOfDirectory(at: box, includingPropertiesForKeys: nil)) ?? [] where !isActive(d) {
                    guard let data = try? Data(contentsOf: d.appendingPathComponent("plan.json")),
                          var plan = try? JSONDecoder().decode(Plan.self, from: data), plan.mac == macID else { continue }
                    if plan.job.isEmpty {
                        guard let jobs = Wrangle.jobs() else { continue }
                        // de eerste opdracht van deze map na het schrijven van het plan (niet een latere kopie van dezelfde kaart)
                        guard let j = jobs.filter({ $0.source == plan.source && $0.created > plan.started - 2 && $0.created < plan.started + 60 })
                            .min(by: { $0.created < $1.created }) else {
                            clean([d])          // Wrangle was nog niet begonnen: er staat niets in
                            continue
                        }
                        plan.job = j.id
                    }
                    setActive(d, true)
                    finish(plan, dir: d, root: root)
                    setActive(d, false)
                }
            }
        }
    }

    /// Eén onderbroken kopie: laten verdergaan als de kaart er is, en de gecontroleerde bestanden op hun plek zetten.
    private static func finish(_ plan: Plan, dir: URL, root: URL) {
        let fm = FileManager.default
        let isHome = !root.path.hasPrefix("/Volumes/")
        let disk = isHome ? (Prefs.macName ?? "") : Jobs.volumeName(root)
        guard HashStore.base() != nil else { return }        // nog geen catalogus open: de volgende keer
        guard var r = Wrangle.report(plan.job) else {
            tell(dir, nil, nil, log: "Onderbroken kopie op \(disk): Wrangle kent opdracht \(plan.job) niet op deze Mac, niets gewijzigd")
            return
        }
        if r.outcome == "paused" {
            guard let src = r.source, fm.fileExists(atPath: src), let again = Wrangle.resume(plan.job) else {
                tell(dir, "Kopie naar \(plan.title) is niet af", "Sluit de kaart en de schijven opnieuw aan, dan gaat Free Space vanzelf verder.",
                     log: "Onderbroken kopie op \(disk) wacht op de bron (\(r.source ?? "?"))")
                return
            }
            r = again
        }
        // hoort deze opdracht echt bij deze tijdelijke map? Zo niet: niets verplaatsen en niets opruimen
        guard r.roots.isEmpty || r.roots.contains(where: { $0.path.contains(dir.lastPathComponent) }) else {
            tell(dir, nil, nil, log: "Onderbroken kopie op \(disk): opdracht \(plan.job) hoort niet bij \(dir.path), niets gewijzigd")
            return
        }
        let byRel = Dictionary(r.files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let box = r.roots.indices.contains(plan.index) ? r.roots[plan.index].lastPathComponent : "kopie"
        var recs: [[String: Any]] = []
        var bad = 0, lost = 0        // lost: gecontroleerd volgens Wrangle, maar niet te vinden
        for it in plan.items {
            let from = dir.appendingPathComponent(box).appendingPathComponent(it.src)
            guard fm.fileExists(atPath: from.path) else {
                // al op zijn plek gezet voor de onderbreking, of nooit gekopieerd
                if !fm.fileExists(atPath: root.appendingPathComponent(String(it.to.dropFirst())).path) {
                    bad += 1
                    if byRel[it.src]?.ok.indices.contains(plan.index) == true, byRel[it.src]!.ok[plan.index] { lost += 1 }
                    appLog("Onderbroken kopie: \(it.src) staat niet in de tijdelijke map")
                }
                continue
            }
            guard let x = byRel[it.src], x.ok.indices.contains(plan.index), x.ok[plan.index], let h = x.hash else {
                bad += 1
                appLog("Onderbroken kopie: \(it.src) is niet gecontroleerd door Wrangle")
                continue
            }
            var to = root.appendingPathComponent(String(it.to.dropFirst()))
            if fm.fileExists(atPath: to.path) {
                let v = try? to.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                if Int64(v?.fileSize ?? -1) == it.size, abs((v?.contentModificationDate?.timeIntervalSince1970 ?? 0) - it.mtime) < 3 { continue }
                to = to.deletingLastPathComponent().appendingPathComponent("hersteld_\(plan.job)", isDirectory: true).appendingPathComponent(to.lastPathComponent)
            }
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try place(from, to)
                if let p = Offload.relPath(to, root) { recs.append(["path": p, "size": it.size, "mtime": it.mtime, "hash": h]) }
            } catch {
                appLog("Onderbroken kopie: \(from.path) kon niet op zijn plek: \(error.localizedDescription)")
                return          // alles laten staan, de volgende keer opnieuw
            }
        }
        // klopt er iets niet, dan blijft de tijdelijke map staan: nooit iets opruimen dat nog nodig kan zijn
        if lost == 0 { clean([dir]) } else { appLog("Onderbroken kopie: \(dir.path) blijft staan, \(lost) bestanden niet gevonden") }
        HashStore.save(disk: disk, recs)
        if recs.isEmpty && bad == 0 { return }          // alles stond al op zijn plek, alleen het opruimen was niet gebeurd
        appLog("Onderbroken kopie op \(disk) afgemaakt: \(recs.count) bestanden op hun plek, \(bad) niet gekopieerd")
        Jobs.shared.notifyPublic(bad == 0 ? "Onderbroken kopie afgemaakt" : "Onderbroken kopie: niet alles staat erop",
                                 "\(plan.title) op \(disk): \(recs.count) bestanden gecontroleerd en op hun plek gezet"
                                 + (bad > 0 ? ". \(bad) werden niet gekopieerd: kopieer de kaart opnieuw, wat er al staat wordt overgeslagen." : "."))
        DispatchQueue.main.async { if isHome { Jobs.shared.indexMac(manual: true) } else { Jobs.shared.volume(root, manual: true) } }
    }

    private static func tell(_ dir: URL, _ title: String?, _ text: String?, log: String) {
        lock.lock(); let new = told.insert(dir.lastPathComponent).inserted; lock.unlock()
        guard new else { return }
        appLog(log)
        if let t = title { Jobs.shared.notifyPublic(t, text ?? "") }
    }
}

// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit

/// "Stuur naar…": bestanden naar en van andere toestellen op het netwerk (Free Space of LocalSend).
/// Het werk gebeurt in sharing.py en send.py, in een eigen proces dat pas start als het nodig is. We praten met één JSON
/// per regel. Stopt de app, dan sluit stdin en stopt dat proces ook. De pagina kiest nooit zelf een pad.
final class Share: NSObject {
    static let shared = Share()
    private var process: Process?
    private var input: FileHandle?
    private var last: String?                   // laatste stand, voor een pagina die pas laadt
    private var dest: String?                   // waar de laatste ontvangst staat
    private var awake: NSObjectProtocol?        // de Mac niet laten slapen zolang er iets loopt
    private var window: MainWindowController? { (NSApp.delegate as? AppDelegate)?.main }

    private var open = false                    // staat het venster van Free Space open?
    private var asked = false                   // de gebruiker koos zelf iets: dan ook een fout tonen
    private var broken = false                  // al eens vanzelf gestopt: niet bij elke klik opnieuw proberen

    private var ask: [String: Any]?             // het verzoek dat op antwoord wacht
    private var shownAsk: String?               // en waarvoor er een melding staat

    /// Venster open of dicht, van belang bij "Als Free Space open is". Klein in het Dock of verborgen is nog altijd open.
    func windowChanged() {
        // luisteren doet macOS de vraag over het netwerk stellen: niet voor wie nog nooit iets wilde sturen
        guard NetAccess.wanted, let w = window?.window else { return }
        let now = w.isVisible || w.isMiniaturized || (NSApp.isHidden && open)
        let changed = now != open
        open = now
        if process != nil {
            if changed { tell(["cmd": "window", "open": now]) }
        } else if !broken, Prefs.receive == "always" || (Prefs.receive == "open" && now) {
            start()
        }
    }

    /// De pagina is (opnieuw) geladen.
    func pageLoaded() {
        window?.runJS("if(window.sendReady) sendReady();")
        loaded = true
        if showWhenLoaded { showWhenLoaded = false; window?.runJS("if(window.sendShow) sendShow();") }
        if let s = last { window?.runJS("if(window.winSend) winSend(\(s));") }
    }
    private var loaded = false                  // staat er een pagina in het venster?
    private var showWhenLoaded = false          // bestanden uit Finder kwamen binnen voor de pagina er was

    /// De gebruiker wil iets sturen: vanaf nu mag macOS zijn vraag stellen. De uitleg staat in het venster "Stuur naar…".
    private func using() {
        asked = true
        Prefs.netAsked = true
        open = window?.window.map { $0.isVisible || $0.isMiniaturized } ?? open
        NetAccess.shared.refresh()
    }

    /// Berichten van de pagina: send… en recv….
    func handle(_ cmd: String, _ m: [String: Any]) {
        asked = true
        switch cmd {
        case "sendPick": pick(folder: m["folder"] as? Bool == true)
        case "recvPick": pickPlace()
        case "recvPlace": tell(["cmd": cmd, "custom": m["custom"] as? Bool == true, "project": m["project"] as? Bool == true])      // nooit een pad van de pagina
        case "recvFolder": if let d = dest { NSWorkspace.shared.open(URL(fileURLWithPath: d, isDirectory: true)) }
        case "recvSet":
            guard let mode = m["mode"] as? String, ["open", "always", "never"].contains(mode) else { return }
            Prefs.receive = mode
            tell(m)
        case "sendOpen": using(); tell(["cmd": cmd, "name": Prefs.macShownName])
        case "sendClose", "sendClear", "sendFind", "sendGo", "sendStop", "recvAnswer", "recvStop":
            if process != nil { tell(m) }       // zonder proces valt er niets te stoppen of te sluiten
        default: break
        }
    }

    /// Rechtermuisknop in Finder: de gebruiker koos deze bestanden zelf.
    func send(files: [String]) {
        using()
        if loaded { window?.runJS("if(window.sendShow) sendShow();") } else { showWhenLoaded = true }
        tell(["cmd": "sendItems", "name": Prefs.macShownName, "paths": files, "wanted": files.count, "there": true])
    }

    /// Rechtermuisknop in de catalogus: bestanden en mappen van een aangesloten schijf of van deze Mac.
    func send(disk: String, paths: [String]) {
        using()
        DispatchQueue.global(qos: .userInitiated).async {
            let root = disk == "/" ? nil : Offload.mount(disk)
            let found = root.map { r in paths.compactMap { Self.inside(r, $0) } } ?? []
            DispatchQueue.main.async {
                self.tell(["cmd": "sendItems", "name": Prefs.macShownName, "paths": found, "wanted": paths.count, "there": root != nil])
            }
        }
    }

    /// Pad uit de catalogus > pad op de schijf, of nil als het er niet (meer) is. Een pad kan van een server van het team
    /// komen: het mag nooit buiten deze schijf uitkomen, ook niet via een koppeling.
    static func inside(_ root: URL, _ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        func real(_ p: String) -> String? {
            guard let r = realpath(p, nil) else { return nil }
            defer { free(r) }
            return String(cString: r)
        }
        guard let top = real(root.path), let full = real(root.path + "/" + parts.joined(separator: "/")) else { return nil }
        return full.hasPrefix(top + "/") ? full : nil
    }

    private func pick(folder: Bool) {
        guard let w = window?.window else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = folder
        p.canChooseFiles = !folder
        p.allowsMultipleSelection = true
        p.prompt = "Kiezen"
        p.message = folder ? "Kies de map die je wil sturen" : "Kies de bestanden die je wil sturen"
        // als blad: runModal vanuit de pagina kan de app laten vastlopen
        p.beginSheetModal(for: w) { r in
            if r == .OK { self.tell(["cmd": "sendPaths", "paths": p.urls.map { $0.path }]) }
        }
    }

    /// "Zelf kiezen…" bij de vraag om iets aan te nemen.
    private func pickPlace() {
        guard let w = window?.window else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Hier bewaren"
        p.message = "Kies de map waar de bestanden komen"
        if let last = Prefs.receiveFolder, Offload.reachableWithoutWaiting(last) { p.directoryURL = URL(fileURLWithPath: last) }
        p.beginSheetModal(for: w) { r in
            guard r == .OK, let u = p.url else { return }
            Prefs.receiveFolder = u.path
            self.tell(["cmd": "recvPlace", "custom": true, "path": u.path])
        }
    }

    // MARK: het proces

    private func tell(_ m: [String: Any]) {
        guard start(), let d = try? JSONSerialization.data(withJSONObject: m) else { return }
        do { try input?.write(contentsOf: d + Data([10])) } catch { appLog("Sturen: opdracht niet doorgegeven: \(error)") }
    }

    @discardableResult
    private func start() -> Bool {
        if process?.isRunning == true { return true }
        guard let dir = LocalServer.shared.serverDir else { return false }
        let p = Process(), i = Pipe(), o = Pipe(), e = Pipe()
        p.executableURL = LocalServer.python
        p.arguments = ["-u", dir.appendingPathComponent("sharing.py").path]
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        p.environment = env
        p.standardInput = i
        p.standardOutput = o
        p.standardError = e
        // is het proces weg terwijl we schrijven: een fout, geen signaal dat de hele app stopt
        _ = fcntl(i.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        lines(o) { [weak self] l in DispatchQueue.main.async { self?.heard(l) } }
        lines(e) { l in if !l.isEmpty { appLog(l) } }
        p.terminationHandler = { [weak self] p in DispatchQueue.main.async { self?.ended(p) } }
        do { try p.run() } catch {
            appLog("Sturen start niet: \(error)")
            broken = true
            guard asked else { return false }
            show(["open": false, "receive": Prefs.receive, "items": [], "peers": [], "result": ["error": "Het onderdeel om te sturen start niet: \(error.localizedDescription)"]])
            return false
        }
        process = p
        input = i.fileHandleForWriting
        // eigen sleutel van dit toestel: blijft op deze Mac
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Schijfcatalogus/toestel")
        let first: [String: Any] = ["folder": folder.path, "name": Prefs.macShownName, "mode": Prefs.receive, "window": open,
                                    "pick": true, "projects": true, "custom": Prefs.receiveFolder ?? ""]
        if let d = try? JSONSerialization.data(withJSONObject: first) { try? input?.write(contentsOf: d + Data([10])) }
        return true
    }

    /// Hele regels uit een pijp; wat half binnenkomt, wacht op de rest.
    private func lines(_ pipe: Pipe, _ got: @escaping (String) -> Void) {
        var rest = Data()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            rest.append(d)
            while let n = rest.firstIndex(of: 10) {
                got(String(decoding: rest[rest.startIndex..<n], as: UTF8.self))
                rest = Data(rest[(n + 1)...])
            }
        }
    }

    private func heard(_ line: String) {
        guard let m = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return }
        if let s = m["state"] as? [String: Any] {
            if let d = (s["result"] as? [String: Any])?["dest"] as? String { dest = d }
            let now = s["job"] is [String: Any] || s["incoming"] is [String: Any]
            if busy, !now, let r = s["result"] as? [String: Any], (r["sent"] as? Int ?? 0) > 0 || (r["received"] as? Int ?? 0) > 0 { Prefs.sendCount += 1 }
            busy = now
            keepAwake(now)
            askChanged(s["ask"] as? [String: Any])
            show(s)
        } else if let q = m["projects"] as? [String: Any], let id = q["id"] as? String {
            findProjects(id, q["names"] as? [String] ?? [])
        } else if m["front"] != nil {
            askForAttention()
        } else if let t = m["notify"] as? String {
            // kijk je naar Free Space, dan zie je het daar al
            if !NSApp.isActive || window?.window?.isVisible != true { Jobs.shared.notifyPublic("Free Space", t) }
        }
    }

    /// Welke projecten met zo'n naam staan er op een schijf die nu aan deze Mac hangt? Uit de catalogus, en nagekeken op de schijf.
    private func findProjects(_ id: String, _ names: [String]) {
        let base = window?.activeURL
        DispatchQueue.global(qos: .userInitiated).async {
            let key = { (s: String) in s.precomposedStringWithCanonicalMapping.lowercased() }
            let want = Set(names.map(key))
            var out: [[String: Any]] = []
            if let b = base, let all = try? API.get(b, "api/project_places", timeout: 3)["list"] as? [[String: Any]] {
                for p in all {
                    guard let n = p["name"] as? String, want.contains(key(n)), let path = p["path"] as? String, let disk = p["disk"] as? String,
                          let root = Offload.mount(disk), let full = Self.inside(root, path) else { continue }
                    out.append(["name": n, "path": full, "disk": disk])
                }
            }
            DispatchQueue.main.async { if self.process != nil { self.tell(["cmd": "projects", "id": id, "places": out]) } }
        }
    }

    // MARK: melding bij een verzoek

    /// Kijk je naar Free Space, dan staat de vraag daar al. Anders een melding, en het venster blijft waar het is.
    private func askForAttention() {
        guard let a = ask, let id = a["id"] as? String else { return }
        if NSApp.isActive, let w = window?.window, w.isVisible, !w.isMiniaturized { return }
        let n = a["count"] as? Int ?? 0, names = a["names"] as? [String] ?? []
        let fits = (a["project"] as? [String: Any])?["name"] as? String
        shownAsk = id
        Notice.shared.ask("\(a["who"] as? String ?? "Een toestel") wil je \(n == 1 ? "een bestand" : "\(Jobs.num(n)) bestanden") sturen",
                          names.prefix(2).joined(separator: ", ") + (n > 2 ? "…" : "") + " (\(Jobs.bytes((a["total"] as? NSNumber)?.int64Value ?? 0))). " + (fits == nil ? "Komt in Downloads." : "Hoort bij \(fits!): klik hier om de map te kiezen, of neem aan in Downloads.")) { yes in
            self.shownAsk = nil
            guard let yes = yes else { (NSApp.delegate as? AppDelegate)?.showWindow(); return }     // op de melding zelf geklikt
            guard self.process != nil else { return }
            self.answered = yes ? id : nil
            self.tell(["cmd": "recvAnswer", "id": id, "yes": yes])
        }
    }

    private func askChanged(_ a: [String: Any]?) {
        ask = a
        if let id = shownAsk, a?["id"] as? String != id {                   // beantwoord of te laat: de melding weg
            shownAsk = nil
            Notice.shared.closeQuestion()
        }
        // aannemen ging niet (bv. te weinig plaats): dat staat in het venster, met de keuze voor een andere map
        if let a = a, answered == a["id"] as? String, let t = a["note"] as? String, !t.isEmpty {
            answered = nil
            (NSApp.delegate as? AppDelegate)?.showWindow()
        }
    }
    private var busy = false                    // er loopt iets: klaar telt als één keer gebruikt
    private var answered: String?               // aangenomen met de knop in de melding

    private func show(_ s: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: s), let js = String(data: d, encoding: .utf8) else { return }
        last = js
        window?.runJS("if(window.winSend) winSend(\(js));")
    }

    private func ended(_ p: Process) {
        guard p === process else { return }
        process = nil
        input = nil
        last = nil
        keepAwake(false)
        appLog("Sturen: onverwacht gestopt (code \(p.terminationStatus))")
        broken = true
        guard asked else { return }
        show(["open": false, "receive": Prefs.receive, "items": [], "peers": [], "result": ["error": "Het sturen is onverwacht gestopt. Probeer het opnieuw."]])
    }

    private func keepAwake(_ on: Bool) {
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Bestanden sturen of ontvangen")
        } else if !on, let a = awake {
            ProcessInfo.processInfo.endActivity(a)
            awake = nil
        }
    }

    /// De app stopt: het proces ruimt halve bestanden op en stopt dan zelf.
    func stop() {
        guard let p = process, p.isRunning else { return }
        process = nil
        try? input?.close()
        let until = Date().addingTimeInterval(6)
        while p.isRunning, Date() < until { usleep(50_000) }
        if p.isRunning { p.terminate() }
    }
}

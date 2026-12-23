// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

/// Wrangle (https://github.com/joennespreuwers/wrangle, van Joenne Spreuwers, MPL-2.0) als motor voor het kopiëren
/// van een hele kaart of map: leest de kaart één keer en schrijft naar alle bestemmingen tegelijk, `F_FULLFSYNC`,
/// hernoemen zonder overschrijven, teruglezen zonder cache, tweede lezing van de kaart, hervatten na een crash.
/// Free Space start het via de opdrachtregel (`wrangle offload --detach`, daarna `wrangle watch --raw`) en toont
/// de voortgang in het gewone kopieervenster. De controlegetallen (xxHash64) gaan naar de catalogus.
/// Losse bestanden, mappen en een submap per camera: zie Staging.swift (tijdelijke map, daarna hernoemen).
enum Wrangle {
    /// Het programma: meegeleverd in de app, anders een eigen installatie (`cargo install wrangle`).
    /// `wrangled` moet ernaast staan: wrangle start die zelf.
    static var tool: URL? {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let r = Bundle.main.resourceURL { dirs.append(r.appendingPathComponent("wrangle")) }
        let home = fm.homeDirectoryForCurrentUser
        dirs += [home.appendingPathComponent(".cargo/bin"), URL(fileURLWithPath: "/opt/homebrew/bin"), URL(fileURLWithPath: "/usr/local/bin")]
        for d in dirs {
            let w = d.appendingPathComponent("wrangle"), dd = d.appendingPathComponent("wrangled")
            if fm.isExecutableFile(atPath: w.path) && fm.isExecutableFile(atPath: dd.path) { return w }
        }
        return nil
    }

    /// Eigen gegevensmap en achtergronddienst, los van een Wrangle die je zelf in Terminal gebruikt (kan een andere versie zijn).
    private static let environment: [String: String] = {
        var e = ProcessInfo.processInfo.environment
        if e["WRANGLE_HOME"] == nil {
            let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Schijfcatalogus/wrangle", isDirectory: true)
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            e["WRANGLE_HOME"] = d.path
        }
        return e
    }()

    /// Start het hier echt? (bv. een Wrangle voor alleen Apple Silicon op een Intel-Mac: dan niet gebruiken)
    static var works: Bool { !version.isEmpty }
    static let version: String = {
        let (code, out) = call(["--version"])
        let v = String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if code == 0 { appLog("Wrangle gevonden: \(v) (\(tool?.path ?? ""))") }
        return code == 0 ? v.replacingOccurrences(of: "wrangle ", with: "") : ""
    }()

    /// Een selectie kopiëren kan vanaf Wrangle 0.4.0.
    static var canSelect: Bool {
        Prefs.useWrangle && tool != nil && works && version.compare("0.4.0", options: .numeric) != .orderedAscending
    }

    /// De hele kaart als kaartmap (met ascmhl)? Alleen als de kaart of schijf zelf gekozen is.
    static func wholeCard(_ urls: [URL]) -> Bool {
        guard Prefs.useWrangle, urls.count == 1, tool != nil, works, let root = Offload.volumeRoot(urls[0]) else { return false }
        return root.standardizedFileURL.path == urls[0].standardizedFileURL.path
    }

    struct FileResult { let path: String; let size: Int64; let hash: String?; let ok: [Bool] }
    struct Result {
        var outcome = ""                 // verified, partial, failed, refused, cancelled, ...
        var message = ""                 // waarom het niet lukte (voorafgaande controle, fout)
        var roots: [URL] = []            // de kaartmap op elke bestemming
        var files: [FileResult] = []
        var safe = false
        var safeReasons: [String] = []
        var failedNames: [String] = []
        var source: String? = nil        // waar de kaart hing
    }

    /// Een opdracht uitvoeren en de uitvoer teruggeven.
    @discardableResult
    static func call(_ args: [String]) -> (Int32, Data) {
        guard let t = tool else { return (-1, Data()) }
        let p = Process()
        p.executableURL = t
        p.arguments = args
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        // naar een bestand, geen pipe: de achtergronddienst kan die openhouden en dan wacht het lezen eeuwig
        let errFile = FileManager.default.temporaryDirectory.appendingPathComponent("wrangle-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: errFile.path, contents: nil)
        let errOut = try? FileHandle(forWritingTo: errFile)
        defer { try? errOut?.close(); try? FileManager.default.removeItem(at: errFile) }
        p.standardError = errOut ?? FileHandle.nullDevice
        do { try p.run() } catch { return (-1, Data()) }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0, let e = try? String(contentsOf: errFile, encoding: .utf8), !e.isEmpty {
            appLog("Wrangle \(args.first ?? ""): \(e.prefix(400).trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return (p.terminationStatus, d)
    }

    /// Een kaart of map kopiëren naar `dests` (elk de map waarin de kaartmap komt), als `name`.
    /// `progress(fase, gedaan, totaal, snelheid, resterend)`; `stopped()` stopt de opdracht.
    /// `only`: alleen deze bestanden (pad vanaf `source`), leeg = alles. `onJob` krijgt het nummer zodra de opdracht loopt.
    static func offload(_ source: URL, to dests: [URL], name: String, only: [String] = [], onJob: (String) -> Void = { _ in },
                        scanned: @escaping (Int, Int64) -> Void,
                        progress: @escaping (String, Int64, Int64, Double, Double?) -> Void,
                        stopped: @escaping () -> Bool) -> Result {
        var r = Result()
        var args = ["offload", source.path]
        for d in dests { args += ["--dest", d.path] }
        args += only.map { "--only=" + $0 }
        // een andere kaart met dezelfde naam (twee keer EOS_DIGITAL): ernaast als EOS_DIGITAL_2, nooit door elkaar
        args += ["--name", name, "--existing", "suffix", "--hash", "xxh64", "--report", "none", "--detach", "--json"]
        let (code, data) = call(args)
        let start = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard let job = start["job_id"] as? String, code == 0 || start["outcome"] as? String == "started" else {
            r.outcome = start["outcome"] as? String ?? "error"
            r.message = start["error"] as? String ?? (code == -1 ? "Wrangle kon niet starten." : "Wrangle stopte met code \(code).")
            return r
        }
        onJob(job)
        appLog("Wrangle: opdracht \(job) gestart (\(source.path) naar \(dests.map { $0.path }.joined(separator: ", ")))")

        // volgen: elke regel is een gebeurtenis, de laatste de hele opdracht met het verslag
        let p = Process()
        p.executableURL = tool
        p.arguments = ["watch", job, "--raw"]
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            r.outcome = "error"; r.message = "Wrangle kon niet gevolgd worden: \(error.localizedDescription)"
            return r
        }
        var cancelSent = false
        let stopTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        stopTimer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        stopTimer.setEventHandler {
            if !cancelSent && stopped() {
                cancelSent = true
                appLog("Wrangle: opdracht \(job) gestopt")
                call(["cancel", job])
            }
        }
        stopTimer.resume()
        defer { stopTimer.cancel() }

        var buf = Data()
        var detail: [String: Any]? = nil
        let h = out.fileHandleForReading
        func handle(_ line: Data) {
            guard !line.isEmpty, let o = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { return }
            if let d = o["job_detail"] as? [String: Any] { detail = d; return }
            guard let ev = o["event"] as? [String: Any], let type = ev["type"] as? String else { return }
            switch type {
            case "job.scanned":
                scanned((ev["files"] as? NSNumber)?.intValue ?? 0, (ev["bytes"] as? NSNumber)?.int64Value ?? 0)
            case "job.progress":
                guard let pr = ev["progress"] as? [String: Any] else { break }
                progress(pr["stage"] as? String ?? "copy", (pr["done_bytes"] as? NSNumber)?.int64Value ?? 0,
                         (pr["total_bytes"] as? NSNumber)?.int64Value ?? 0, (pr["bytes_per_sec"] as? NSNumber)?.doubleValue ?? 0,
                         (pr["eta_secs"] as? NSNumber)?.doubleValue)
            case "file.failed":
                if let f = (ev["path"] ?? (ev["file"] as? [String: Any])?["path"]) as? String { r.failedNames.append((f as NSString).lastPathComponent) }
                appLog("Wrangle: bestand mislukt: \(String(describing: ev))")
            case "destination.unavailable":
                appLog("Wrangle: bestemming weggevallen: \(String(describing: ev))")
            case "preflight.warning":
                let w = ev["warning"].flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]) }
                appLog("Wrangle: waarschuwing: \(w.flatMap { String(data: $0, encoding: .utf8) } ?? "")")
            case "job.state":
                if let rf = ev["refusal"] as? [String: Any] {
                    r.outcome = "refused"
                    r.message = rf["message"] as? String ?? (rf["kind"] as? String ?? "")
                }
            default: break
            }
        }
        while true {
            let chunk = h.availableData
            if chunk.isEmpty { break }
            buf.append(chunk)
            while let nl = buf.firstIndex(of: 0x0A) {
                handle(buf.subdata(in: buf.startIndex..<nl))
                buf.removeSubrange(buf.startIndex...nl)
            }
        }
        handle(buf)
        p.waitUntilExit()

        if let d = detail {
            let refused = r
            r = parse(d)
            r.failedNames = refused.failedNames
            if r.files.isEmpty && !refused.message.isEmpty { r.outcome = refused.outcome; r.message = refused.message }
        } else if r.outcome.isEmpty { r.outcome = "error" }
        if r.files.isEmpty && r.message.isEmpty { r.message = "Wrangle gaf geen verslag terug (opdracht \(job))." }
        appLog("Wrangle: opdracht \(job) klaar: \(r.outcome), \(r.files.count) bestanden, veilig om te formatteren: \(r.safe ? "ja" : "nee")")
        return r
    }

    /// De stand van een opdracht. Loopt ze nog, dan wacht dit tot ze klaar is. nil = onbekend op deze Mac.
    static func report(_ job: String) -> Result? {
        let (_, data) = call(["watch", job, "--raw"])
        guard let last = data.split(separator: 0x0A).last,
              let o = (try? JSONSerialization.jsonObject(with: Data(last))) as? [String: Any], let d = o["job_detail"] as? [String: Any] else { return nil }
        return parse(d)
    }

    /// De achtergronddienst stoppen bij het afsluiten (na een update moet de nieuwe versie starten). Alleen als ze draait.
    static func stopDaemon() {
        guard let h = environment["WRANGLE_HOME"], FileManager.default.fileExists(atPath: h + "/run/wrangled.sock") else { return }
        call(["daemon", "stop"])
    }

    /// De laatste opdrachten, de nieuwste eerst.
    static func jobs() -> [(id: String, source: String, created: Double)]? {
        let (code, data) = call(["status", "--json", "--limit", "200"])
        guard code == 0, let a = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return a.compactMap { o in
            guard let id = o["job_id"] as? String, let s = o["source"] as? String else { return nil }
            return (id, s, (o["created_unix"] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    /// Een onderbroken opdracht laten verdergaan en wachten tot ze klaar is. nil = het lukt (nog) niet.
    static func resume(_ job: String) -> Result? {
        guard call(["resume", job, "--detach", "--json"]).0 == 0 else { return nil }
        appLog("Wrangle: opdracht \(job) gaat verder")
        // net na het hervatten kan de stand nog even "onderbroken" zijn
        for _ in 0..<20 {
            guard let r = report(job) else { return nil }
            if r.outcome != "paused" { return r }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return nil
    }

    private static func parse(_ d: [String: Any]) -> Result {
        var r = Result()
        r.source = d["source"] as? String
        let state = d["state"] as? String ?? ""
        r.message = d["reason"] as? String ?? ""
        r.outcome = state
        guard let rep = d["report"] as? [String: Any] else { return r }
        // onderbroken blijft onderbroken, ook als er al een tussenverslag is
        if state != "paused" { r.outcome = rep["outcome"] as? String ?? state }
        if let rs = rep["reason"] as? String, !rs.isEmpty { r.message = rs }
        r.roots = ((rep["destinations"] as? [[String: Any]]) ?? []).compactMap { ($0["root"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) } }
        if let s = rep["safe_to_format"] as? [String: Any] {
            r.safe = s["safe"] as? Bool == true
            r.safeReasons = s["reasons"] as? [String] ?? []
        }
        for f in (rep["files"] as? [[String: Any]]) ?? [] {
            guard let path = f["path"] as? String else { continue }
            let ds = (f["destinations"] as? [[String: Any]]) ?? []
            let ok = ds.map { (($0["status"] as? [String: Any])?["status"] as? String) == "verified" }
            let hash = ((f["source_hash"] as? [String: Any])?["bytes"] as? String)
            r.files.append(FileResult(path: path, size: (f["size"] as? NSNumber)?.int64Value ?? 0, hash: hash, ok: ok))
        }
        return r
    }
}

// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit

/// Nieuwe versies van Free Space ophalen van GitHub en de app zelf vervangen.
final class Updater {
    static let shared = Updater()
    static let repo = "fred-raket/free-space"
    private var busy = false
    private var timer: Timer?
    /// Nieuwere versie die gevonden is (ook als de melding nu niet getoond wordt): het menu toont ze.
    private(set) var available: Release?

    struct Release { let version: String; let notes: String; let dmg: URL; let page: URL? }

    /// De releasetekst van GitHub (Markdown) als gewone tekst voor het venster:
    /// alleen de hoofdpunten (bij een vetgedrukte kop alleen die kop), zonder sterretjes, kopjes, links of de regel over downloads.
    static func plain(_ md: String) -> String {
        var out: [String] = []
        for raw in md.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            if raw.hasPrefix(" ") || raw.hasPrefix("\t") { continue }          // uitleg onder een punt: overslaan
            var t = raw.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") || t.lowercased().hasPrefix("**downloads") { continue }
            // punt met een vetgedrukte kop: alleen die kop (de uitleg erachter staat op GitHub)
            if t.hasPrefix("- **"), let end = t.range(of: "**", range: t.index(t.startIndex, offsetBy: 4)..<t.endIndex) {
                t = "- " + t[t.index(t.startIndex, offsetBy: 4)..<end.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: ":. "))
            }
            t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
            t = t.replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
            if t.hasPrefix("- ") || t.hasPrefix("* ") { t = "• " + t.dropFirst(2) }
            out.append(t)
        }
        var text = ""
        for l in out {
            if text.count + l.count > 600 { text += "\n…"; break }
            text += (text.isEmpty ? "" : "\n") + l
        }
        return text
    }

    /// Bij het opstarten en daarna elke dag stil kijken.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.check(manual: false) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in self?.check(manual: false) }
    }

    /// "1.2.10" > "1.2.9"
    static func newer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private func latest() throws -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(Updater.repo)/releases/latest") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("FreeSpace/\(appVersion)", forHTTPHeaderField: "User-Agent")
        var result: [String: Any]? = nil
        var failure: Error? = nil
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            defer { sem.signal() }
            if let err = err { failure = err; return }
            if (resp as? HTTPURLResponse)?.statusCode != 200 { failure = APIError(message: "GitHub antwoordde niet"); return }
            result = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }.resume()
        sem.wait()
        if let f = failure { throw f }
        guard let r = result, let tag = r["tag_name"] as? String else { return nil }
        let assets = (r["assets"] as? [[String: Any]]) ?? []
        guard let a = assets.first(where: { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }),
              let s = a["browser_download_url"] as? String, let dmg = URL(string: s) else { return nil }
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: v, notes: (r["body"] as? String) ?? "", dmg: dmg,
                       page: (r["html_url"] as? String).flatMap { URL(string: $0) })
    }

    /// Kijken of er een nieuwe versie is. Stil (bij opstarten) of met antwoord (menu).
    func check(manual: Bool) {
        guard !busy else { return }
        DispatchQueue.global().async {
            let rel: Release?
            do { rel = try self.latest() } catch {
                if manual { DispatchQueue.main.async { self.alert("Kon niet kijken", "GitHub is nu niet bereikbaar. Probeer later opnieuw.") } }
                return
            }
            DispatchQueue.main.async {
                guard let r = rel, Updater.newer(r.version, than: appVersion) else {
                    if manual { self.alert("Je bent bij", "Je hebt de nieuwste versie van Free Space (\(appVersion)).") }
                    return
                }
                self.available = r
                if manual { return self.offer(r) }
                if UserDefaults.standard.string(forKey: "skipVersion") == r.version { return }
                // niet tussen het werk door: niet tijdens een kopie of indexering, en alleen met het venster open
                self.remindIfDue()
            }
        }
    }

    /// Niet opdringerig: de eerste keer meteen, na "Later" nog eens na 3 dagen, daarna om de 7 dagen.
    static func remindNow(_ version: String) -> Bool {
        let d = UserDefaults.standard
        let count = d.integer(forKey: "updShown." + version)
        guard count > 0 else { return true }
        let last = d.double(forKey: "updLast." + version)
        let wait: Double = (count == 1 ? 3 : 7) * 24 * 3600
        return Date().timeIntervalSince1970 - last >= wait
    }

    private static func shown(_ version: String) {
        let d = UserDefaults.standard
        d.set(d.integer(forKey: "updShown." + version) + 1, forKey: "updShown." + version)
        d.set(Date().timeIntervalSince1970, forKey: "updLast." + version)
    }

    /// Venster geopend: de al gevonden update tonen als het weer tijd is (zonder opnieuw naar GitHub te gaan).
    func remindIfDue() {
        guard let r = available, Updater.newer(r.version, than: appVersion),
              UserDefaults.standard.string(forKey: "skipVersion") != r.version, Updater.remindNow(r.version),
              !CopyProgressWindow.busy, !Jobs.shared.running,
              let w = (NSApp.delegate as? AppDelegate)?.main.window, w.isVisible, w.attachedSheet == nil else { return }
        offer(r, sheetOn: w)
    }

    /// Vanuit het menu: meteen bijwerken als we de versie al kennen, anders eerst kijken.
    func menuAction() {
        if let r = available, Updater.newer(r.version, than: appVersion) { offer(r) } else { check(manual: true) }
    }

    private func offer(_ r: Release, sheetOn w: NSWindow? = nil) {
        let a = NSAlert()
        a.messageText = "Free Space \(r.version) is er"
        let notes = Self.plain(r.notes)
        a.informativeText = "Je gebruikt versie \(appVersion).\(notes.isEmpty ? "" : "\n\n" + notes)\n\nBijwerken duurt een halve minuut. Free Space start daarna vanzelf opnieuw. Je catalogi en instellingen blijven gewoon staan."
        a.addButton(withTitle: "Nu bijwerken")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "Deze versie overslaan")
        let handle: (NSApplication.ModalResponse) -> Void = { resp in
            switch resp {
            case .alertFirstButtonReturn: self.install(r)
            case .alertThirdButtonReturn: UserDefaults.standard.set(r.version, forKey: "skipVersion")
            default: break
            }
        }
        if let w = w {
            // als blad aan het venster, zonder de app naar voren te halen
            a.informativeText += "\n\nLater kan je altijd bijwerken via het menu Free Space."
            Updater.shown(r.version)
            appLog("Update \(r.version) gemeld (keer \(UserDefaults.standard.integer(forKey: "updShown." + r.version)))")
            a.beginSheetModal(for: w, completionHandler: handle)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            handle(a.runModal())
        }
    }

    // MARK: bijwerken

    private func install(_ r: Release) {
        let target = Bundle.main.bundleURL
        let parent = target.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            alert("Bijwerken lukt niet", "Free Space mag de app in \(parent.path) niet vervangen. Download de nieuwe versie zelf via GitHub.")
            if let p = r.page { NSWorkspace.shared.open(p) }
            return
        }
        busy = true
        appLog("Bijwerken naar \(r.version): downloaden")
        URLSession.shared.downloadTask(with: r.dmg) { tmp, resp, err in
            guard let tmp = tmp, err == nil, (resp as? HTTPURLResponse)?.statusCode == 200 else {
                DispatchQueue.main.async {
                    self.busy = false
                    self.alert("Downloaden mislukt", err?.localizedDescription ?? "Probeer later opnieuw.")
                }
                return
            }
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("FreeSpaceUpdate-\(r.version)")
            try? FileManager.default.removeItem(at: work)
            try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let dmg = work.appendingPathComponent("FreeSpace.dmg")
            do { try FileManager.default.moveItem(at: tmp, to: dmg) } catch {
                DispatchQueue.main.async { self.busy = false; self.alert("Bijwerken mislukt", error.localizedDescription) }
                return
            }
            self.replace(with: dmg, work: work, target: target, version: r.version)
        }.resume()
    }

    /// De dmg openen, de app eruit kopiëren en na het afsluiten de oude vervangen.
    private func replace(with dmg: URL, work: URL, target: URL, version: String) {
        let mount = work.appendingPathComponent("mnt")
        try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let ok = Updater.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        let items = (try? FileManager.default.contentsOfDirectory(atPath: mount.path)) ?? []
        guard ok, let appName = items.first(where: { $0.hasSuffix(".app") }) else {
            _ = Updater.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
            DispatchQueue.main.async { self.busy = false; self.alert("Bijwerken mislukt", "De download kon niet geopend worden.") }
            return
        }
        // eerst naast de oude app klaarzetten, zodat er niets halfs blijft staan
        let staged = work.appendingPathComponent("new.app")
        let copied = Updater.run("/usr/bin/ditto", [mount.appendingPathComponent(appName).path, staged.path])
        _ = Updater.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        guard copied else {
            DispatchQueue.main.async { self.busy = false; self.alert("Bijwerken mislukt", "De nieuwe versie kon niet gekopieerd worden.") }
            return
        }
        _ = Updater.run("/usr/bin/xattr", ["-cr", staged.path])
        appLog("Bijwerken naar \(version): klaar, opnieuw starten")
        // na het afsluiten: oude app weg, nieuwe op dezelfde plaats, opnieuw openen
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.3; done
        rm -rf \(q(target.path)).oud
        mv \(q(target.path)) \(q(target.path)).oud && mv \(q(staged.path)) \(q(target.path)) && rm -rf \(q(target.path)).oud || mv \(q(target.path)).oud \(q(target.path))
        open \(q(target.path))
        rm -rf \(q(work.path))
        """
        let sh = work.appendingPathComponent("update.sh")
        try? script.write(to: sh, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [sh.path]
        do { try p.run() } catch {
            DispatchQueue.main.async { self.busy = false; self.alert("Bijwerken mislukt", error.localizedDescription) }
            return
        }
        DispatchQueue.main.async {
            (NSApp.delegate as? AppDelegate)?.reallyQuit = true
            NSApp.terminate(nil)
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}

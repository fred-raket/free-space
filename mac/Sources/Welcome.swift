// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit

/// Het welkomstscherm staat in de pagina. Wat de pagina zelf niet kan, doet de app:
/// een ander adres testen, het netwerk afzoeken, mappen uit een project lezen, een catalogus aanmaken en instellingen bewaren.
enum Welcome {
    static func handle(_ cmd: String, _ msg: [String: Any], window w: MainWindowController) {
        switch cmd {
        case "obProbe":
            let input = (msg["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.global().async {
                var r = probe(input)
                r["input"] = input
                DispatchQueue.main.async { w.runJS("if(window.obProbeResult) obProbeResult(\(json(r)));") }
            }
        case "obFind":
            DispatchQueue.global().async {
                let found = find()
                DispatchQueue.main.async { w.runJS("if(window.obFindResult) obFindResult(\(json(found)));") }
            }
        case "obNet":            // macOS toont nu zijn vraag; het antwoord komt vanzelf in de pagina
            NetAccess.shared.check()
        case "obNetSeen":
            Prefs.netWarned = Date().timeIntervalSince1970
        case "obNetSettings":
            NetAccess.shared.openSettings()
        case "obPick":
            pick(kind: msg["kind"] as? String ?? "video", w)
        case "obDone":
            done(msg, w)
        case "obJoinSeen":
            w.pendingJoin = nil
        case "obTeamSaved":
            Prefs.pendingTeam = nil
            appLog("Teaminstellingen bewaard in de catalogus")
        case "team":
            if let t = msg["team"] as? [String: Any] { Prefs.applyTeam(t) }
        default:
            break
        }
    }

    static func json(_ o: Any) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return "null" }
        return s
    }

    // MARK: verbinden

    /// Adressen om te proberen voor wat iemand intypte: "homeassistant.local" wordt http://homeassistant.local:8099.
    static func candidates(_ input: String) -> [URL] {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return [] }
        // een geplakte uitnodigingslink
        if s.lowercased().hasPrefix("freespace:"), let c = URLComponents(string: s),
           let u = c.queryItems?.first(where: { $0.name == "url" })?.value { s = u }
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        guard var c = URLComponents(string: s), let host = c.host, !host.isEmpty else { return [] }
        c.query = nil
        c.fragment = nil
        while c.path.hasSuffix("/") { c.path.removeLast() }
        var out: [URL] = []
        if c.port == nil {
            var x = c; x.port = 8099
            if let u = x.url { out.append(u) }
            if let u = c.url { out.append(u) }
        } else if c.port == 8123 {
            // het adres van Home Assistant zelf: Free Space draait op poort 8099
            var x = c; x.port = 8099
            if let u = x.url { out.append(u) }
        } else if let u = c.url {
            out.append(u)
        }
        return out
    }

    static func probe(_ input: String) -> [String: Any] {
        let list = candidates(input)
        if list.isEmpty { return ["ok": false, "error": "Dat is geen geldig adres."] }
        for base in list {
            if var r = NetFinder.check(base, timeout: 4) {
                r["name"] = displayName(r, CatalogStore.shared.catalogs.filter { !$0.isLocalOnly })
                return r
            }
        }
        return ["ok": false, "error": "Geen Free Space gevonden op \(input). Kijk het adres na, en of Home Assistant of de server aan staat."]
    }

    /// Op het netwerk zoeken: catalogi die deze Mac al kent, Home Assistant op zijn gewone naam, en het eigen netwerk.
    static func find() -> [[String: Any]] {
        let cats = CatalogStore.shared.catalogs.filter { !$0.isLocalOnly }
        let known = cats.compactMap { $0.baseURL?.absoluteString }
        return NetFinder.search(extra: known).map { r in
            var r = r
            r["name"] = displayName(r, cats)
            return r
        }
    }

    /// Naam om te tonen: de naam van het team, anders de naam die deze Mac eraan gaf, anders waar het draait.
    static func displayName(_ r: [String: Any], _ cats: [Catalog]) -> String {
        if let t = (r["team"] as? [String: Any])?["team_name"] as? String, !t.isEmpty { return t }
        let url = r["url"] as? String ?? ""
        if let c = cats.first(where: { $0.baseURL?.absoluteString == url }) { return c.name }
        let host = URL(string: url)?.host ?? url
        return host.lowercased().contains("homeassistant") ? "Home Assistant (\(host))" : "Free Space op \(host)"
    }

    // MARK: mappen overnemen uit een bestaand project

    static func pick(kind: String, _ w: MainWindowController) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.message = kind == "_project"
            ? "Kies een bestaand project. Free Space neemt de naam en de mappen erin over, niet de bestanden."
            : "Kies een bestaand project. Free Space neemt de mappen erin over, niet de bestanden."
        p.prompt = "Overnemen"
        // als blad aan het venster: de app blijft reageren (runModal vanuit de pagina kan ze laten vastlopen)
        guard let win = w.window else { return }
        p.beginSheetModal(for: win) { r in
            guard r == .OK, let root = p.url else { return }
            DispatchQueue.global(qos: .userInitiated).async { readFolders(kind: kind, root: root, w) }
        }
    }

    private static func readFolders(kind: String, root: URL, _ w: MainWindowController) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        func subdirs(_ u: URL) -> [String] {
            let items = (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            return items.filter {
                let v = try? $0.resourceValues(forKeys: Set(keys))
                return v?.isDirectory == true && v?.isPackage != true
            }.map { $0.lastPathComponent }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        // mappen met een datum of een kaartnaam erin zijn van dit ene project: niet overnemen
        let specific = { (s: String) in s.range(of: "^[0-9]{6}|^(DCIM|PRIVATE|CLIP|M4ROOT|XDROOT)$", options: .regularExpression) != nil }
        var out: [String] = []
        for a in subdirs(root) where !specific(a) {
            out.append(a)
            let kids = subdirs(root.appendingPathComponent(a)).filter { !specific($0) }
            if kids.count <= 8 { out.append(contentsOf: kids.map { a + "/" + $0 }) }
        }
        let js = "if(window.obPickResult) obPickResult(\(json(["kind": kind, "name": root.lastPathComponent, "folders": out])));"
        DispatchQueue.main.async { w.runJS(js) }
    }

    // MARK: klaar

    static func done(_ m: [String: Any], _ w: MainWindowController) {
        let store = CatalogStore.shared
        let clean = { (k: String) in ((m[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        if !clean("user").isEmpty { Prefs.userName = clean("user") }
        if !clean("mac").isEmpty { Prefs.macName = clean("mac") }
        if let a = m["autoIndex"] as? Bool { Prefs.autoIndex = a }
        if let a = m["autoCard"] as? Bool { Prefs.autoCard = a }
        if let a = m["mhlAlways"] as? Bool { Prefs.mhlAlways = a }
        Prefs.welcomed = true
        defer { Share.shared.windowChanged(); NetAccess.shared.refresh() }
        appLog("Welkomstscherm: \(m["skipped"] as? Bool == true ? "overgeslagen" : (m["join"] as? Bool == true ? "aangesloten bij een team" : "ingesteld"))")
        if m["skipped"] as? Bool == true { w.pushMounted(); return }
        if let a = m["apply"] as? [String: Any] { Prefs.applyTeam(a) }
        if let t = m["team"] as? [String: Any] { Prefs.pendingTeam = t }

        let name = clean("catalogName").isEmpty ? "Mijn schijven" : clean("catalogName")
        var target: Catalog
        if (m["mode"] as? String) == "team", !clean("url").isEmpty {
            let url = clean("url")
            let offline = m["offline"] as? Bool ?? true
            let wanted = Catalog(id: "", name: "", url: url, keepLocal: false, localPort: 0).baseURL?.absoluteString
            if let ex = store.catalogs.first(where: { !$0.isLocalOnly && $0.baseURL?.absoluteString == wanted }) {
                target = ex          // deze Mac kent dit team al
            } else {
                target = Catalog(id: UUID().uuidString, name: name, url: url, keepLocal: offline, localPort: store.newPort())
                store.update(target)
                appLog("Catalogus \(name) toegevoegd: \(url)")
                if offline { SyncManager.shared.sync(target) }
            }
            if Prefs.macCatalogID == nil || Prefs.macCatalogID == "eigen" { Prefs.macCatalogID = target.id }
            removeEmptyDefault(except: target.id, w)
        } else {
            if let ex = store.catalogs.first(where: { $0.isLocalOnly }) {
                target = ex
            } else {
                target = Catalog(id: UUID().uuidString, name: name, url: "", keepLocal: false, localPort: store.newPort(), localOnly: true)
                store.update(target)
            }
            if Prefs.macCatalogID == nil { Prefs.macCatalogID = target.id }
        }
        // schijven die al aangesloten waren tijdens het welkomstscherm: nu inlezen
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { Jobs.shared.indexAlreadyMounted() }
        if target.id == store.selectedID {
            w.pushMounted()          // zelfde catalogus: de pagina bewaart de teaminstellingen meteen
        } else {
            w.select(target.id)      // de pagina laadt opnieuw en bewaart dan de teaminstellingen
        }
    }

    /// Een nieuwe installatie begint met de lege catalogus "Mijn schijven". Wie bij een team aansluit, heeft die niet nodig.
    private static func removeEmptyDefault(except id: String, _ w: MainWindowController) {
        guard let def = CatalogStore.shared.catalogs.first(where: { $0.id == "eigen" && $0.isLocalOnly }), def.id != id,
              let base = def.baseURL else { return }
        DispatchQueue.global().async {
            guard let r = try? API.get(base, "api/disks", timeout: 5), let l = r["list"] as? [Any], l.isEmpty else { return }
            DispatchQueue.main.async {
                CatalogStore.shared.remove(id: def.id)
                w.rebuildPopup()
                appLog("Lege catalogus Mijn schijven weggehaald")
            }
        }
    }
}

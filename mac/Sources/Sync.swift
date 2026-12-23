// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

extension Notification.Name {
    static let syncChanged = Notification.Name("SchijfcatalogusSyncChanged")
}

/// Haalt de catalogus van Home Assistant op naar deze Mac (alleen als er iets veranderd is).
final class SyncManager: NSObject {
    static let shared = SyncManager()
    private(set) var busy: Set<String> = []
    private(set) var lastError: [String: String] = [:]
    /// Net zelf wijzigingen doorgegeven: dan een verse kopie vragen (Home Assistant maakt er anders max. één per half uur).
    private var fresh: Set<String> = []

    func wantFresh(_ id: String) {
        DispatchQueue.main.async { self.fresh.insert(id) }
    }
    private var timer: Timer?
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120          // de Pi moet de kopie eerst maken
        cfg.timeoutIntervalForResource = 3600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    /// Om de 10 minuten alle catalogi met "kopie op deze Mac" bijwerken.
    func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in self?.syncAll() }
        syncAll()
    }

    func syncAll() {
        for c in CatalogStore.shared.catalogs where c.keepLocal { sync(c) }
    }

    func status(_ c: Catalog) -> String {
        if busy.contains(c.id) { return "Kopie bijwerken…" }
        if let e = lastError[c.id] { return e }
        if let d = CatalogStore.shared.lastSync(c.id) { return "Kopie van \(shortDate(d))" }
        return c.keepLocal ? "Nog geen kopie" : ""
    }

    func sync(_ c: Catalog, force: Bool = false) {
        guard c.keepLocal, !busy.contains(c.id), let base = c.baseURL else { return }
        if LocalServer.shared.pinned && LocalServer.shared.runningID == c.id { return }   // er zit een kaart in
        if Jobs.shared.pendingCount(c) > 0 { return }      // eerst de eigen wijzigingen doorgeven, anders gaan ze verloren
        let wantNew = fresh.contains(c.id)
        var comp = URLComponents(url: base.appendingPathComponent("api/export"), resolvingAgainstBaseURL: false)
        if wantNew { comp?.queryItems = [URLQueryItem(name: "fresh", value: "1")] }
        guard let exportURL = comp?.url else { return }
        busy.insert(c.id)
        notify()
        var req = URLRequest(url: exportURL)
        let store = CatalogStore.shared
        if !force, store.hasLocalCopy(c.id), let tag = store.etag(c.id) {
            req.setValue(tag, forHTTPHeaderField: "If-None-Match")
        }
        let task = session.downloadTask(with: req) { [weak self] tmp, resp, err in
            guard let self = self else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            var error: String? = nil
            if let err = err {
                // niet bereikbaar is geen fout: dan zijn we gewoon niet op dat netwerk
                let offline: Set<Int> = [NSURLErrorTimedOut, NSURLErrorCannotConnectToHost,
                                         NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost]
                let code: Int = (err as NSError).code
                if !offline.contains(code) { error = "Kopie bijwerken mislukt" }
            } else if code == 304 {
                store.setLastSync(c.id, Date())
            } else if code == 503 {
                // Home Assistant is nog aan het rekenen: zo meteen opnieuw
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.sync(c) }
            } else if code == 200, let tmp = tmp {
                if Jobs.shared.pendingCount(c) > 0 {
                    // tijdens het ophalen is er op deze Mac iets gewijzigd: deze kopie niet gebruiken
                    DispatchQueue.main.async { Jobs.shared.sendPending() }
                } else if DispatchQueue.main.sync(execute: { LocalServer.shared.pinned && LocalServer.shared.runningID == c.id }) {
                    // tijdens het ophalen is er een kaart ingelezen: die staat alleen in de huidige kopie, dus die blijft staan
                    appLog("\(c.name): nieuwe kopie niet gebruikt, er zit een kaart in")
                } else if self.install(tmp, for: c) {
                    if wantNew { DispatchQueue.main.async { self.fresh.remove(c.id) } }
                    store.setEtag(c.id, (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag"))
                    store.setLastSync(c.id, Date())
                } else {
                    error = "Kopie was beschadigd"
                }
            } else {
                error = "Kopie bijwerken mislukt (\(code))"
            }
            DispatchQueue.main.async {
                self.busy.remove(c.id)
                if let e = error { self.lastError[c.id] = e } else { self.lastError.removeValue(forKey: c.id) }
                self.notify()
            }
        }
        task.resume()
    }

    /// Nieuwe kopie op haar plaats zetten. Draait de kopie net, dan wordt ze herstart.
    private func install(_ tmp: URL, for c: Catalog) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: tmp) else { return false }
        let head = h.readData(ofLength: 16)
        try? h.close()
        guard String(data: head.prefix(15), encoding: .ascii) == "SQLite format 3" else { return false }
        let store = CatalogStore.shared
        let dest = store.localDB(for: c.id)
        let fm = FileManager.default
        var restart = false
        DispatchQueue.main.sync {
            if LocalServer.shared.runningID == c.id {
                LocalServer.shared.stop()
                restart = true
            }
        }
        for suffix in ["-wal", "-shm"] { try? fm.removeItem(atPath: dest.path + suffix) }
        do {
            if fm.fileExists(atPath: dest.path) {
                _ = try fm.replaceItemAt(dest, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: dest)
            }
        } catch {
            return false
        }
        if restart {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .syncChanged, object: "restart:\(c.id)") }
        }
        return true
    }

    private func notify() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .syncChanged, object: nil) }
    }
}

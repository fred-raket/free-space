// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit
import WebKit
import QuickLookThumbnailing

/// Beeldjes live van het bestand zelf, voor schijven die aan deze Mac hangen (en de Mac zelf).
/// De pagina vraagt ze op als fsthumb://t/?disk=...&path=...&s=96; er wordt niets bewaard in de catalogus.
final class LiveThumbHandler: NSObject, WKURLSchemeHandler {
    private let cache = NSCache<NSString, NSData>()
    private var active = Set<ObjectIdentifier>()
    private let lock = NSLock()
    /// Niet te veel tegelijk (bv. een lange map met foto's). Een OperationQueue laat de rest wachten zonder een thread
    /// bezet te houden. Met een semafoor in een gewone queue hield elk wachtend beeldje een thread vast: vanaf 64 was er
    /// geen enkele meer over, ook niet voor het antwoord van Quick Look of het venster "kies een map", en liep de app vast.
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "live-thumbs"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()

    override init() {
        super.init()
        cache.countLimit = 2000
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        lock.lock(); active.insert(id); lock.unlock()
        guard let url = task.request.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return fail(task, id)
        }
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        guard let disk = q["disk"], let path = q["path"], !path.contains("/../") else { return fail(task, id) }
        let size = CGFloat(min(max(Int(q["s"] ?? "") ?? 96, 32), 1024))
        queue.addOperation {
            guard self.isActive(id) else { return }
            guard let root = Offload.mount(disk) else { return self.fail(task, id) }
            let file = root.appendingPathComponent(String(path.drop(while: { $0 == "/" })))
            let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            let key = "\(file.path)|\(mtime)|\(Int(size))" as NSString
            var data = self.cache.object(forKey: key) as Data?
            if data == nil {
                data = LiveThumbHandler.make(file, size: size)
                if let d = data { self.cache.setObject(d as NSData, forKey: key) }
            }
            guard let d = data else { return self.fail(task, id) }
            DispatchQueue.main.async {
                guard self.isActive(id) else { return }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "image/jpeg", "Content-Length": "\(d.count)", "Cache-Control": "max-age=300"])!
                task.didReceive(resp)
                task.didReceive(d)
                task.didFinish()
                self.done(id)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        done(ObjectIdentifier(task))
    }

    private func isActive(_ id: ObjectIdentifier) -> Bool { lock.lock(); defer { lock.unlock() }; return active.contains(id) }
    private func done(_ id: ObjectIdentifier) { lock.lock(); active.remove(id); lock.unlock() }

    private func fail(_ task: WKURLSchemeTask, _ id: ObjectIdentifier) {
        DispatchQueue.main.async {
            guard self.isActive(id) else { return }
            task.didFailWithError(NSError(domain: "LiveThumb", code: 404))
            self.done(id)
        }
    }

    /// Zoals Finder: Quick Look (foto's, RAW, video, PDF, ...), met een tijdslimiet.
    static func make(_ url: URL, size: CGFloat) -> Data? {
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: 2, representationTypes: .thumbnail)
        let sem = DispatchSemaphore(value: 0)
        var out: Data? = nil
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            if let cg = rep?.cgImage {
                let bm = NSBitmapImageRep(cgImage: cg)
                out = bm.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
            }
            sem.signal()
        }
        if sem.wait(timeout: .now() + 15) == .timedOut { return nil }
        return out
    }
}

// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation
import CoreServices

/// Volgt aangesloten schijven: kopieer je er iets op via de Finder (of verwijder of hernoem je iets),
/// dan wordt de schijf opnieuw ingelezen zodra het een tijdje stil is. Zo staat het meteen in de catalogus.
final class DiskWatcher {
    static let shared = DiskWatcher()
    /// Zo lang moet het stil zijn na de laatste wijziging (kopiëren kan lang duren).
    static let quiet: TimeInterval = 90

    private final class Watch {
        let name: String
        let url: URL
        var stream: FSEventStreamRef?
        var timer: Timer?
        var count = 0
        init(name: String, url: URL) { self.name = name; self.url = url }
    }
    private var watches: [String: Watch] = [:]

    /// Paden die niets met je eigen bestanden te maken hebben.
    private static let ignore = ["/.Spotlight-V100", "/.fseventsd", "/.Trashes", "/.TemporaryItems", "/.DocumentRevisions-V100",
                                 "/.DS_Store", "/._", "/.kopie", "/.freespace-kopie"]

    /// Opnieuw bepalen welke schijven gevolgd worden (bij start, insteken en uitwerpen). Hoofdthread.
    func refresh() {
        let wanted = Dictionary(Jobs.mountedDisks().compactMap { u -> (String, URL)? in
            let n = Jobs.volumeName(u)
            guard Prefs.autoIndex, let p = Prefs.disk(n), !p.catalogID.isEmpty, p.mode == "auto" else { return nil }
            return (n, u)
        }, uniquingKeysWith: { a, _ in a })
        for (n, w) in watches where wanted[n] == nil { stop(w); watches.removeValue(forKey: n) }
        for (n, u) in wanted where watches[n] == nil { start(name: n, url: u) }
    }

    private func start(name: String, url: URL) {
        let w = Watch(name: name, url: url)
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(w).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info = info else { return }
            let w = Unmanaged<Watch>.fromOpaque(info).takeUnretainedValue()
            let arr = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            let real = arr.filter { p in !DiskWatcher.ignore.contains(where: { p.contains($0) }) }
            if real.isEmpty { return }
            DiskWatcher.shared.changed(w, real.count)
        }
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, cb, &ctx, [url.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 5.0,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf)) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        w.stream = s
        watches[name] = w
        appLog("\(name): wijzigingen worden gevolgd")
    }

    private func stop(_ w: Watch) {
        w.timer?.invalidate()
        if let s = w.stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        w.stream = nil
    }

    private func changed(_ w: Watch, _ n: Int) {
        w.count += n
        w.timer?.invalidate()
        w.timer = Timer.scheduledTimer(withTimeInterval: DiskWatcher.quiet, repeats: false) { [weak self] _ in
            guard let self = self, self.watches[w.name] === w else { return }
            if !Offload.shared.status.isEmpty {           // de app kopieert zelf: daarna wordt al opnieuw ingelezen
                w.count = 0
                return
            }
            appLog("\(w.name): \(w.count) wijziging(en) in de Finder, opnieuw inlezen")
            w.count = 0
            Jobs.shared.volume(w.url, manual: false)
        }
    }
}

// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

/// Welke schijven hangen aan deze Mac? Uit de lijst die macOS zelf bijhoudt, zonder de schijven aan te raken.
/// Een netwerkmap waarvan de server niet antwoordt, houdt elke vraag vast (ook "bestaat deze map?"): op 29 december 2026 bleef
/// het venster daardoor 40 seconden wit. Daarom nooit mountedVolumeURLs of fileExists op een schijf die hier niet uit komt.
enum Volumes {
    private struct Mount { let path: String, local: Bool, hidden: Bool }

    private static func all() -> [Mount] {
        // MNT_NOWAIT: wat al gekend is, nooit wachten op een server
        let n = getfsstat(nil, 0, MNT_NOWAIT)
        guard n > 0 else { return [] }
        var list = Array(repeating: statfs(), count: Int(n) + 8)
        let got = getfsstat(&list, Int32(list.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return list.prefix(Int(max(0, got))).map { m in
            let path = withUnsafeBytes(of: m.f_mntonname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            return Mount(path: path, local: m.f_flags & UInt32(MNT_LOCAL) != 0, hidden: m.f_flags & UInt32(MNT_DONTBROWSE) != 0)
        }.filter { $0.path != "/" && !$0.path.hasPrefix("/System/") && !$0.path.hasPrefix("/dev") }
    }

    /// Schijven en kaarten die rechtstreeks aan deze Mac hangen, geen netwerkmappen.
    static func local(hidden: Bool = false) -> [URL] {
        all().filter { $0.local && (hidden || !$0.hidden) }.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    /// Netwerkmappen. Niets aan vragen zonder te willen wachten.
    static func network() -> [URL] {
        all().filter { !$0.local }.map { URL(fileURLWithPath: $0.path, isDirectory: true) }
    }

    /// Ligt dit pad op een netwerkmap?
    static func isNetwork(_ url: URL) -> Bool {
        all().contains { !$0.local && (url.path == $0.path || url.path.hasPrefix($0.path + "/")) }
    }
}

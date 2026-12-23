// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

/// Eén item zoals de catalogus het verwacht (zelfde velden als de webpagina stuurt).
struct Entry {
    var tmp: Int
    var parent: Int?
    var name: String
    var rel: String
    var isDir: Bool
    var size: Int64
    var mtime: Double
    var ext: String
    var children: Int

    /// tmp, parent, name, rel, is_dir, size, mtime, ext, children, duration, width, height, codec, fps
    var row: [Any] {
        [tmp, parent.map { $0 as Any } ?? NSNull(), name, rel, isDir ? 1 : 0, size, mtime, ext, children,
         NSNull(), NSNull(), NSNull(), NSNull(), NSNull()]
    }
}

struct CancelledError: Error {}

/// Leest een schijf of map in: naam, grootte en datum van elk bestand. Er wordt niets gekopieerd of gewijzigd.
enum Indexer {
    static let skip: Set<String> = [".Spotlight-V100", ".fseventsd", ".Trashes", ".DocumentRevisions-V100", ".TemporaryItems",
                                    "$RECYCLE.BIN", "System Volume Information", ".DS_Store", ".apdisk", ".VolumeIcon.icns", ".freespace-kopie"]

    /// Pakketten die macOS als één bestand toont (zelfde lijst als de webpagina en de catalogus).
    static let bundleExt: Set<String> = Set(("fcpbundle app photoslibrary imovielibrary lrlibrary lrdata bundle framework plugin pkg mpkg rtfd "
        + "pages numbers key xcodeproj xcworkspace tvlibrary musiclibrary aplibrary dvdmedia rdc band logicx "
        + "motn moef moti fcarch prproj-bundle photolibrary migratedphotolibrary sparsebundle kext qlgenerator "
        + "prefpane saver mdimporter").split(separator: " ").map(String.init))

    static func ext(_ name: String) -> String {
        guard let i = name.lastIndex(of: "."), i != name.startIndex else { return "" }
        return String(name[name.index(after: i)...]).lowercased()
    }

    static func isBundle(_ name: String) -> Bool { bundleExt.contains(ext(name)) }

    private static let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]

    /// progress(aantal bestanden, bytes, huidige map)
    /// Mappen op camerakaarten die we overslaan (systeemmappen van Canon).
    static let cardSkip: Set<String> = ["CANONMSC", "EOSMISC", "ML"]

    static func scan(_ root: URL, skipDirs: Set<String> = [], progress: (Int, Int64, String) -> Void, cancelled: () -> Bool) throws -> [Entry] {
        let fm = FileManager.default
        var entries = [Entry(tmp: 0, parent: nil, name: "", rel: "/", isDir: true, size: 0, mtime: 0, ext: "", children: 0)]
        entries.reserveCapacity(100_000)
        var stack: [(URL, Int)] = [(root, 0)]
        var files = 0
        var bytes: Int64 = 0
        var last = Date()
        while let (dir, did) = stack.popLast() {
            if cancelled() { throw CancelledError() }
            let rel = entries[did].rel
            let prefix = rel == "/" ? "" : rel
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: []) else { continue }
            for u in items {
                let name = u.lastPathComponent
                if skip.contains(name) || name.hasPrefix("._") { continue }
                if !skipDirs.isEmpty && skipDirs.contains(name.uppercased()) { continue }
                let v = try? u.resourceValues(forKeys: Set(keys))
                if v?.isSymbolicLink == true { continue }
                let isDir = v?.isDirectory ?? false
                let mtime = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
                let id = entries.count
                if isDir && isBundle(name) {
                    let s = bundleSize(u)
                    entries.append(Entry(tmp: id, parent: did, name: name, rel: prefix + "/" + name, isDir: false,
                                         size: s, mtime: mtime, ext: ext(name), children: 0))
                    entries[did].children += 1
                    files += 1
                    bytes += s
                } else if isDir {
                    entries.append(Entry(tmp: id, parent: did, name: name, rel: prefix + "/" + name, isDir: true,
                                         size: 0, mtime: 0, ext: "", children: 0))
                    entries[did].children += 1
                    stack.append((u, id))
                } else {
                    let s = Int64(v?.fileSize ?? 0)
                    entries.append(Entry(tmp: id, parent: did, name: name, rel: prefix + "/" + name, isDir: false,
                                         size: s, mtime: mtime, ext: name.contains(".") ? ext(name) : "", children: 0))
                    entries[did].children += 1
                    files += 1
                    bytes += s
                }
            }
            if Date().timeIntervalSince(last) > 0.25 {
                last = Date()
                progress(files, bytes, rel)
            }
        }
        progress(files, bytes, "")
        finishTree(&entries)
        return entries
    }

    /// Grootte van alles in een pakket samen.
    static func bundleSize(_ u: URL) -> Int64 {
        var total: Int64 = 0
        guard let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey], options: []) else { return 0 }
        for case let f as URL in en {
            if let s = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(s) }
        }
        return total
    }

    /// Mappen krijgen de som van hun inhoud en de datum van het nieuwste bestand.
    static func finishTree(_ e: inout [Entry]) {
        var i = e.count - 1
        while i > 0 {
            if let p = e[i].parent {
                e[p].size += e[i].size
                if e[i].mtime > e[p].mtime { e[p].mtime = e[i].mtime }
            }
            i -= 1
        }
        if e[0].mtime == 0 { e[0].mtime = Date().timeIntervalSince1970 }
    }

    /// Meerdere mappen (bv. Bureaublad en Documenten van de Mac) samen als één "schijf".
    static func merge(_ parts: [(String, [Entry])]) -> [Entry] {
        var all = [Entry(tmp: 0, parent: nil, name: "", rel: "/", isDir: true, size: 0, mtime: 0, ext: "", children: 0)]
        for (fname, part) in parts {
            let base = all.count
            for var n in part {
                if n.tmp == 0 {
                    n.parent = 0
                    n.name = fname
                    n.rel = "/" + fname
                    all[0].children += 1
                } else {
                    n.parent = base + (n.parent ?? 0)
                    n.rel = "/" + fname + n.rel
                }
                n.tmp = base + n.tmp
                all.append(n)
            }
        }
        for n in all where n.parent == 0 {
            all[0].size += n.size
            if n.mtime > all[0].mtime { all[0].mtime = n.mtime }
        }
        if all[0].mtime == 0 { all[0].mtime = Date().timeIntervalSince1970 }
        return all
    }
}

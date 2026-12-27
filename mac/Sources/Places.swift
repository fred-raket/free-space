// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation
import AVFoundation
import ImageIO

/// Waar een foto of video gemaakt is: GPS uit het bestand (of uit de .SRT naast een dronevideo), met de dichtstbijzijnde plaats
/// uit plaatsen.xz (GeoNames, CC BY 4.0). Alles gebeurt op de Mac, er gaat niets naar internet.
enum GPS {
    /// Plaats en toestel (zoals de camera het schrijft) van één bestand.
    static func read(_ url: URL, video: Bool) -> ((Double, Double)?, String?) {
        if video { return (of(srt(url) ?? movie(url)), CameraID.dji(url) ?? CameraID.of(url, isDir: false)?.model) }
        guard let p = CameraID.properties(url) else { return (nil, nil) }
        return (of(photo(p)), CameraID.photo(p)?.model)
    }

    private static func of(_ g: (Double, Double)?) -> (Double, Double)? {
        guard let (a, o) = g, abs(a) <= 90, abs(o) <= 180, abs(a) > 0.0001 || abs(o) > 0.0001 else { return nil }   // 0,0 = geen GPS
        return (a, o)
    }

    /// Een bestand dat alleen in de cloud staat (OneDrive, iCloud): niet openen, anders wordt het opgehaald.
    static func inCloud(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && st.st_flags & 0x40000000 != 0        // SF_DATALESS
    }

    private static func photo(_ p: [CFString: Any]) -> (Double, Double)? {
        guard let g = p[kCGImagePropertyGPSDictionary] as? [CFString: Any],
              let a = g[kCGImagePropertyGPSLatitude] as? Double, let o = g[kCGImagePropertyGPSLongitude] as? Double else { return nil }
        return ((g[kCGImagePropertyGPSLatitudeRef] as? String)?.uppercased() == "S" ? -abs(a) : a,
                (g[kCGImagePropertyGPSLongitudeRef] as? String)?.uppercased() == "W" ? -abs(o) : o)
    }

    /// DJI: "[latitude: 51.28] [longitude: 4.05]" (sommige toestellen schrijven "longtitude"), ouder "GPS(4.05,51.28,19)".
    private static func srt(_ url: URL) -> (Double, Double)? {
        let base = url.deletingPathExtension()
        for x in ["SRT", "srt"] {
            guard let h = try? FileHandle(forReadingFrom: base.appendingPathExtension(x)) else { continue }
            defer { try? h.close() }
            return srtText(String(decoding: h.readData(ofLength: 262_144), as: UTF8.self))
        }
        return nil
    }

    static func srtText(_ s: String) -> (Double, Double)? {
        for (rx, latFirst) in [("\\[latitude\\s*:\\s*(-?[0-9.]+)\\]\\s*\\[long?t?itude\\s*:\\s*(-?[0-9.]+)\\]", true),
                               ("GPS\\s*\\(\\s*(-?[0-9.]+)\\s*,\\s*(-?[0-9.]+)", false)] {
            guard let re = try? NSRegularExpression(pattern: rx, options: .caseInsensitive) else { continue }
            for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
                guard let r1 = Range(m.range(at: 1), in: s), let r2 = Range(m.range(at: 2), in: s),
                      let x = Double(s[r1]), let y = Double(s[r2]), abs(x) > 0.0001 || abs(y) > 0.0001 else { continue }
                return latFirst ? (x, y) : (y, x)       // de eerste beeldjes hebben soms nog geen GPS (0,0)
            }
        }
        return nil
    }

    /// QuickTime/MP4 (iPhone, sommige drones): "+51.2800+004.0528/".
    private static func movie(_ url: URL) -> (Double, Double)? {
        guard ["mp4", "mov"].contains(url.pathExtension.lowercased()) else { return nil }
        let asset = AVURLAsset(url: url)
        for f in asset.availableMetadataFormats {
            for i in asset.metadata(forFormat: f) {
                let k = (i.identifier?.rawValue ?? "").lowercased()
                guard i.commonKey == .commonKeyLocation || k.contains("iso6709") || k.hasSuffix("xyz"), let v = i.stringValue else { continue }
                if let r = iso(v) { return r }
            }
        }
        return nil
    }

    static func iso(_ v: String) -> (Double, Double)? {
        guard let re = try? NSRegularExpression(pattern: "^([+-][0-9]{1,2}(?:\\.[0-9]+)?)([+-][0-9]{1,3}(?:\\.[0-9]+)?)"),
              let m = re.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)),
              let r1 = Range(m.range(at: 1), in: v), let r2 = Range(m.range(at: 2), in: v),
              let a = Double(v[r1]), let o = Double(v[r2]) else { return nil }
        return (a, o)
    }
}

/// De plaatsenlijst. Wordt pas geladen bij het eerste bestand met GPS.
final class PlaceList {
    private var data = Data()
    private var munis: [Int: (String, String)] = [:]
    private var lat: [Float] = [], lon: [Float] = [], at: [Int32] = []
    private var cells: [Int32: [Int32]] = [:]

    private static func cell(_ a: Double, _ o: Double) -> Int32 { Int32(floor(a * 2)) * 1000 + Int32(floor(o * 2)) }

    init?(_ url: URL? = Bundle.main.url(forResource: "plaatsen", withExtension: "xz")) {
        guard let u = url, let packed = try? Data(contentsOf: u),
              let d = try? (packed as NSData).decompressed(using: .lzma) as Data else { return nil }
        data = d
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < p.count {
                var e = i
                while e < p.count && p[e] != 10 { e += 1 }
                if p[i] == 35 {                       // '#': een gemeente
                    let c = line(p, i, e)
                    if c.count > 3, let n = Int(c[1]) { munis[n] = (c[2], c[3]) }
                } else {
                    var t = i
                    while t < e && p[t] != 9 { t += 1 }
                    var t2 = t + 1
                    while t2 < e && p[t2] != 9 { t2 += 1 }
                    if t2 < e, let a = Double(String(decoding: p[i..<t], as: UTF8.self)), let o = Double(String(decoding: p[(t + 1)..<t2], as: UTF8.self)) {
                        let n = Int32(lat.count)
                        lat.append(Float(a)); lon.append(Float(o)); at.append(Int32(i))
                        cells[PlaceList.cell(a, o), default: []].append(n)
                    }
                }
                i = e + 1
            }
        }
        if lat.isEmpty { return nil }
    }

    private func line(_ p: UnsafeBufferPointer<UInt8>, _ a: Int, _ e: Int) -> [String] {
        String(decoding: p[a..<e], as: UTF8.self).components(separatedBy: "\t")
    }

    /// De dichtstbijzijnde plaats, hoogstens 25 km ver: naam, gemeente, land, en alle namen waarop je kan zoeken.
    func nearest(_ a: Double, _ o: Double) -> [String: Any]? {
        var best: Int32 = -1, dist = 25.0
        let k = cos(a * .pi / 180)
        let wide = max(1, Int(ceil(0.5 / max(0.02, k))))         // dicht bij de polen liggen de graden dichter bij elkaar
        for da in -1...1 {
            for dn in -wide...wide {
                for n in cells[PlaceList.cell(a + Double(da) * 0.5, o + Double(dn) * 0.5)] ?? [] {
                    let y = (Double(lat[Int(n)]) - a) * 111.2, x = (Double(lon[Int(n)]) - o) * 111.2 * k
                    let d = (x * x + y * y).squareRoot()
                    if d < dist { dist = d; best = n }
                }
            }
        }
        guard best >= 0 else { return nil }
        let c: [String] = data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            let i = Int(at[Int(best)])
            var e = i
            while e < p.count && p[e] != 10 { e += 1 }
            return line(p, i, e)
        }
        guard c.count > 5 else { return nil }
        let m = Int(c[5]).flatMap { munis[$0] }
        var names = [c[3]] + c[4].components(separatedBy: "|")
        if let m = m { names += [m.0] + m.1.components(separatedBy: "|") }
        return ["name": c[3], "muni": m?.0 ?? "", "cc": c[2], "lat": Double(lat[Int(best)]), "lon": Double(lon[Int(best)]),
                "names": names.filter { !$0.isEmpty }]
    }
}

extension ThumbJobs {
    /// Na het inlezen: van nieuwe foto's en video's de plaats lezen. Gebeurt per bestand maar één keer.
    func readPlaces(_ root: URL, name: String, entries: [Entry]) {
        queue.async { EjectGuard.shared.hold(root) { self.places(root, name: name, entries: entries) } }
    }

    private func places(_ root: URL, name: String, entries: [Entry]) {
        let t = targets(for: name)
        guard let base = t.check, !t.upload.isEmpty else { return }
        places(root, name: name, entries: entries, base: base, upload: t.upload)
    }

    func places(_ root: URL, name: String, entries: [Entry], base: URL, upload: [URL]) {
        let osv = entries.filter { !$0.isDir && $0.ext == "osv" }          // DJI Osmo 360
            .map { CardCheck.Item(name: $0.name, rel: $0.rel, size: $0.size, mtime: $0.mtime, kind: "video") }
        let items = (CardCheck.mediaItems(root, entries: entries) + osv).filter { it in
            let low = it.rel.lowercased()
            return it.kind != "audio" && !ThumbJobs.skipBundles.contains(where: { low.contains($0 + "/") })
        }
        var known = Set<String>()
        let key = { (it: CardCheck.Item) in "\(it.name.lowercased())|\(it.size)" }
        var i = 0
        while i < items.count {
            if EjectGuard.shared.stops(root) { return }
            // een oudere server kent geen plaatsen: dan niets doen
            guard let r = try? API.post(base, "api/gps_have", ["keys": items[i..<min(i + 1000, items.count)].map(key)]),
                  let h = r["have"] as? [String], r["v"] as? Int == 2 else {
                appLog("Plaatsen \(name): deze catalogus kan nog geen plaatsen en toestellen bewaren (add-on bijwerken)"); return
            }
            known.formUnion(h)
            i += 1000
        }
        // staat een video er twee keer, dan telt de kopie met de .SRT ernaast (daarin staat de plaats)
        let srt = Set(entries.filter { !$0.isDir && $0.ext == "srt" }.map { ($0.rel.lowercased() as NSString).deletingPathExtension })
        let beside = { (it: CardCheck.Item) in srt.contains((it.rel.lowercased() as NSString).deletingPathExtension) }
        let todo = (srt.isEmpty ? items : items.filter(beside) + items.filter { !beside($0) }).filter { known.insert(key($0)).inserted }
        if todo.isEmpty { return }
        appLog("Plaatsen \(name): \(todo.count) foto's/clips nakijken")
        defer { setPlaces("") }
        var list: PlaceList?, rows: [[Any]] = [], found = 0, stuck = 0, cloud = 0
        var spots: [[String: Any]] = [], nr: [String: Int] = [:], cams: [String] = [], seen = 0
        func flush() {
            guard !rows.isEmpty else { return }
            for b in upload { _ = try? API.post(b, "api/gps", ["items": rows, "places": spots, "cams": cams]) }
            rows = []; spots = []; nr = [:]; cams = []
        }
        for (n, it) in todo.enumerated() {
            if n % 100 == 0 { setPlaces("Toestel en plaats: \(Jobs.num(n)) van \(Jobs.num(todo.count))") }
            if EjectGuard.shared.stops(root) || (n % 50 == 0 && !FileManager.default.fileExists(atPath: root.path)) {
                flush(); appLog("Plaatsen \(name): gestopt na \(n), de volgende keer verder"); return
            }
            let url = root.appendingPathComponent(String(it.rel.drop(while: { $0 == "/" })))
            if GPS.inCloud(url) { cloud += 1; continue }
            guard let got = ThumbJobs.withTimeout(15, { autoreleasepool { GPS.read(url, video: it.kind == "video") } }) else {
                stuck += 1
                appLog("Plaatsen \(name): \(it.rel) reageert niet, overgeslagen")
                if stuck >= 3 { flush(); appLog("Plaatsen \(name): de schijf reageert niet meer, gestopt"); return }
                continue
            }
            stuck = 0
            // verdween het bestand of de schijf intussen, dan weten we niets: niet als "geen GPS" bewaren
            if got.0 == nil && !FileManager.default.fileExists(atPath: url.path) { continue }
            var cam: Any = NSNull()
            if let c = got.1, !c.isEmpty {
                seen += 1
                if let k = cams.firstIndex(of: c) { cam = k } else { cam = cams.count; cams.append(c) }
            }
            guard let (a, o) = got.0 else {
                rows.append([it.name, it.size, NSNull(), NSNull(), NSNull(), cam])
                if rows.count >= 500 { flush() }
                continue
            }
            found += 1
            if list == nil { list = PlaceList(); if list == nil { appLog("Plaatsen: de plaatsenlijst ontbreekt"); return } }
            var p: Any = NSNull()
            if let s = list?.nearest(a, o) {
                let k = "\(s["name"]!)|\(s["lat"]!)|\(s["lon"]!)"
                if nr[k] == nil { nr[k] = spots.count; spots.append(s) }
                p = nr[k]!
            }
            rows.append([it.name, it.size, a, o, p, cam])
            if rows.count >= 500 { flush() }
        }
        flush()
        if todo.count >= 100 { Jobs.shared.say("\(name): toestel en plaats gelezen. \(Jobs.num(seen)) beelden met een herkend toestel, \(Jobs.num(found)) met een plaats.") }
        appLog("Plaatsen \(name): klaar, \(todo.count) nagekeken: \(found) met GPS, \(seen) met een herkend toestel" + (cloud > 0 ? ", \(cloud) staan alleen in de cloud en zijn overgeslagen" : ""))
    }
}

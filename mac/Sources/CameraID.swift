// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AVFoundation
import Foundation
import ImageIO

/// Van welke camera komt een bestand? Uit de metadata van het bestand zelf, niet uit de kaart:
/// een kaart zit niet altijd in dezelfde camera.
enum CameraID {
    struct Cam: Hashable {
        let model: String      // bv. "Nikon Z 6_3", "Canon EOS R5", "Sony ILME-FX3", "RED A"
        let serial: String     // leeg als het niet in het bestand staat
    }

    /// Camera van één bestand (of RED-clip als map), of nil als het niet te lezen is.
    static func of(_ url: URL, isDir: Bool) -> Cam? {
        let ext = Indexer.ext(url.lastPathComponent)
        if ext == "rdc" || ext == "r3d" { return red(url) }
        if isDir { return nil }
        if CardCheck.photoExt.contains(ext) { return photo(url) }
        if CardCheck.videoExt.contains(ext) { return sonyXML(url) ?? video(url) }
        return nil
    }

    /// De naam die een DJI-toestel zelf in de beelden schrijft ("DJI Mavic3Pro", "DJI O4P", "DJI FC8383"): in de eerste 64 KB
    /// van de beelddata, met de lengte in de byte ervoor.
    static func dji(_ url: URL) -> String? {
        guard ["mp4", "mov", "osv"].contains(Indexer.ext(url.lastPathComponent)), let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var pos: UInt64 = 0
        var data: [UInt8] = []
        for _ in 0..<12 {
            guard (try? h.seek(toOffset: pos)) != nil else { return nil }
            let b = [UInt8](h.readData(ofLength: 16))
            guard b.count >= 8 else { return nil }
            var n = b[0..<4].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            if n == 1 && b.count == 16 { n = b[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
            if b[4..<8].elementsEqual("mdat".utf8) {
                guard (try? h.seek(toOffset: pos)) != nil else { return nil }
                data = [UInt8](h.readData(ofLength: 65536))
                break
            }
            let (next, over) = pos.addingReportingOverflow(n)
            if n < 8 || over { return nil }
            pos = next
        }
        var found: [String] = []
        for word in ["DJI ", "Osmo "] {
            let w = [UInt8](word.utf8)
            var i = 1
            while i + w.count < data.count {
                let len = Int(data[i - 1])
                if data[i] == w[0], data[i..<(i + w.count)].elementsEqual(w), len > w.count, len < 40, i + len <= data.count,
                   data[i..<(i + len)].allSatisfy({ $0 >= 32 && $0 < 127 }) {
                    found.append(String(decoding: data[i..<(i + len)], as: UTF8.self))
                    i += len
                } else { i += 1 }
            }
        }
        // liever de naam ("DJI Mavic3Pro") dan de code van de lens ("DJI FC4382")
        return found.first { $0.range(of: "(FC|AC|OQ|HG)[0-9]{3}", options: .regularExpression) == nil } ?? found.first
    }

    // MARK: foto's (ook RAW: CR3, NEF, ARW, ...)

    private static func photo(_ url: URL) -> Cam? { properties(url).flatMap { photo($0) } }

    /// Alle gegevens van een foto. Eén keer openen volstaat voor camera én plaats (scheelt veel op een trage schijf).
    static func properties(_ url: URL) -> [CFString: Any]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCopyPropertiesAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any]
    }

    static func photo(_ p: [CFString: Any]) -> Cam? {
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let aux = p[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        guard let model = tiff[kCGImagePropertyTIFFModel] as? String else { return nil }
        let serial = (exif["BodySerialNumber" as CFString] as? String)
            ?? (aux[kCGImagePropertyExifAuxSerialNumber] as? String) ?? ""
        return Cam(model: name(make: tiff[kCGImagePropertyTIFFMake] as? String, model: model), serial: clean(serial))
    }

    // MARK: video

    /// QuickTime/MP4-metadata (Nikon, Canon, DJI, GoPro, iPhone, ...).
    private static func video(_ url: URL) -> Cam? {
        let asset = AVURLAsset(url: url)
        var make: String?, model: String?, serial = ""
        for f in asset.availableMetadataFormats {
            for item in asset.metadata(forFormat: f) {
                let key = (item.commonKey?.rawValue ?? item.identifier?.rawValue ?? (item.key as? String) ?? "").lowercased()
                guard let v = text(item), !v.isEmpty else { continue }
                if key == "make" || key.hasSuffix("make") || key.hasSuffix("/manu") { make = make ?? v }
                else if key == "model" || key.hasSuffix(".model") || key.hasSuffix("/model") || key.hasSuffix("/modl") { model = model ?? v }
                else if key.contains("serial") { serial = serial.isEmpty ? v : serial }
            }
        }
        guard let m = model else { return nil }
        if serial.isEmpty { serial = canonSerial(url) ?? "" }
        return Cam(model: name(make: make, model: m), serial: clean(serial))
    }

    /// Tekst uit een metadata-item; Canon zet merk en model als data (4 nullen, taalcode, tekst).
    private static func text(_ item: AVMetadataItem) -> String? {
        if let s = item.stringValue { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard var d = item.dataValue, d.count > 6 else { return nil }
        if d.prefix(4).allSatisfy({ $0 == 0 }) { d = d.dropFirst(6) }
        guard let s = String(data: Data(d.prefix { $0 != 0 }), encoding: .utf8) else { return nil }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Canon-video (CNCV in het begin van het bestand): het serienummer van de camera staat als
    /// eerste reeks van 10 tot 14 cijfers na een rij nullen (de tweede is die van de lens).
    private static func canonSerial(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let d = h.readData(ofLength: 65536)
        guard d.range(of: Data("CNCV".utf8)) != nil else { return nil }
        let b = [UInt8](d)
        var zeros = 0, i = 0
        while i < b.count {
            if b[i] == 0 { zeros += 1; i += 1; continue }
            if zeros >= 8, (48...57).contains(b[i]) {
                var j = i
                while j < b.count, (48...57).contains(b[j]) { j += 1 }
                if (10...14).contains(j - i), j < b.count, b[j] == 0 { return String(bytes: b[i..<j], encoding: .ascii) }
                i = j
            }
            zeros = 0; i += 1
        }
        return nil
    }

    /// Sony (XAVC): naast C0001.MP4 staat C0001M01.XML met <Device manufacturer=".." modelName=".." serialNo="..">.
    private static func sonyXML(_ url: URL) -> Cam? {
        let base = url.deletingPathExtension().lastPathComponent
        let dir = url.deletingLastPathComponent()
        for n in [base + "M01.XML", base + "M01.xml"] {
            let x = dir.appendingPathComponent(n)
            guard let s = try? String(contentsOf: x, encoding: .utf8), let dev = s.range(of: "<Device[^>]*>", options: .regularExpression) else { continue }
            let tag = String(s[dev])
            func attr(_ a: String) -> String? {
                guard let r = tag.range(of: a + "=\"[^\"]*\"", options: .regularExpression) else { return nil }
                return String(tag[r].dropFirst(a.count + 2).dropLast())
            }
            guard let model = attr("modelName") else { continue }
            return Cam(model: name(make: attr("manufacturer"), model: model), serial: clean(attr("serialNo") ?? ""))
        }
        return nil
    }

    /// RED: de clipnaam begint met de cameraletter (A001_C003_... = camera A).
    private static func red(_ url: URL) -> Cam? {
        guard let c = url.lastPathComponent.first, c.isLetter else { return nil }
        return Cam(model: "RED " + String(c).uppercased(), serial: "")
    }

    // MARK: namen

    /// "NIKON CORPORATION" + "NIKON Z 6_3" -> "Nikon Z 6_3"; "Canon" + "Canon EOS R5" -> "Canon EOS R5"; "DJI" + "FC3582" -> "DJI FC3582".
    static func name(make: String?, model: String) -> String {
        var m = model.trimmingCharacters(in: .whitespaces)
        let brand = (make ?? "").split(separator: " ").first.map(String.init) ?? ""
        if !brand.isEmpty && !m.lowercased().hasPrefix(brand.lowercased()) { m = brand + " " + m }
        // hoofdletters van het merk netjes, de rest van het model laten zoals de camera het schrijft
        if let first = m.split(separator: " ").first, first.count > 3, first == first.uppercased(), first.allSatisfy(\.isLetter) {
            m = first.prefix(1) + first.dropFirst().lowercased() + m.dropFirst(first.count)
        }
        return m.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }

    private static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "0").union(.whitespaces)).isEmpty ? "" : s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: mappen per camera

    /// Kiest voor elk bestand de map van zijn camera. Twee camera's van hetzelfde model krijgen
    /// het einde van hun serienummer erbij ("Sony ILME-FX3 4821"). Onleesbaar: de naam van de kaart.
    final class Sorter {
        private var folder: [String: String] = [:]     // pad -> mapnaam
        private let fallback: (URL) -> String

        init(sources: [(url: URL, isDir: Bool)], fallback: @escaping (URL) -> String) {
            self.fallback = fallback
            var cams: [String: Cam] = [:]
            for s in sources { if let c = CameraID.of(s.url, isDir: s.isDir) { cams[s.url.path] = c } }
            // per model: hoeveel verschillende serienummers?
            var serials: [String: Set<String>] = [:]
            for c in cams.values where !c.serial.isEmpty { serials[c.model, default: []].insert(c.serial) }
            for (path, c) in cams {
                let many = (serials[c.model]?.count ?? 0) > 1
                folder[path] = many && !c.serial.isEmpty ? "\(c.model) \(c.serial.suffix(4))" : c.model
            }
            appLog("Per camera: " + (Set(folder.values).sorted().joined(separator: ", ").nilIfEmpty ?? "geen camera gevonden")
                + (cams.count < sources.count ? " (\(sources.count - cams.count) zonder camera: map van de kaart)" : ""))
        }

        func name(for url: URL) -> String { folder[url.path] ?? fallback(url) }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

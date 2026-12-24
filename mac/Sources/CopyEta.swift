// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

/// Hoelang het nog duurt, en hoeveel bestanden al klaar zijn, terwijl Wrangle kopieert.
/// Kleine bestanden kosten vooral tijd per stuk (elk bestand wordt eerst echt naar de schijf geschreven), grote per byte.
/// Alleen op bytes schatten geeft bij veel kleine bestanden vooraan een veel te lange tijd. Daarom worden beide
/// apart gemeten: seconden per bestand en seconden per 100 MB.
final class CopyEta {
    private static let unit = 100_000_000.0
    private let ends: [Int64]          // bytes tot en met bestand i, in de volgorde waarin Wrangle kopieert (op pad)
    let bytes: Int64
    var files: Int { ends.count }

    // startwaarden, tot er genoeg gemeten is: 10 ms per bestand, 300 MB/s
    private var perFile = 0.01, perUnit = 0.33
    private var ff = 0.0, fu = 0.0, uu = 0.0, ft = 0.0, ut = 0.0
    private var measured = 0
    private var verifying = false
    private var lastT: Double? = nil, lastFiles = 0, lastBytes = 0.0

    /// files: pad binnen de bron en grootte.
    init(_ list: [(path: String, size: Int64)]) {
        var sum: Int64 = 0
        ends = list.map { (Array($0.path.utf8), $0.size) }.sorted { $0.0.lexicographicallyPrecedes($1.0) }.map { sum += $0.1; return sum }
        bytes = sum
    }

    /// Aantal bestanden dat klaar is na zoveel bytes.
    func filesDone(_ b: Int64) -> Int {
        if b >= bytes { return ends.count }
        var lo = 0, hi = ends.count
        while lo < hi { let m = (lo + hi) / 2; if ends[m] <= b { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// Bij elk bericht van Wrangle. fraction = deel van deze stap (kopiëren of controleren). Geeft de resterende seconden, nil = nog te vroeg.
    func left(verify: Bool, fraction: Double, now: Double = ProcessInfo.processInfo.systemUptime) -> Double? {
        let b = (fraction.isFinite ? min(max(fraction, 0), 1) : 0) * Double(bytes)
        let n = filesDone(Int64(b))
        if verify != verifying || lastT == nil {
            // het controleren leest alleen: opnieuw meten, met de snelheid van het kopiëren als start
            if verify && !verifying { perFile = min(perFile, 0.01); ff = 0; fu = 0; uu = 0; ft = 0; ut = 0 }
            verifying = verify
            lastT = now; lastFiles = n; lastBytes = b
        } else if let t = lastT, now - t >= 1 {
            let dt = now - t, df = Double(n - lastFiles), du = (b - lastBytes) / CopyEta.unit
            let keep = 0.97
            ff = ff * keep + df * df; fu = fu * keep + df * du; uu = uu * keep + du * du
            ft = ft * keep + df * dt; ut = ut * keep + du * dt
            solve()
            measured += 1
            lastT = now; lastFiles = n; lastBytes = b
        }
        guard measured >= 3 else { return nil }
        let here = cost(ends.count - n, Double(bytes) - b)
        return verify ? here : here + Double(bytes) / CopyEta.unit * perUnit + Double(ends.count) * min(perFile, 0.01)
    }

    private func cost(_ files: Int, _ b: Double) -> Double { Double(files) * perFile + b / CopyEta.unit * perUnit }

    /// Kleinste kwadraten met een lichte trek naar de vorige waarden; nooit negatief.
    private func solve() {
        let l = 0.5
        let a = ff + l, c = uu + l, x = ft + l * perFile, y = ut + l * perUnit
        let det = a * c - fu * fu
        guard det > 1e-9 else { return }
        var f = (x * c - y * fu) / det, u = (a * y - fu * x) / det
        if f < 0 { f = 0; u = y / c }
        if u < 0 { u = 0; f = x / a }
        perFile = f; perUnit = u
    }
}

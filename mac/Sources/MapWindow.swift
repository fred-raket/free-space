// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit
import MapKit

/// Eén plek met beelden (op ongeveer een meter samengenomen door de catalogus).
struct MapSpot {
    let at: CLLocationCoordinate2D, point: MKMapPoint, count: Int
}

/// Een bol op de kaart: één plek, of meerdere die op het scherm te dicht bij elkaar staan.
final class MapGroup: MKPointAnnotation {
    let spots: [MapSpot], total: Int
    var key: String { "\(coordinate.latitude),\(coordinate.longitude),\(total),\(spots.count)" }

    init(_ s: [MapSpot]) {
        spots = s
        total = s.reduce(0) { $0 + $1.count }
        super.init()
        coordinate = s[0].at
    }

    /// Neemt samen wat dichter dan `gap` bij elkaar staat. De drukste plek trekt haar buren aan, dus geen twee bollen
    /// overlappen. Zelf gedaan: het samennemen van MapKit crashte met 1.500 punten tijdens het inzoomen.
    static func make(_ all: [MapSpot], gap: Double) -> [MapGroup] {
        struct Cell: Hashable { let x: Int, y: Int }
        func cell(_ p: MKMapPoint) -> Cell { Cell(x: Int(p.x / gap), y: Int(p.y / gap)) }
        var grid: [Cell: [Int]] = [:]
        for (i, s) in all.enumerated() { grid[cell(s.point), default: []].append(i) }
        var used = [Bool](repeating: false, count: all.count), out: [MapGroup] = []
        for i in all.indices.sorted(by: { (all[$0].count, $1) > (all[$1].count, $0) }) where !used[i] {
            used[i] = true
            var mine = [all[i]]
            let c = cell(all[i].point)
            for x in c.x - 1...c.x + 1 { for y in c.y - 1...c.y + 1 { for j in grid[Cell(x: x, y: y)] ?? [] where !used[j] {
                if hypot(all[j].point.x - all[i].point.x, all[j].point.y - all[i].point.y) < gap { used[j] = true; mine.append(all[j]) }
            } } }
            out.append(MapGroup(mine))
        }
        return out
    }
}

/// Bol met het aantal beelden.
final class MapBubble: MKAnnotationView {
    static let id = "beeld"
    static let widest: CGFloat = 58
    static let color = NSColor(srgbRed: 0x2e / 255, green: 0xcd / 255, blue: 0xd8 / 255, alpha: 1)

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        displayPriority = .required
    }
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        let n = (annotation as? MapGroup)?.total ?? 0
        let r = min(11 + CGFloat(log2(Double(max(n, 1)))) * 1.5, Self.widest / 2 - 4)
        let label = n > 9999 ? "\(n / 1000)k" : "\(n)"
        image = NSImage(size: NSSize(width: 2 * r + 8, height: 2 * r + 8), flipped: false) { b in
            Self.color.withAlphaComponent(0.28).setFill()
            NSBezierPath(ovalIn: b).fill()
            Self.color.setFill()
            NSBezierPath(ovalIn: b.insetBy(dx: 4, dy: 4)).fill()
            let s = NSAttributedString(string: label, attributes: [.font: NSFont.boldSystemFont(ofSize: r > 15 ? 12 : 10),
                                                                   .foregroundColor: NSColor(srgbRed: 0.02, green: 0.16, blue: 0.18, alpha: 1)])
            s.draw(at: NSPoint(x: b.midX - s.size().width / 2, y: b.midY - s.size().height / 2))
            return true
        }
        setAccessibilityLabel("\(n) beelden")
    }
}

/// Een beeld in de lijst rechts.
struct MapFile {
    let name: String, kind: String, place: String, cam: String, date: Date?, count: Int
    let at: [(id: Int, disk: String, path: String)]

    init?(_ d: [String: Any]) {
        guard let n = d["name"] as? String, let l = d["at"] as? [[String: Any]] else { return nil }
        name = n
        kind = d["kind"] as? String ?? ""
        place = d["place"] as? String ?? ""
        count = d["n"] as? Int ?? 1
        cam = d["cam"] as? String ?? ""
        date = (d["mtime"] as? Double).map { Date(timeIntervalSince1970: $0) }
        at = l.compactMap { e in
            guard let i = e["id"] as? Int, let k = e["disk"] as? String, let p = e["path"] as? String else { return nil }
            return (i, k, p)
        }
        if at.isEmpty { return nil }
    }

    /// Bij voorkeur de kopie op een schijf die nu aan deze Mac hangt.
    func best(_ mounted: Set<String>) -> (id: Int, disk: String, path: String) { at.first { mounted.contains($0.disk) } ?? at[0] }
}

final class MapRow: NSTableCellView {
    let thumb = NSImageView(), title = NSTextField(labelWithString: ""), sub = NSTextField(labelWithString: ""), more = NSTextField(labelWithString: "")
    var key = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        thumb.imageScaling = .scaleProportionallyDown
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 5
        thumb.layer?.masksToBounds = true
        thumb.layer?.backgroundColor = NSColor(white: 0.14, alpha: 1).cgColor
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        for t in [sub, more] {
            t.font = .systemFont(ofSize: 11)
            t.textColor = .secondaryLabelColor
            t.lineBreakMode = .byTruncatingMiddle
        }
        let text = NSStackView(views: [title, sub, more])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        for v in [title, sub, more] { v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        for v in [thumb, text] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), thumb.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 84), thumb.heightAnchor.constraint(equalToConstant: 56),
            text.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 10), text.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            text.centerYAnchor.constraint(equalTo: centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Venster "Bekijk op kaart": alle beelden met een plaats, op Apple Kaarten.
/// De kaart haalt alleen kaartbeelden van het gebied dat je bekijkt op bij Apple; bestanden en namen blijven hier.
final class MapWindowController: NSWindowController, MKMapViewDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = MapWindowController()
    /// Toont een bestand in de catalogus (nummer van het bestand).
    var onOpen: ((Int) -> Void)?

    private let map = MKMapView(), table = NSTableView(), head = NSTextField(labelWithString: ""), note = NSTextField(wrappingLabelWithString: "")
    private let style = NSSegmentedControl(labels: ["Kaart", "Satelliet"], trackingMode: .selectOne, target: nil, action: nil)
    private let kind = NSPopUpButton(), year = NSPopUpButton()
    private let side = NSView()
    private var sideWidth: NSLayoutConstraint!
    private var files: [MapFile] = [], mounted: Set<String> = []
    private var base: URL?
    private var round = 0, listRound = 0          // antwoorden op een oudere vraag tellen niet meer
    private var fitted = false
    private var spots: [MapSpot] = [], drawnScale = 0.0
    static let kinds = [("Alle beelden", ""), ("Drone", "drone"), ("Foto's", "image"), ("Video's", "video")]
    /// Donkere laag boven de wegen en onder de namen: wegen vallen bijna weg (Apple kan ze niet verbergen).
    private let shade: MKPolygon = {
        let c = [(85.0, -180.0), (85, 0), (85, 180), (-85, 180), (-85, 0), (-85, -180)].map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }
        return MKPolygon(coordinates: c, count: c.count)
    }()
    private let cache = NSCache<NSString, NSImage>()
    private let thumbs: OperationQueue = {
        let q = OperationQueue()
        q.name = "kaart-miniaturen"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()
    private let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "nl_BE")
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Bekijk op kaart"
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 640, height: 420)
        w.center()
        w.setFrameAutosaveName("kaart")
        super.init(window: w)
        cache.countLimit = 600
        build(w)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build(_ w: NSWindow) {
        map.delegate = self
        map.mapType = .mutedStandard
        map.pointOfInterestFilter = .excludingAll
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsZoomControls = true
        map.addOverlay(shade, level: .aboveRoads)
        map.register(MapBubble.self, forAnnotationViewWithReuseIdentifier: MapBubble.id)

        style.selectedSegment = 0
        style.target = self
        style.action = #selector(styleChanged)
        for (t, _) in Self.kinds { kind.addItem(withTitle: t) }
        year.addItem(withTitle: "Alle jaren")
        for p in [kind, year] { p.target = self; p.action = #selector(filterChanged) }
        let bar = NSStackView(views: [style, kind, year])
        bar.spacing = 10
        note.textColor = .secondaryLabelColor
        note.alignment = .right
        note.lineBreakMode = .byTruncatingTail
        note.maximumNumberOfLines = 1

        table.headerView = nil
        table.rowHeight = 70
        table.backgroundColor = .clear
        table.style = .plain
        let col = NSTableColumn(identifier: .init("f"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        head.font = .systemFont(ofSize: 13, weight: .semibold)
        head.lineBreakMode = .byTruncatingTail
        head.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let close = NSButton(title: "Sluiten", target: self, action: #selector(closeList))
        close.bezelStyle = .rounded
        close.controlSize = .small

        side.clipsToBounds = true
        for v in [head, close, scroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; side.addSubview(v) }
        let c = NSView()
        w.contentView = c
        for v in [bar, note, map, side] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(v) }
        sideWidth = side.widthAnchor.constraint(equalToConstant: 0)
        let inner = scroll.widthAnchor.constraint(equalToConstant: 330)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: c.topAnchor, constant: 10), bar.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 12),
            note.centerYAnchor.constraint(equalTo: bar.centerYAnchor), note.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -14),
            note.leadingAnchor.constraint(greaterThanOrEqualTo: bar.trailingAnchor, constant: 12),
            map.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10), map.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            map.bottomAnchor.constraint(equalTo: c.bottomAnchor), map.trailingAnchor.constraint(equalTo: side.leadingAnchor),
            side.topAnchor.constraint(equalTo: map.topAnchor), side.bottomAnchor.constraint(equalTo: c.bottomAnchor),
            side.trailingAnchor.constraint(equalTo: c.trailingAnchor), sideWidth,
            head.topAnchor.constraint(equalTo: side.topAnchor, constant: 10), head.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 12),
            close.centerYAnchor.constraint(equalTo: head.centerYAnchor), close.trailingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: -10),
            head.trailingAnchor.constraint(lessThanOrEqualTo: close.leadingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 10), scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            scroll.bottomAnchor.constraint(equalTo: side.bottomAnchor), inner])
    }

    // MARK: tonen en laden

    /// Opent het venster met de catalogus die nu open staat.
    /// - Parameter only: welke soort (zoals in `kinds`), of nil om de keuze te laten staan.
    func show(_ base: URL?, only: String? = nil) {
        if let k = only, let i = Self.kinds.firstIndex(where: { $0.1 == k }), i != kind.indexOfSelectedItem { kind.selectItem(at: i); closeList() }
        if base != self.base { fitted = false; closeList() }
        self.base = base
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        load()
    }

    private var query: String {
        let k = Self.kinds[max(0, kind.indexOfSelectedItem)].1
        return "kind=\(k)&year=\(Int(year.titleOfSelectedItem ?? "") ?? 0)"
    }

    private func load() {
        round += 1
        let mine = round, q = query
        guard let b = base else { note.stringValue = "Er staat geen catalogus open"; return }
        note.stringValue = "Laden…"
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try API.get(b, "api/map_points?\(q)", timeout: 30) }
            DispatchQueue.main.async {
                guard mine == self.round else { return }
                switch r {
                case .failure(let e):
                    appLog("Kaart: \(e)")
                    self.spots = []
                    self.map.removeAnnotations(self.map.annotations)
                    self.note.stringValue = "Deze catalogus kan de kaart nog niet tonen. Is de add-on bijgewerkt en bereikbaar?"
                case .success(let d): self.fill(d)
                }
            }
        }
    }

    private func fill(_ d: [String: Any]) {
        spots = (d["points"] as? [[Double]] ?? []).compactMap { p in
            guard p.count == 3, CLLocationCoordinate2DIsValid(.init(latitude: p[0], longitude: p[1])) else { return nil }
            let c = CLLocationCoordinate2D(latitude: p[0], longitude: p[1])
            return MapSpot(at: c, point: MKMapPoint(c), count: Int(p[2]))
        }
        let was = year.titleOfSelectedItem
        year.removeAllItems()
        year.addItems(withTitles: ["Alle jaren"] + (d["years"] as? [Int] ?? []).map(String.init))
        if let t = was, year.itemTitles.contains(t) { year.selectItem(withTitle: t) }
        let n = d["total"] as? Int ?? 0
        note.stringValue = n > 0 ? "\(Jobs.num(n)) beelden met een plaats" : "Geen beelden met een plaats"
        // het filter bestaat uit een jaar dat er bij deze soort niet is: opnieuw met alle jaren
        if n == 0, was != nil, was != "Alle jaren", year.indexOfSelectedItem == 0 { return load() }
        if !fitted, !spots.isEmpty { fitted = true; zoom(to: spots, animated: false) }
        drawnScale = 0
        draw()
    }

    /// Kaartpunten per schermpunt: hoe ver er ingezoomd is.
    private var scale: Double { map.visibleMapRect.width / max(1, Double(map.bounds.width)) }

    /// Bollen voor deze zoom. Verslepen verandert niets aan de bollen, dus dan gebeurt er niets.
    private func draw() {
        let z = scale
        guard z > 0, z.isFinite, drawnScale == 0 || abs(log2(z / drawnScale)) > 0.1 else { return }
        drawnScale = z
        let new = Dictionary(MapGroup.make(spots, gap: z * Double(MapBubble.widest)).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let old = map.annotations.compactMap { $0 as? MapGroup }
        let keep = Set(old.map { $0.key }).intersection(new.keys)
        map.removeAnnotations(old.filter { !keep.contains($0.key) })
        map.addAnnotations(new.values.filter { !keep.contains($0.key) })
    }

    private func zoom(to spots: [MapSpot], animated: Bool) {
        let r = spots.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1.point, size: MKMapSize(width: 1, height: 1))) }
        guard !r.isNull, let c = spots.first?.at else { return }
        let least = 250 * MKMapPointsPerMeterAtLatitude(c.latitude)        // nooit dichter dan 250 meter
        let box = r.insetBy(dx: min(0, (r.width - least) / 2), dy: min(0, (r.height - least) / 2))
        map.setVisibleMapRect(box, edgePadding: NSEdgeInsets(top: 60, left: 60, bottom: 60, right: 60), animated: animated)
    }

    // MARK: bediening

    @objc private func styleChanged() {
        let sat = style.selectedSegment == 1
        map.mapType = sat ? .hybrid : .mutedStandard
        if sat { map.removeOverlay(shade) } else { map.addOverlay(shade, level: .aboveRoads) }
    }

    @objc private func filterChanged() { closeList(); load() }

    @objc private func closeList() {
        listRound += 1
        thumbs.cancelAllOperations()
        files = []
        table.reloadData()
        sideWidth.constant = 0
    }

    private func clicked(_ s: [MapSpot]) {
        list(s)
        window?.layoutIfNeeded()                   // eerst plaats voor de lijst, dan inzoomen op wat overblijft
        zoom(to: s, animated: true)
    }

    private func list(_ spots: [MapSpot]) {
        guard let b = base else { return }
        listRound += 1
        thumbs.cancelAllOperations()
        let mine = listRound, e = 0.000006          // de punten zijn afgerond
        let la = spots.map { $0.at.latitude }, lo = spots.map { $0.at.longitude }
        let q = "s=\(la.min()! - e)&n=\(la.max()! + e)&w=\(lo.min()! - e)&e=\(lo.max()! + e)&\(query)"
        files = []
        table.reloadData()
        head.stringValue = "Laden…"
        sideWidth.constant = 330
        DispatchQueue.global(qos: .userInitiated).async {
            let d = try? API.get(b, "api/map_files?\(q)", timeout: 30)
            let l = (d?["files"] as? [[String: Any]] ?? []).compactMap { MapFile($0) }
            let disks = Set(l.flatMap { $0.at.map { $0.disk } })
            let here = disks.filter { Offload.mount($0) != nil }
            DispatchQueue.main.async {
                guard mine == self.listRound else { return }
                self.files = l
                self.mounted = here
                let n = d?["total"] as? Int ?? 0
                let places = Set(l.map { $0.place })
                self.head.stringValue = d == nil ? "Kon de beelden niet ophalen" : (places.count == 1 ? places.first! + ": " : "")
                    + (l.count < (d?["rows"] as? Int ?? 0) ? "nieuwste \(l.count) van " : "") + "\(Jobs.num(n)) \(n == 1 ? "beeld" : "beelden")"
                self.table.reloadData()
                self.table.scrollRowToVisible(0)
            }
        }
    }

    @objc private func rowClicked() {
        guard files.indices.contains(table.clickedRow) else { return }
        onOpen?(files[table.clickedRow].best(mounted).id)
    }

    // MARK: kaart

    func mapView(_ v: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
        guard a is MapGroup else { return nil }
        return v.dequeueReusableAnnotationView(withIdentifier: MapBubble.id, for: a)
    }

    /// Klik op een bol. Via de selectie van de kaart zelf: een eigen klikherkenner verliest het soms van die van de kaart.
    func mapView(_ v: MKMapView, didSelect b: MKAnnotationView) {
        guard let g = b.annotation as? MapGroup else { return }
        DispatchQueue.main.async {          // niet verschuiven terwijl de kaart de klik nog afhandelt
            v.deselectAnnotation(g, animated: false)          // anders telt een tweede klik op dezelfde bol niet
            self.clicked(g.spots)
        }
    }

    func mapViewDidChangeVisibleRegion(_ v: MKMapView) { DispatchQueue.main.async { self.draw() } }

    func mapView(_ v: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
        let r = MKPolygonRenderer(overlay: o)
        r.fillColor = NSColor(srgbRed: 0x16 / 255, green: 0x18 / 255, blue: 0x1c / 255, alpha: 0.62)
        return r
    }

    // MARK: lijst

    func numberOfRows(in t: NSTableView) -> Int { files.count }

    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("beeld")
        let v = t.makeView(withIdentifier: id, owner: nil) as? MapRow ?? MapRow()
        v.identifier = id
        let f = files[row], at = f.best(mounted)
        v.title.stringValue = f.count > 1 ? "Reeks van \(Jobs.num(f.count)) foto's" : f.name
        v.sub.stringValue = ([f.date.map { day.string(from: $0) } ?? "", f.cam].filter { !$0.isEmpty }).joined(separator: " · ")
        let folder = (at.path as NSString).deletingLastPathComponent
        v.more.stringValue = at.disk + (f.at.count > 1 ? " en \(f.at.count - 1) andere" : "") + " · " + (folder as NSString).lastPathComponent
        v.toolTip = f.at.map { "\($0.disk): \($0.path)" }.joined(separator: "\n") 
            + (f.at.contains { mounted.contains($0.disk) } ? "" : "\nSchijf niet aangesloten") + "\nKlik om te tonen in Free Space"
        thumb(at, live: mounted.contains(at.disk), video: f.kind == "video", into: v)
        return v
    }

    /// Miniatuur: live van het bestand als de schijf hier hangt, anders uit de catalogus.
    private func thumb(_ at: (id: Int, disk: String, path: String), live: Bool, video: Bool, into v: MapRow) {
        let key = "\(base?.absoluteString ?? "")|\(at.id)"
        v.key = key
        v.thumb.contentTintColor = nil
        if let i = cache.object(forKey: key as NSString) { v.thumb.image = i; return }
        // zolang (of als) er geen miniatuur is: een icoon
        v.thumb.image = NSImage(systemSymbolName: video ? "film" : "photo", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        v.thumb.contentTintColor = NSColor(white: 0.42, alpha: 1)
        guard let b = base else { return }
        thumbs.addOperation { [weak self, weak v] in
            // intussen voorbij gescrold: niet meer nodig
            guard DispatchQueue.main.sync(execute: { v?.key == key }) else { return }
            var img: NSImage?
            if live, let root = Offload.mount(at.disk) {
                let u = root.appendingPathComponent(String(at.path.drop(while: { $0 == "/" })))
                if !GPS.inCloud(u) { img = LiveThumbHandler.make(u, size: 168).flatMap { NSImage(data: $0) } }
            }
            if img == nil, let u = URL(string: "api/thumb?id=\(at.id)", relativeTo: b) {
                img = (try? Data(contentsOf: u)).flatMap { NSImage(data: $0) }
            }
            guard let i = img else { return }
            DispatchQueue.main.async {
                self?.cache.setObject(i, forKey: key as NSString)
                if v?.key == key { v?.thumb.contentTintColor = nil; v?.thumb.image = i }
            }
        }
    }
}

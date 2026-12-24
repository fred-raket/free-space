// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit

/// Wat het kopieervenster toont. Wordt door de kopieer-thread gevuld en op de hoofdthread getekend.
struct CopyStats {
    var phase = ""                 // "Kopiëren" of "Controleren"
    var file = ""
    var fileFrac = 0.0             // kopiëren = 0..0,5, controleren = 0,5..1 (de balk springt niet terug)
    var total = 0.0                // 0..1 van al het werk (kopiëren + controleren)
    var bytesDone: Int64 = 0       // veilig gekopieerd en gecontroleerd
    var bytesTotal: Int64 = 0
    var filesDone = 0
    var filesTotal = 0
    var speed = 0.0                // bytes per seconde, afgevlakt
    var left: Double? = nil        // seconden
}

/// Venster met de voortgang van het kopiëren: één duidelijke totaalbalk, cijfers die rustig bijwerken,
/// het bestand dat nu bezig is en de laatste bestanden die gecontroleerd zijn.
final class CopyProgressWindow: NSWindowController, NSWindowDelegate {
    private static var all: [CopyProgressWindow] = []
    private let titleLabel = NSTextField(labelWithString: "")
    private let routeLabel = NSTextField(labelWithString: "")
    private let percentLabel = NSTextField(labelWithString: "0%")
    private let totalBar = FSBar(height: 8)
    private var statValues: [NSTextField] = []
    private let fileLabel = NSTextField(labelWithString: "Voorbereiden…")
    private let phaseLabel = NSTextField(labelWithString: "")
    private let fileBar = FSBar(height: 4)
    private let recentLabel = NSTextField(labelWithString: "")
    private let footLabel = NSTextField(labelWithString: "Elk bestand wordt na het kopiëren opnieuw van de schijf gelezen en vergeleken (xxHash64).")
    private let stopButton = NSButton(title: "Stoppen", target: nil, action: nil)
    private let finderButton = NSButton(title: "Toon in Finder", target: nil, action: nil)
    private let notifyBox = NSButton(checkboxWithTitle: "Melding op mijn telefoon als het klaar is", target: nil, action: nil)
    /// Gelezen door de kopieer-thread op het einde: alleen dan een melding via Home Assistant.
    private(set) var notifyWanted = false
    private var recent: [String] = []
    private var folder: String?
    private var finished = false
    private var statNames: [NSTextField] = []
    private let doneIcon = NSImageView()
    private let started = Date()
    private var closeTimer: Timer?
    private var closeIn = 15
    /// Gelezen door de kopieer-thread.
    private(set) var stopped = false

    /// Loopt er nu een kopie? (dan geen updatemelding ertussen)
    static var busy: Bool { all.contains { !$0.finished } }

    // MARK: klein in het hoofdvenster (rondje bij de schijf en onderaan)

    private static var lastID = 0
    private let id: Int
    private let name: String
    private var pct = 0
    private var ok = false
    /// Waar deze kopie naartoe gaat: namen van de schijven, "@mac" = deze Mac.
    private var disks: [String] = []

    /// Wat de pagina toont, als JavaScript.
    static var pageJS: String {
        let list: [[String: Any]] = all.map { ["id": $0.id, "title": $0.name, "pct": $0.pct, "done": $0.finished, "ok": $0.ok, "disks": $0.disks] }
        return "window.__scCopies = \(Welcome.json(list)); if(window.copyState) copyState();"
    }
    private static func push() { (NSApp.delegate as? AppDelegate)?.main?.runJS(pageJS) }

    /// Klik op het rondje: het kopieervenster terug naar voren.
    static func show(_ id: Int) {
        guard let w = all.first(where: { $0.id == id })?.window else { return push() }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Venster dicht tijdens het kopiëren = verbergen, de kopie loopt door. Stoppen kan met de knop Stoppen.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if finished { return true }
        sender.orderOut(nil)
        return false
    }

    static func open(title: String) -> CopyProgressWindow {
        let w = CopyProgressWindow(title: title)
        all.append(w)
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return w
    }

    private static func small(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s.uppercased())
        l.font = .systemFont(ofSize: 10, weight: .semibold)
        l.textColor = .tertiaryLabelColor
        return l
    }

    init(title: String) {
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 330),
                           styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        win.title = "Kopiëren naar \(title)"
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.center()
        CopyProgressWindow.lastID += 1
        id = CopyProgressWindow.lastID
        name = title
        super.init(window: win)
        win.delegate = self

        titleLabel.stringValue = "Kopiëren naar \(title)"
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        routeLabel.textColor = .secondaryLabelColor
        routeLabel.lineBreakMode = .byTruncatingMiddle
        percentLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        percentLabel.alignment = .right

        // vier cijfers naast elkaar
        var cols: [NSView] = []
        for name in ["Gekopieerd", "Bestanden", "Snelheid", "Nog"] {
            let v = NSTextField(labelWithString: "–")
            v.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            statValues.append(v)
            let head = CopyProgressWindow.small(name)
            statNames.append(head)
            let c = NSStackView(views: [head, v])
            c.orientation = .vertical
            c.alignment = .leading
            c.spacing = 3
            cols.append(c)
        }
        let stats = NSStackView(views: cols)
        stats.orientation = .horizontal
        stats.distribution = .fillEqually
        stats.spacing = 12

        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.font = .systemFont(ofSize: 12.5)
        phaseLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        phaseLabel.textColor = .secondaryLabelColor
        phaseLabel.alignment = .right
        recentLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        recentLabel.textColor = .secondaryLabelColor
        recentLabel.maximumNumberOfLines = 3
        recentLabel.lineBreakMode = .byTruncatingMiddle
        footLabel.font = .systemFont(ofSize: 11)
        footLabel.textColor = .tertiaryLabelColor
        footLabel.lineBreakMode = .byWordWrapping
        footLabel.maximumNumberOfLines = 2

        stopButton.target = self
        stopButton.action = #selector(stop)
        stopButton.bezelStyle = .rounded
        finderButton.target = self
        finderButton.action = #selector(showFinder)
        finderButton.bezelStyle = .rounded
        finderButton.isHidden = true
        // alleen als de catalogus op Home Assistant staat (die stuurt de melding); standaard uit
        notifyBox.state = .off
        notifyBox.font = .systemFont(ofSize: 12)
        notifyBox.target = self
        notifyBox.action = #selector(notifyChanged)
        notifyBox.isHidden = !HANotify.possible
        notifyBox.toolTip = "Home Assistant stuurt een melding naar de telefoon van \(Prefs.userName ?? "de gebruiker") als het kopiëren klaar is."

        let head = NSStackView(views: [doneIcon, titleLabel, NSView(), percentLabel])
        head.orientation = .horizontal
        doneIcon.isHidden = true
        doneIcon.setContentHuggingPriority(.required, for: .horizontal)
        let fileHead = NSStackView(views: [fileLabel, NSView(), phaseLabel])
        fileHead.orientation = .horizontal
        let sep = NSBox()
        sep.boxType = .separator
        let buttons = NSStackView(views: [footLabel, NSView(), finderButton, stopButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY

        let stack = NSStackView(views: [head, routeLabel, totalBar, stats, sep, fileHead, fileBar, recentLabel, notifyBox, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.setCustomSpacing(4, after: head)
        stack.setCustomSpacing(12, after: routeLabel)
        stack.setCustomSpacing(14, after: totalBar)
        stack.setCustomSpacing(14, after: stats)
        stack.setCustomSpacing(12, after: sep)
        stack.setCustomSpacing(6, after: fileHead)
        stack.setCustomSpacing(10, after: recentLabel)
        stack.setCustomSpacing(12, after: notifyBox)
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 18, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(stack)
        var cons: [NSLayoutConstraint] = [
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor),
            footLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            percentLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
        ]
        for v in [head, routeLabel, totalBar, stats, sep, fileHead, fileBar, recentLabel, buttons] as [NSView] {
            cons.append(v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44))
        }
        NSLayoutConstraint.activate(cons)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        fileLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        win.contentView = root
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            if !self.finished { self.stopped = true }
            self.closeTimer?.invalidate()
            CopyProgressWindow.all.removeAll { $0 === self }
            CopyProgressWindow.push()
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Van waar naar waar, bv. "A056_11168D  →  SSD Edit 1 / 261202_Vestrock"
    func setRoute(_ s: String, to roots: [URL?]) {
        routeLabel.stringValue = s
        disks = roots.map { $0.map { Jobs.volumeName($0) } ?? "@mac" }
        CopyProgressWindow.push()
    }

    func update(_ s: CopyStats) {
        guard !finished else { return }
        totalBar.doubleValue = s.total
        let p = max(0, min(100, Int(s.total * 100)))
        if p != pct { pct = p; CopyProgressWindow.push() }
        percentLabel.stringValue = "\(Int((s.total * 100).rounded(.down)))%"
        fileBar.doubleValue = s.fileFrac
        fileLabel.stringValue = s.file
        phaseLabel.stringValue = s.phase.uppercased()
        statValues[0].stringValue = "\(Jobs.bytes(s.bytesDone)) / \(Jobs.bytes(s.bytesTotal))"
        statValues[1].stringValue = "\(s.filesDone) / \(s.filesTotal)"
        statValues[2].stringValue = s.speed > 0 ? "\(Jobs.bytes(Int64(s.speed)))/s" : "–"
        statValues[3].stringValue = s.left.map { Offload.duration($0) } ?? "berekenen…"
    }

    /// De eerste schijf is klaar, nu de backup (vanaf de eerste kopie). De kaart mag er dan al uit.
    func backupPhase() {
        guard !finished else { return }
        footLabel.stringValue = "De kaart is klaar en mag eruit. Nu de backup, vanaf de eerste kopie, ook gecontroleerd (xxHash64)."
    }

    /// Een bestand is gekopieerd en gecontroleerd.
    func verified(_ name: String, hash: String) {
        guard !finished else { return }
        recent.append("OK  \(hash)  \(name)")
        if recent.count > 3 { recent.removeFirst(recent.count - 3) }
        recentLabel.stringValue = recent.joined(separator: "\n")
    }

    /// Alles is gecontroleerd, de bestanden krijgen nu hun echte plek.
    func placing(_ n: Int, of total: Int) {
        guard !finished else { return }
        phaseLabel.stringValue = "OP HUN PLEK ZETTEN"
        fileLabel.stringValue = "Gecontroleerd. Bestanden op hun plek zetten: \(n) van \(total)"
        fileBar.doubleValue = Double(n) / Double(max(total, 1))
        statValues[2].stringValue = "–"
        statValues[3].stringValue = "bijna klaar"
    }

    /// Het einde: groen met een vinkje, of oranje als niet alles lukte. Ging alles goed, dan sluit het venster na
    /// 15 seconden vanzelf. stay = blijven staan (een kaart, of iets wat je moet lezen).
    func finish(ok: Bool, text: String, folder: String?, stay: Bool = false) {
        finished = true
        self.ok = ok
        if ok { pct = 100 }
        self.folder = folder
        defer { CopyProgressWindow.push() }
        totalBar.doubleValue = 1
        let tint: NSColor = ok ? .systemGreen : .systemOrange
        totalBar.solid = tint
        percentLabel.stringValue = ok ? "100%" : percentLabel.stringValue
        if ok { percentLabel.textColor = tint }
        doneIcon.image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", accessibilityDescription: ok ? "Klaar" : "Let op")?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .semibold))
        doneIcon.contentTintColor = tint
        doneIcon.isHidden = false
        titleLabel.font = .systemFont(ofSize: 19, weight: .bold)
        window?.title = ok ? "Klaar: \(name)" : "Niet alles gelukt: \(name)"
        fileBar.isHidden = true
        phaseLabel.stringValue = ""
        titleLabel.stringValue = ok ? "Klaar: alles gekopieerd en gecontroleerd" : "Klaar, maar niet alles is gelukt"
        titleLabel.textColor = tint
        fileLabel.stringValue = text
        fileLabel.lineBreakMode = .byWordWrapping
        fileLabel.maximumNumberOfLines = 4
        if ok {
            for i in 0...1 { if let all = statValues[i].stringValue.components(separatedBy: " / ").last { statValues[i].stringValue = all } }
        }
        statValues[2].stringValue = "–"
        statNames[3].stringValue = "DUUR"
        statValues[3].stringValue = Offload.duration(Date().timeIntervalSince(started))
        footLabel.stringValue = "De catalogus wordt nu bijgewerkt."
        notifyBox.isEnabled = false
        stopButton.title = "Sluiten"
        stopButton.isEnabled = true
        stopButton.keyEquivalent = "\r"
        finderButton.isHidden = folder == nil
        if ok && !stay { countDown() }
    }

    /// Vanzelf sluiten. Wacht zolang de muis op het venster staat. Is het verborgen, dan blijft het groene rondje in het hoofdvenster staan.
    private func countDown() {
        stopButton.title = "Sluiten (\(closeIn))"
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] t in
            guard let self = self, let w = self.window else { t.invalidate(); return }
            if !w.isVisible || w.frame.contains(NSEvent.mouseLocation) { return }
            self.closeIn -= 1
            if self.closeIn <= 0 { t.invalidate(); w.close(); return }
            self.stopButton.title = "Sluiten (\(self.closeIn))"
        }
        RunLoop.main.add(t, forMode: .common)
        closeTimer = t
    }

    @objc private func notifyChanged() { notifyWanted = notifyBox.state == .on }

    @objc private func stop() {
        if finished { window?.close(); return }
        stopped = true
        stopButton.isEnabled = false
        stopButton.title = "Stoppen…"
    }

    @objc private func showFinder() {
        closeTimer?.invalidate()
        stopButton.title = "Sluiten"
        if let f = folder { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: f) }
    }
}

/// Voortgangsbalk in de kleuren van Free Space (blauw), los van de accentkleur van macOS.
final class FSBar: NSView {
    private let h: CGFloat
    var doubleValue: Double = 0 { didSet { needsDisplay = true } }
    /// Eén kleur in plaats van het blauwe verloop (groen of oranje op het einde).
    var solid: NSColor? { didSet { needsDisplay = true } }

    init(height: CGFloat) {
        h = height
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: height))
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: h) }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        let radius = r.height / 2
        NSColor(white: 1, alpha: 0.10).setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
        let v = max(0, min(1, doubleValue))
        guard v > 0 else { return }
        let w = max(r.height, r.width * CGFloat(v))
        let fill = NSRect(x: r.minX, y: r.minY, width: w, height: r.height)
        let path = NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius)
        if let c = solid { c.setFill(); path.fill(); return }
        let g = NSGradient(starting: NSColor(srgbRed: 0x16 / 255.0, green: 0x36 / 255.0, blue: 0xd8 / 255.0, alpha: 1),
                           ending: NSColor(srgbRed: 0x2e / 255.0, green: 0xcd / 255.0, blue: 0xd8 / 255.0, alpha: 1))
        g?.draw(in: path, angle: 0)
    }
}

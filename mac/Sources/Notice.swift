// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit

/// Eigen meldingen, rechtsboven op het scherm. macOS geeft zijn meldingen alleen aan apps met een handtekening van Apple:
/// Free Space krijgt er geen, en er komt zelfs geen vraag om ze toe te laten (UNErrorDomain 1, nagekeken op macOS 26).
/// Het venstertje pakt de cursor niet af: wat je aan het typen bent, loopt gewoon door.
final class Notice {
    static let shared = Notice()
    private var question: Card?         // blijft staan tot er een antwoord is
    private var info: Card?             // gaat vanzelf weg, een nieuwe vervangt de vorige
    private var infoTimer: Timer?

    /// Gewoon bericht. Kijk je al naar Free Space, dan zie je het daar.
    func tell(_ title: String, _ body: String) {
        info?.orderOut(nil)
        let c = Card(title: title, body: body, buttons: []) { [weak self] _ in
            self?.closeInfo()
            (NSApp.delegate as? AppDelegate)?.showWindow()
        }
        c.onClose = { [weak self] in self?.closeInfo() }
        info = c
        place()
        restartTimer()
    }

    /// Een vraag met Aannemen en Weigeren. `done`: true, false, of nil als je op de melding zelf klikt.
    func ask(_ title: String, _ body: String, done: @escaping (Bool?) -> Void) {
        closeQuestion()
        let c = Card(title: title, body: body, buttons: ["Weigeren", "Aannemen"]) { [weak self] n in
            self?.closeQuestion()
            done(n.map { $0 == 1 })
        }
        question = c
        place()
        NSSound(named: "Glass")?.play()
    }

    func closeQuestion() { question?.orderOut(nil); question = nil; place() }

    private func closeInfo() { infoTimer?.invalidate(); info?.orderOut(nil); info = nil }

    private func restartTimer() {
        infoTimer?.invalidate()
        infoTimer = Timer.scheduledTimer(withTimeInterval: 7, repeats: false) { [weak self] _ in
            guard let self = self, let c = self.info else { return }
            // met de muis erop: laten staan zolang iemand leest
            if c.frame.contains(NSEvent.mouseLocation) { self.restartTimer() } else { self.closeInfo() }
        }
    }

    private func place() {
        guard let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        var top = area.maxY - 12
        for c in [question, info].compactMap({ $0 }) {
            c.setFrameTopLeftPoint(NSPoint(x: area.maxX - c.frame.width - 12, y: top))
            c.orderFrontRegardless()
            top -= c.frame.height + 10
        }
    }

    // MARK: het venstertje

    private final class Card: NSPanel {
        var onClose: (() -> Void)?
        private let pressed: (Int?) -> Void
        private let born = Date()

        init(title: String, body: String, buttons: [String], pressed: @escaping (Int?) -> Void) {
            self.pressed = pressed
            super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: 90), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            isReleasedWhenClosed = false
            level = .statusBar
            collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            hidesOnDeactivate = false
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
            appearance = NSAppearance(named: .darkAqua)
            setAccessibilityLabel(title)

            let back = Back()
            back.wantsLayer = true
            back.layer?.backgroundColor = NSColor(srgbRed: 0.12, green: 0.125, blue: 0.14, alpha: 1).cgColor
            back.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
            back.layer?.borderWidth = 1
            back.layer?.cornerRadius = 14
            back.layer?.masksToBounds = true
            back.clicked = { [weak self] in self?.press(nil) }

            let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 38).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 38).isActive = true
            let t = NSTextField(wrappingLabelWithString: title), b = NSTextField(wrappingLabelWithString: body)
            t.font = .systemFont(ofSize: 13, weight: .semibold)
            b.font = .systemFont(ofSize: 12)
            b.textColor = .secondaryLabelColor
            for (l, lines) in [(t, 2), (b, 4)] {
                l.isSelectable = false
                l.maximumNumberOfLines = lines
                l.cell?.truncatesLastVisibleLine = true
                l.preferredMaxLayoutWidth = 268
                l.widthAnchor.constraint(equalToConstant: 268).isActive = true
            }
            let col = NSStackView(views: [t, b])
            col.orientation = .vertical
            col.alignment = .leading
            col.spacing = 3
            if !buttons.isEmpty {
                let row = NSStackView(views: buttons.enumerated().map { i, name in
                    let x = Press(title: name, target: self, action: #selector(tapped(_:)))
                    x.tag = i
                    x.bezelStyle = .rounded
                    if i == buttons.count - 1 {
                        // zelf gekleurd: macOS maakt een knop grijs in een venster dat niet vooraan staat
                        x.isBordered = false
                        x.wantsLayer = true
                        x.layer?.backgroundColor = NSColor(srgbRed: 0.31, green: 0.76, blue: 0.82, alpha: 1).cgColor
                        x.layer?.cornerRadius = 6
                        x.attributedTitle = NSAttributedString(string: name, attributes: [.foregroundColor: NSColor(white: 0.08, alpha: 1), .font: NSFont.systemFont(ofSize: 13, weight: .medium)])
                        x.widthAnchor.constraint(equalToConstant: 96).isActive = true
                        x.heightAnchor.constraint(equalToConstant: 24).isActive = true
                    }
                    return x
                })
                row.spacing = 8
                col.addArrangedSubview(row)
                col.setCustomSpacing(10, after: b)
            }
            col.translatesAutoresizingMaskIntoConstraints = false
            back.addSubview(icon)
            back.addSubview(col)
            NSLayoutConstraint.activate([icon.leadingAnchor.constraint(equalTo: back.leadingAnchor, constant: 14), icon.topAnchor.constraint(equalTo: back.topAnchor, constant: 14),
                                         col.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12), col.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -28),
                                         col.topAnchor.constraint(equalTo: back.topAnchor, constant: 14), col.bottomAnchor.constraint(equalTo: back.bottomAnchor, constant: -14),
                                         back.heightAnchor.constraint(greaterThanOrEqualToConstant: 66)])
            if buttons.isEmpty {
                let x = Press(title: "", target: self, action: #selector(shut))
                x.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Sluiten")
                x.isBordered = false
                x.contentTintColor = .secondaryLabelColor
                x.translatesAutoresizingMaskIntoConstraints = false
                back.addSubview(x)
                NSLayoutConstraint.activate([x.topAnchor.constraint(equalTo: back.topAnchor, constant: 8), x.trailingAnchor.constraint(equalTo: back.trailingAnchor, constant: -8)])
            }
            contentView = back
            setContentSize(back.fittingSize)
        }

        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        /// Verschijnt het venstertje net onder je muis terwijl je klikt, dan telt die klik niet.
        private func press(_ n: Int?) { if Date().timeIntervalSince(born) > 0.6 { pressed(n) } }
        @objc private func tapped(_ s: NSButton) { press(s.tag) }
        @objc private func shut() { onClose?() }
    }

    private final class Press: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private final class Back: NSView {
        var clicked: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {}
        override func mouseUp(with event: NSEvent) { clicked?() }
    }
}

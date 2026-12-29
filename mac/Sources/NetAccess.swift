// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit
import Network

/// Mag Free Space op het netwerk? Sinds macOS 15 vraagt macOS dat per app, en na een update kan het opnieuw geblokkeerd zijn.
/// Zelf aanzetten kan een app niet. Wel nakijken, uitleggen en de juiste instelling openen.
final class NetAccess {
    static let shared = NetAccess()
    /// "ok", "denied" of "" (nog niet nagekeken). Een nieuwe app die nog geen antwoord kreeg, is ook "denied".
    private(set) var state = ""
    private var timer: Timer?
    private var checking = false
    private var quickUntil = Date.distantPast       // tot dan elke 3 seconden kijken, daarna pas weer als je het venster gebruikt

    static var needed: Bool { ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)) }

    /// Nakijken na het welkomstscherm: eerder zou macOS zijn vraag tonen zonder uitleg erbij.
    func refresh() {
        guard Prefs.welcomed else { return }
        quickUntil = Date().addingTimeInterval(120)
        check()
    }

    /// Kijkt na zonder iets te versturen: een UDP-verbinding openen volstaat om het antwoord van macOS te kennen.
    /// Dit doet macOS ook de vraag stellen, als dat nog niet gebeurd is.
    func check() {
        guard Self.needed else { set("ok"); return }
        guard !checking else { return }
        checking = true
        let c = NWConnection(host: "224.0.0.167", port: 53317, using: .udp)
        var done = false
        let finish = { (r: String?) in
            guard !done else { return }
            done = true
            c.stateUpdateHandler = nil
            c.cancel()
            self.checking = false
            if let r = r { self.set(r) }
        }
        c.stateUpdateHandler = { s in
            switch s {
            case .ready: finish("ok")
            case .waiting, .failed: finish(c.currentPath?.unsatisfiedReason == .localNetworkDenied ? "denied" : nil)   // nil = gewoon geen netwerk
            default: break
            }
        }
        c.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish(nil) }
    }

    private func set(_ s: String) {
        let was = state
        state = s
        if s != was {
            if s == "denied" { appLog("Netwerk: macOS laat Free Space niet toe op het lokale netwerk (of vroeg het nog niet)") }
            if s == "ok" { Prefs.netWarned = 0 }
            if s == "ok" && was == "denied" { appLog("Netwerk: weer toegelaten door macOS"); main?.netBack() }
            push()
        }
        // alleen zolang het geblokkeerd is opnieuw kijken, en alleen als er iemand kijkt
        if s == "denied", timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                // het welkomstscherm wacht op het antwoord; anders niet blijven kijken als iemand het zo wil laten
                guard Date() < self.quickUntil || !Prefs.welcomed else { self.timer?.invalidate(); self.timer = nil; return }
                if self.main?.window?.isVisible == true { self.check() }
            }
        } else if s == "ok" { timer?.invalidate(); timer = nil }
    }

    private var main: MainWindowController? { (NSApp.delegate as? AppDelegate)?.main }

    /// De balk mag niet vervelen: hoogstens één keer per week. Staat er geen catalogus op het netwerk, dan maar één keer;
    /// wie iets wil sturen, ziet het in dat venster.
    private var mayWarn: Bool {
        let last = Prefs.netWarned
        if CatalogStore.shared.catalogs.contains(where: { !$0.isLocalOnly }) { return Date().timeIntervalSince1970 - last > 7 * 86400 }
        return last == 0 && Prefs.receive != "never"
    }
    var pageJS: String { "window.__scNet = {state: '\(state)', warn: \(state == "denied" && Prefs.welcomed && mayWarn)}; if(window.netState) netState();" }
    func push() { main?.runJS(pageJS); main?.updateStatus() }

    func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") { NSWorkspace.shared.open(u) }
    }
}

// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation
import DiskArbitration

/// Free Space mag een schijf nooit bezet houden. Wil iemand een schijf uitwerpen (Finder, Schijfhulpprogramma,
/// Terminal), dan vraagt macOS eerst aan elke app of dat mag. Op dat moment stopt Free Space het inlezen
/// en de miniaturen op die schijf en wacht het even tot alles los is, zodat het uitwerpen lukt.
/// Kopiëren loopt niet via hier: dat venster is zichtbaar en kan je zelf stoppen.
final class EjectGuard {
    static let shared = EjectGuard()
    private let lock = NSLock()
    private var leaving: [String: Date] = [:]   // plaats van de schijf -> wanneer ze uitgeworpen werd
    private var busy: [String: Int] = [:]       // plaats van de schijf -> hoeveel taken er nu op werken
    private var session: DASession?

    func start() {
        guard session == nil, let s = DASessionCreate(kCFAllocatorDefault) else { return }
        session = s
        // ook tijdens een venster dat op antwoord wacht (dat draait in een andere modus)
        DASessionScheduleWithRunLoop(s, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        DARegisterDiskUnmountApprovalCallback(s, nil, { disk, _ in
            EjectGuard.shared.willUnmount(disk)
            return nil      // nooit tegenhouden
        }, nil)
    }

    private static func key(_ url: URL) -> String { url.standardizedFileURL.path }

    /// Moet het werk op deze schijf stoppen? (net gevraagd om uit te werpen)
    func stops(_ volume: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let t = leaving[Self.key(volume)] else { return false }
        return Date().timeIntervalSince(t) < 30
    }

    /// Werk op een schijf: zolang dit loopt, wacht het uitwerpen even tot het gestopt is.
    func hold<T>(_ volume: URL, _ work: () throws -> T) rethrows -> T {
        let k = Self.key(volume)
        lock.lock(); busy[k, default: 0] += 1; lock.unlock()
        defer { lock.lock(); busy[k, default: 1] -= 1; if busy[k] == 0 { busy.removeValue(forKey: k) }; lock.unlock() }
        return try work()
    }

    /// De schijf hangt er weer aan: niets meer tegenhouden.
    func mounted(_ volume: URL) {
        lock.lock(); leaving.removeValue(forKey: Self.key(volume)); lock.unlock()
    }

    private func willUnmount(_ disk: DADisk) {
        guard let d = DADiskCopyDescription(disk) as? [String: Any],
              let url = d[kDADiskDescriptionVolumePathKey as String] as? URL else { return }
        let k = Self.key(url)
        lock.lock()
        leaving[k] = Date()
        let had = busy[k] ?? 0
        lock.unlock()
        guard had > 0 else { return }
        // even wachten tot het werk zijn bestanden loslaat (hoogstens 3 seconden, het uitwerpen mag niet blijven hangen)
        let end = Date().addingTimeInterval(3)
        var left = had
        while Date() < end {
            lock.lock(); left = busy[k] ?? 0; lock.unlock()
            if left == 0 { break }
            usleep(50_000)
        }
        appLog("\(url.lastPathComponent) wordt uitgeworpen: werk op die schijf gestopt" + (left > 0 ? " (nog niet helemaal los na 3 seconden)" : ""))
    }
}

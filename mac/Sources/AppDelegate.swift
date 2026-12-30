// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit
import ServiceManagement

let appVersion = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.1"

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var main: MainWindowController!
    private var statusItem: NSStatusItem?
    private var pendingInvite: String?
    private let catalogMenu = NSMenu(title: "Catalogus")
    /// Echt stoppen (bijwerken, uitloggen, "Helemaal stoppen"). Anders gaat Free Space naar de achtergrond.
    var reallyQuit = false
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMainMenu()
        NSApp.servicesProvider = self
        OwnServer.shared.startAll()
        main = MainWindowController()
        // vanzelf gestart bij het inloggen: rustig op de achtergrond, zonder venster
        let ev = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = ev?.eventID == AEEventID(kAEOpenApplication)
            && ev?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
        if !atLogin { main.showWindow(nil) }
        if let inv = pendingInvite { pendingInvite = nil; main.pendingJoin = inv }
        buildStatusItem()
        if atLogin { appLog("Gestart bij het inloggen, op de achtergrond"); updateDockIcon() } else { NSApp.activate(ignoringOtherApps: true) }
        // ook zonder venster gewoon doorwerken: macOS mag de app niet vertragen of zelf afsluiten
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Schijven en kaarten volgen")
        // de Mac gaat uit of je logt uit: dan nooit tegenhouden
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reallyQuit = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { self?.reallyQuit = false }      // uitloggen toch geannuleerd
        }

        if !LocalServer.pythonWorks() {
            let a = NSAlert()
            a.messageText = "Python ontbreekt"
            a.informativeText = "Om je catalogus ook zonder verbinding te openen heeft de app Python nodig. Installeer de Command Line Tools: open Terminal en typ  xcode-select --install"
            a.runModal()
        }
        NetAccess.markExisting()
        main.connect()
        Share.shared.windowChanged()
        NetAccess.shared.refresh()
        SyncManager.shared.startTimer()
        Jobs.shared.start()
        Updater.shared.start()
        NotificationCenter.default.addObserver(forName: .jobsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateStatusItem()
        }
        // Dock-icoon: alleen zolang er een venster open is
        for n in [NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification, NSWindow.didMiniaturizeNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.updateDockIcon(); Share.shared.windowChanged(); if n == NSWindow.didBecomeKeyNotification { NetAccess.shared.refresh() } }
            }
        }
    }

    /// Met "Dock-icoon alleen met open venster": geen open venster meer = weg uit het Dock en uit Cmd+Tab,
    /// de app blijft gewoon draaien in de menubalk (kaarten, schijven, kopiëren).
    func updateDockIcon() {
        guard Prefs.dockOnlyWithWindow else {
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
            return
        }
        let open = NSApp.windows.contains { w in
            w.isVisible && !w.isMiniaturized && w.styleMask.contains(.titled) && !(w is NSPanel) && w.level == .normal
        } || NSApp.windows.contains { $0.isMiniaturized }
        let want: NSApplication.ActivationPolicy = open ? .regular : .accessory
        if NSApp.activationPolicy() != want { NSApp.setActivationPolicy(want) }
    }

    /// Cmd+Q of Stop in het Dock: het venster gaat dicht, Free Space werkt door in de menubalk
    /// (anders worden schijven en kaarten niet meer ingelezen).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // uitloggen, herstarten of uitzetten geeft een reden mee
        let system = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        if reallyQuit || system { return .terminateNow }
        DispatchQueue.main.async { self.goBackground() }
        return .terminateCancel
    }

    @objc func goBackground() {
        appLog("Venster gesloten, Free Space werkt door op de achtergrond")
        explainBackground()
        main.window?.close()
        updateDockIcon()
    }

    /// Eén keer uitleggen waar Free Space naartoe is.
    private func explainBackground() {
        guard !Prefs.backgroundExplained else { return }
        Prefs.backgroundExplained = true
        let a = NSAlert()
        a.messageText = "Free Space werkt door op de achtergrond"
        a.informativeText = "Zo worden je schijven en kaarten ingelezen, ook zonder venster. Je vindt Free Space bij het schijf-icoontje bovenaan in de menubalk. Daar kan je het ook helemaal stoppen."
        a.addButton(withTitle: "OK")
        var ask = false
        if #available(macOS 13.0, *), SMAppService.mainApp.status != .enabled {
            ask = true
            a.showsSuppressionButton = true
            a.suppressionButton?.title = "Free Space ook starten als ik inlog"
            a.suppressionButton?.state = .on
        }
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
        if ask && a.suppressionButton?.state == .on { toggleLogin() }
    }

    @objc private func quitCompletely() {
        let copying = !Offload.shared.status.isEmpty
        let a = NSAlert()
        a.messageText = copying ? "Er loopt nog een kopie" : "Free Space helemaal stoppen?"
        a.informativeText = (copying ? "Als je nu stopt, is de kopie niet af. " : "")
            + "Schijven en kaarten worden dan niet meer ingelezen tot je Free Space opnieuw opent."
        a.addButton(withTitle: "Op de achtergrond laten")
        a.addButton(withTitle: "Helemaal stoppen")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        appLog("Helemaal gestopt")
        reallyQuit = true
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Rechtermuisknop in Finder > "Stuur met Free Space…" (NSServices in Info.plist).
    @objc func sendFromFinder(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return }
        // nog niet ingesteld: eerst het welkomstscherm afmaken
        guard main != nil, Prefs.welcomed else { if main != nil { showWindow() }; return }
        appLog("Sturen vanuit Finder: \(urls.count)")
        showWindow()
        Share.shared.send(files: urls.map { $0.path })
    }

    /// Uitnodigingslink: freespace://join?url=http://...
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls where u.scheme?.lowercased() == "freespace" {
            let c = URLComponents(url: u, resolvingAgainstBaseURL: false)
            guard let addr = c?.queryItems?.first(where: { $0.name == "url" })?.value, !addr.isEmpty else { continue }
            appLog("Uitnodiging geopend: \(addr)")
            if main == nil { pendingInvite = addr } else { main.showWelcome(join: addr) }
        }
    }

    // MARK: welkomstscherm, team en uitnodigen

    @objc private func teamSettings() {
        if let c = CatalogStore.shared.selected, c.isLocalOnly == false, main.isOnline == false {
            let a = NSAlert()
            a.messageText = "Niet verbonden"
            a.informativeText = "De teaminstellingen staan in de catalogus \(c.name). Verbind eerst, en probeer dan opnieuw."
            a.runModal()
            return
        }
        main.editTeam()
    }

    @objc private func showWelcomeAgain() { main.showWelcome() }

    /// Miniaturen in de kopieën op deze Mac: aan of uit. Uit vraagt of de bestaande weg mogen.
    @objc private func toggleOfflineThumbs() {
        let store = CatalogStore.shared
        let copies = store.catalogs.filter { !$0.isLocalOnly }
        let dirs = copies.map { store.folder(for: $0.id).appendingPathComponent("thumbs") }
        if Prefs.offlineThumbs {
            var bytes: Int64 = 0
            for d in dirs { bytes += AppDelegate.folderSize(d) }
            let a = NSAlert()
            a.messageText = "Miniaturen niet meer op deze Mac bewaren?"
            a.informativeText = "Als je verbonden bent, zie je de miniaturen gewoon via Home Assistant. Zonder verbinding zie je ze dan niet.\n\nNu staan er \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) aan miniaturen op deze Mac. Catalogi die alleen op deze Mac staan, houden hun miniaturen altijd."
            a.addButton(withTitle: "Uitzetten en wissen")
            a.addButton(withTitle: "Alleen uitzetten")
            a.addButton(withTitle: "Annuleren")
            NSApp.activate(ignoringOtherApps: true)
            let r = a.runModal()
            if r == .alertThirdButtonReturn { return }
            Prefs.offlineThumbs = false
            if r == .alertFirstButtonReturn {
                for d in dirs { try? FileManager.default.removeItem(at: d) }
                appLog("Miniaturen op deze Mac gewist (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))")
            }
        } else {
            Prefs.offlineThumbs = true
        }
        appLog("Miniaturen offline bewaren: \(Prefs.offlineThumbs)")
        LocalServer.shared.stop()
        main.reconnect()          // de kopie opnieuw starten met de nieuwe instelling
    }

    static func folderSize(_ url: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in en {
            total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    @objc private func goHome() {
        showWindow()
        main.runJS("if(window.goHome) goHome();")
    }

    /// Alle beelden met een plaats op een kaart, van de catalogus die nu open staat.
    @objc private func showMap(_ sender: NSMenuItem) {
        let m = MapWindowController.shared
        m.onOpen = { [weak self] id in self?.main.openEntry(id) }
        m.show(main.activeURL, only: sender.representedObject as? String)
    }

    @objc private func whereFits() {
        showWindow()
        main.runJS("if(window.goHome){ goHome(); fitDialog('ssd'); }")
    }
    @objc private func checkUpdates() { Updater.shared.menuAction() }

    /// Het logboek openen (handig om door te sturen als er iets misloopt).
    @objc private func showLog() {
        let url = appLogDir.appendingPathComponent("app.log")
        if !FileManager.default.fileExists(atPath: url.path) { appLog("Logboek geopend") }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func inviteColleague() {
        guard let c = CatalogStore.shared.selected else { return }
        if c.isLocalOnly {
            let a = NSAlert()
            a.messageText = "Deze catalogus staat alleen op deze Mac"
            a.informativeText = "Collega's kunnen alleen aansluiten bij een catalogus op Home Assistant of op een server. Kies er een in het menu Catalogus, of zet een team op via Welkomstscherm opnieuw tonen."
            a.runModal()
            return
        }
        guard let base = c.baseURL?.absoluteString else { return }
        var comps = URLComponents()
        comps.scheme = "freespace"
        comps.host = "join"
        comps.queryItems = [URLQueryItem(name: "url", value: base), URLQueryItem(name: "name", value: c.name)]
        let link = comps.url?.absoluteString ?? base
        let text = "Doe mee met \(c.name) in Free Space.\n\n1. Download Free Space: https://github.com/fred-raket/free-space/releases/latest\n2. Klik daarna op deze link: \(link)\n\nWerkt de link niet? Kies in Free Space \"Aansluiten bij een team\" en vul dit adres in: \(base)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let a = NSAlert()
        a.messageText = "Uitnodiging gekopieerd"
        a.informativeText = "Plak ze in een mail of bericht aan je collega. Je collega moet op hetzelfde netwerk zitten als \(c.name).\n\n\(text)"
        a.addButton(withTitle: "OK")
        a.runModal()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationWillTerminate(_ note: Notification) {
        Share.shared.stop()
        LocalServer.shared.stop()
        OwnServer.shared.stopAll()
        ProxyServer.shared.stop()
        if Offload.shared.status.isEmpty { Wrangle.stopDaemon() }
    }

    @objc func showWindow() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        main.showWindow(nil)
        main.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        // bij het openen van het venster: een gevonden update melden als het weer tijd is
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Updater.shared.remindIfDue() }
    }

    // MARK: menubalk bovenaan (icoontje)

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "externaldrive", accessibilityDescription: "Free Space") {
            img.isTemplate = true
            item.button?.image = img
        } else {
            item.button?.title = "SC"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func updateStatusItem() {
        let jobs = Jobs.shared
        let copying = !Offload.shared.status.isEmpty
        let busy = !SyncManager.shared.busy.isEmpty || jobs.running || !jobs.cardStatus.isEmpty || copying
        let name = jobs.running ? "externaldrive.badge.timemachine" : busy ? "arrow.triangle.2.circlepath"
            : jobs.readyToEject.isEmpty ? "externaldrive" : "externaldrive.badge.checkmark"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "Free Space")
            ?? NSImage(systemSymbolName: "externaldrive", accessibilityDescription: "Free Space")
        img?.isTemplate = true
        statusItem?.button?.image = img
        statusItem?.button?.imagePosition = .imageLeading
        if jobs.running, let p = jobs.percent { statusItem?.button?.title = " \(p)%" }
        else if jobs.running { statusItem?.button?.title = " …" }
        else { statusItem?.button?.title = "" }
        if !jobs.running && !jobs.cardStatus.isEmpty { statusItem?.button?.title = " kaart" }
        if copying { statusItem?.button?.title = " kopiëren" }
        statusItem?.button?.toolTip = jobs.status.isEmpty ? (jobs.cardStatus.isEmpty ? "Free Space" : jobs.cardStatus) : jobs.status
    }

    /// Menu's opbouwen op het moment dat ze opengaan, zodat ze altijd kloppen.
    /// "Teaminstellingen" heet "Projectinstellingen" bij een catalogus die alleen op deze Mac staat.
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(teamSettings) {
            item.title = CatalogStore.shared.selected?.isLocalOnly == true ? "Projectinstellingen…" : "Teaminstellingen…"
        }
        if item.action == #selector(checkUpdates) {
            // een gevonden update blijft rustig zichtbaar in het menu, ook als de melding niet getoond wordt
            if let r = Updater.shared.available, Updater.newer(r.version, than: appVersion) {
                item.title = "Bijwerken naar \(r.version)…"
            } else {
                item.title = "Zoeken naar updates…"
            }
        }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === catalogMenu {
            fillCatalogMenu(menu, withShortcuts: true)
            return
        }
        // menubalk-icoontje
        let jobs = Jobs.shared
        menu.addItem(withTitle: "Free Space openen", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Bekijk op kaart…", action: #selector(showMap(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Waar past een project?", action: #selector(whereFits), keyEquivalent: "").target = self
        menu.addItem(.separator())
        for st in [jobs.cardStatus, Offload.shared.status, ThumbJobs.shared.placeStatus] where !st.isEmpty {
            let it = NSMenuItem(title: st, action: nil, keyEquivalent: "")
            it.isEnabled = false
            menu.addItem(it)
        }
        if !Offload.shared.status.isEmpty {
            menu.addItem(withTitle: "Kopiëren stoppen", action: #selector(stopJob), keyEquivalent: "").target = self
            menu.addItem(.separator())
        }
        if jobs.running || !jobs.status.isEmpty {
            let it = NSMenuItem(title: jobs.status.isEmpty ? "Bezig…" : jobs.status, action: nil, keyEquivalent: "")
            it.isEnabled = false
            menu.addItem(it)
            if jobs.running { menu.addItem(withTitle: "Stop", action: #selector(stopJob), keyEquivalent: "").target = self }
            menu.addItem(.separator())
        }
        for name in jobs.readyToEject.keys.sorted() {
            let it = NSMenuItem(title: "\(name) is klaar: uitwerpen", action: #selector(ejectDisk(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = name
            menu.addItem(it)
        }
        if !jobs.readyToEject.isEmpty { menu.addItem(.separator()) }
        let pending = jobs.pendingCount()
        if pending > 0 {
            let it = NSMenuItem(title: "\(pending) \(pending == 1 ? "wijziging wacht" : "wijzigingen wachten") op Home Assistant: nu doorgeven", action: #selector(sendPending), keyEquivalent: "")
            it.target = self
            menu.addItem(it)
            menu.addItem(.separator())
        }
        // aangesloten schijven
        let disks = Jobs.mountedDisks()
        if !disks.isEmpty {
            let head = NSMenuItem(title: "Aangesloten schijven", action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            for u in disks {
                let name = Jobs.volumeName(u)
                let dp = Prefs.disk(name)
                let catName = CatalogStore.shared.catalogs.first { $0.id == dp?.catalogID }?.name
                let tag = dp?.mode == "never" ? "persoonlijk, niet indexeren" : (catName ?? "nog niet gekend")
                let item = NSMenuItem(title: "\(name)  –  \(tag)", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                let cats = CatalogStore.shared.catalogs
                if cats.count > 1 || dp?.catalogID.isEmpty == false {
                    let h = NSMenuItem(title: "Hoort bij", action: nil, keyEquivalent: "")
                    h.isEnabled = false
                    sub.addItem(h)
                    for c in cats {
                        let it = NSMenuItem(title: c.name, action: #selector(setDiskCatalog(_:)), keyEquivalent: "")
                        it.target = self
                        it.representedObject = [name, c.id]
                        it.state = dp?.catalogID == c.id ? .on : .off
                        it.indentationLevel = 1
                        sub.addItem(it)
                    }
                    sub.addItem(.separator())
                }
                let now = NSMenuItem(title: "Nu indexeren", action: #selector(indexDiskNow(_:)), keyEquivalent: "")
                now.target = self
                now.representedObject = u
                sub.addItem(now)
                sub.addItem(.separator())
                let mode = Prefs.disk(name)?.mode ?? "auto"
                for (m, title) in [("auto", "Automatisch indexeren bij insteken"), ("ask", "Eerst vragen"), ("never", "Nooit indexeren")] {
                    let it = NSMenuItem(title: title, action: #selector(setDiskMode(_:)), keyEquivalent: "")
                    it.target = self
                    it.representedObject = [name, m]
                    it.state = mode == m ? .on : .off
                    sub.addItem(it)
                }
                sub.addItem(.separator())
                let tj = ThumbJobs.shared
                if let p = tj.running[name] {
                    let st = NSMenuItem(title: "Miniaturen: \(p)%", action: nil, keyEquivalent: "")
                    st.isEnabled = false
                    sub.addItem(st)
                    let stop = NSMenuItem(title: "Miniaturen stoppen", action: #selector(thumbsStop(_:)), keyEquivalent: "")
                    stop.target = self
                    stop.representedObject = name
                    sub.addItem(stop)
                } else {
                    let go = NSMenuItem(title: "Nu miniaturen maken", action: #selector(thumbsNow(_:)), keyEquivalent: "")
                    go.target = self
                    go.representedObject = name
                    sub.addItem(go)
                }
                let auto = NSMenuItem(title: "Miniaturen maken na het indexeren", action: #selector(thumbsToggle(_:)), keyEquivalent: "")
                auto.target = self
                auto.representedObject = name
                auto.state = Prefs.disk(name)?.thumbs == true ? .on : .off
                sub.addItem(auto)
                item.title = tj.running[name].map { "\(name) · miniaturen \($0)%" } ?? name
                item.submenu = sub
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let cards = Jobs.mountedCards()
        if !cards.isEmpty {
            let head = NSMenuItem(title: "Aangesloten kaarten", action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            for u in cards {
                let it = NSMenuItem(title: "\(Jobs.volumeName(u)): controleren", action: #selector(checkCardNow(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = u
                menu.addItem(it)
            }
            menu.addItem(.separator())
        }
        let ac = NSMenuItem(title: "Kaarten automatisch controleren", action: #selector(toggleCard), keyEquivalent: "")
        ac.target = self
        ac.state = Prefs.autoCard ? .on : .off
        menu.addItem(ac)
        let auto = NSMenuItem(title: "Schijven automatisch indexeren", action: #selector(toggleAuto), keyEquivalent: "")
        auto.target = self
        auto.state = Prefs.autoIndex ? .on : .off
        menu.addItem(auto)
        let ot = NSMenuItem(title: "Miniaturen ook offline bewaren", action: #selector(toggleOfflineThumbs), keyEquivalent: "")
        ot.target = self
        ot.state = Prefs.offlineThumbs ? .on : .off
        ot.toolTip = "Uit: miniaturen van Home Assistant worden niet op deze Mac bewaard. Dat spaart plaats; zonder verbinding zie je dan geen miniaturen."
        menu.addItem(ot)
        let mh = NSMenuItem(title: "MHL-bestand bij elke kopie", action: #selector(toggleMhl), keyEquivalent: "")
        mh.target = self
        mh.state = Prefs.mhlAlways ? .on : .off
        mh.toolTip = "Uit: de controlegetallen staan in de catalogus, er komt niets extra tussen je beelden. Een MHL-rapport maak je dan op vraag, rechts bij een map."
        menu.addItem(mh)
        if Wrangle.tool != nil {
            let wr = NSMenuItem(title: "Kopiëren met Wrangle", action: #selector(toggleWrangle), keyEquivalent: "")
            wr.target = self
            wr.state = Prefs.useWrangle ? .on : .off
            wr.toolTip = "Kopiëren gaat via Wrangle van Joenne Spreuwers: naar de schijf en de backup tegelijk, met een tweede controle van de kaart. Alleen bij een hele kaart zet Wrangle een map ascmhl bij de kaartmap. Uit: Free Space kopieert en controleert zelf."
            menu.addItem(wr)
        }
        let dk = NSMenuItem(title: "Dock-icoon alleen met open venster", action: #selector(toggleDock), keyEquivalent: "")
        dk.target = self
        dk.state = Prefs.dockOnlyWithWindow ? .on : .off
        dk.toolTip = "Sluit je het venster, dan verdwijnt Free Space uit het Dock maar blijft het werken in de menubalk."
        menu.addItem(dk)
        if #available(macOS 13.0, *) {
            let li = NSMenuItem(title: "Openen bij inloggen", action: #selector(toggleLogin), keyEquivalent: "")
            li.target = self
            li.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(li)
        }
        let nt = NSMenuItem(title: Prefs.haNotify == "off" ? "Melding op je telefoon: uit…" : "Melding op je telefoon…", action: #selector(chooseNotify), keyEquivalent: "")
        nt.target = self
        nt.toolTip = "Naar welke telefoon Home Assistant een melding stuurt. Aanzetten doe je per keer met het vinkje in het kopieervenster."
        menu.addItem(nt)
        let daily = NSMenuItem(title: "Mac dagelijks bijwerken", action: #selector(toggleDaily), keyEquivalent: "")
        daily.target = self
        daily.state = Prefs.macDaily ? .on : .off
        menu.addItem(daily)
        menu.addItem(withTitle: "Mac nu bijwerken", action: #selector(macNow), keyEquivalent: "").target = self
        // deze Mac: naam en in welke catalogus ze bijgehouden wordt
        let macItem = NSMenuItem(title: "Deze Mac: \(Prefs.macName ?? "naam nog niet gekozen")", action: nil, keyEquivalent: "")
        let macSub = NSMenu()
        macSub.addItem(withTitle: "Naam kiezen…", action: #selector(chooseMacName), keyEquivalent: "").target = self
        macSub.addItem(.separator())
        let h = NSMenuItem(title: "Bijhouden in catalogus", action: nil, keyEquivalent: "")
        h.isEnabled = false
        macSub.addItem(h)
        for c in CatalogStore.shared.catalogs {
            let it = NSMenuItem(title: c.name, action: #selector(setMacCatalog(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = c.id
            it.state = Prefs.macCatalogID == c.id ? .on : .off
            macSub.addItem(it)
        }
        let off = NSMenuItem(title: "Niet inlezen (alleen live tonen)", action: #selector(setMacCatalog(_:)), keyEquivalent: "")
        off.target = self
        off.representedObject = "off"
        off.state = Prefs.macIndexOff ? .on : .off
        off.toolTip = "Je Mac komt in geen enkele catalogus (bv. niet in die van het team). In Free Space zie je hem toch, live van de schijf."
        macSub.addItem(off)
        macItem.submenu = macSub
        menu.addItem(macItem)
        menu.addItem(withTitle: "Mapstructuren voor projecten…", action: #selector(teamSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        fillCatalogMenu(menu, withShortcuts: false)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Helemaal stoppen…", action: #selector(quitCompletely), keyEquivalent: "").target = self
    }

    private func fillCatalogMenu(_ menu: NSMenu, withShortcuts: Bool) {
        let store = CatalogStore.shared
        for (i, c) in store.catalogs.enumerated() {
            let it = NSMenuItem(title: c.name, action: #selector(selectCatalog(_:)), keyEquivalent: withShortcuts && i < 9 ? String(i + 1) : "")
            it.target = self
            it.representedObject = c.id
            it.state = c.id == store.selectedID ? .on : .off
            let st = SyncManager.shared.status(c)
            if !st.isEmpty { it.toolTip = st }
            menu.addItem(it)
        }
        menu.addItem(.separator())
        if let c = store.selected, !c.isLocalOnly {
            let it = NSMenuItem(title: "\(c.name) zoeken op het netwerk…", action: #selector(MainWindowController.searchAddress), keyEquivalent: "")
            it.target = main
            menu.addItem(it)
        }
        if let c = store.selected, c.keepLocal {
            menu.addItem(withTitle: "\(c.name) nu doorgeven en bijwerken", action: #selector(syncNow), keyEquivalent: withShortcuts ? "s" : "").target = self
        }
        if withShortcuts {
            menu.addItem(withTitle: "Opnieuw verbinden", action: #selector(reconnect), keyEquivalent: "r").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Catalogus toevoegen…", action: #selector(addCatalog), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Huidige catalogus bewerken…", action: #selector(editCatalog), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Huidige catalogus verwijderen…", action: #selector(removeCatalog), keyEquivalent: "").target = self
            menu.addItem(.separator())
            let dm = NSMenuItem(title: "Eigen bestemmingen", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            let show = NSMenuItem(title: "Eigen bestemmingen tonen", action: #selector(toggleDest), keyEquivalent: "")
            show.target = self
            show.state = Prefs.showDest ? .on : .off
            sub.addItem(show)
            sub.addItem(.separator())
            for d in Prefs.dests {
                let cat = store.catalogs.first { $0.id == d.catalogID }?.name ?? "?"
                let it = NSMenuItem(title: "\(d.name) (\(cat)): verwijderen", action: #selector(removeDest(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = d.id
                it.toolTip = d.path
                sub.addItem(it)
            }
            sub.addItem(.separator())
            sub.addItem(withTitle: "Bestemming toevoegen…", action: #selector(addDest), keyEquivalent: "").target = self
            dm.submenu = sub
            menu.addItem(dm)
        }
    }

    @objc private func selectCatalog(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        showWindow()
        main.select(id)
    }

    @objc private func syncNow() { main.syncNow() }
    @objc private func stopJob() { Jobs.shared.cancel() }
    @objc private func sendPending() { Jobs.shared.sendPending() }
    @objc private func macNow() { Jobs.shared.indexMac(manual: true, fromMenu: true) }
    @objc private func toggleAuto() { Prefs.autoIndex.toggle(); DiskWatcher.shared.refresh() }
    @objc private func toggleCard() { Prefs.autoCard.toggle() }
    @objc private func toggleWrangle() { Prefs.useWrangle.toggle() }
    @objc private func toggleDest() { Prefs.showDest.toggle(); main.pushMounted() }
    @objc private func removeDest(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Prefs.dests.removeAll { $0.id == id }
        main.pushMounted()
    }
    /// Eigen bestemming toevoegen: naam + map kiezen. Ze hoort bij de catalogus die nu open staat.
    @objc private func addDest() {
        let a = NSAlert()
        a.messageText = "Eigen bestemming toevoegen"
        a.informativeText = "Bijvoorbeeld Vakantiefoto's. Ze verschijnt alleen bij de catalogus \(CatalogStore.shared.selected?.name ?? ""). Daarna kies je de map."
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.placeholderString = "Naam, bv. Vakantiefoto's"
        a.accessoryView = f
        a.addButton(withTitle: "Map kiezen…")
        a.addButton(withTitle: "Annuleren")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Kies"
        p.message = "Kies de map voor \(name)"
        guard p.runModal() == .OK, let url = p.url else { return }
        Prefs.dests.append(Dest(id: UUID().uuidString, name: name, path: url.path, catalogID: CatalogStore.shared.selectedID))
        main.pushMounted()
    }
    @objc private func checkCardNow(_ sender: NSMenuItem) {
        if let u = sender.representedObject as? URL { Jobs.shared.checkCard(u) }
    }
    @objc private func toggleDaily() { Prefs.macDaily.toggle() }
    @objc private func ejectDisk(_ sender: NSMenuItem) {
        if let n = sender.representedObject as? String { Jobs.shared.eject(n) }
    }
    @objc private func indexDiskNow(_ sender: NSMenuItem) {
        if let u = sender.representedObject as? URL { Jobs.shared.volume(u, manual: true) }
    }
    @objc private func setDiskMode(_ sender: NSMenuItem) {
        guard let a = sender.representedObject as? [String], a.count == 2 else { return }
        let cid = Prefs.disk(a[0])?.catalogID ?? ""          // catalogus nog niet gekend: wordt bij indexeren opgezocht
        Prefs.setDisk(a[0], DiskPref(catalogID: cid, mode: a[1], thumbs: Prefs.disk(a[0])?.thumbs))
        DiskWatcher.shared.refresh()
    }
    /// Kiezen naar welke telefoon Home Assistant een melding stuurt (de notify-diensten van Home Assistant).
    @objc private func chooseNotify() {
        guard let c = CatalogStore.shared.selected, !c.isLocalOnly, let base = c.baseURL else {
            let a = NSAlert(); a.messageText = "Geen Home Assistant"; a.informativeText = "Meldingen gaan via Home Assistant. Kies eerst een catalogus die op Home Assistant staat."; a.runModal()
            return
        }
        DispatchQueue.global().async {
            let r = try? API.get(base, "api/notify_services", timeout: 8)
            DispatchQueue.main.async {
                let list = (r?["services"] as? [String]) ?? []
                guard r?["available"] as? Bool == true, !list.isEmpty else {
                    let a = NSAlert()
                    a.messageText = "Home Assistant kan nog geen meldingen sturen"
                    a.informativeText = r == nil ? "\(c.name) is nu niet bereikbaar." :
                        "Werk de Free Space add-on bij, en installeer de Home Assistant-app op je telefoon (dan verschijnt daar een melding)."
                    a.runModal()
                    return
                }
                // automatisch: de persoon in Home Assistant met dezelfde naam als de gebruiker hier
                let user = Prefs.userName ?? ""
                let persons = (r?["persons"] as? [String: String]) ?? [:]
                let norm = { (x: String) in x.lowercased().filter { $0.isLetter || $0.isNumber } }
                let auto = persons.first { norm($0.key) == norm(user) }
                    ?? persons.first { norm($0.key.split(separator: " ").first.map(String.init) ?? "") == norm(user.split(separator: " ").first.map(String.init) ?? "") }
                let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 26))
                pop.addItem(withTitle: auto != nil ? "Automatisch: \(auto!.key) (\(auto!.value))" : "Automatisch: \(user.isEmpty ? "geen gebruiker gekozen" : user + " niet gevonden in Home Assistant")")
                pop.addItem(withTitle: "Geen melding")
                pop.addItems(withTitles: list)
                switch Prefs.haNotify {
                case "auto": pop.selectItem(at: 0)
                case "off": pop.selectItem(at: 1)
                default: if list.contains(Prefs.haNotify) { pop.selectItem(withTitle: Prefs.haNotify) }
                }
                let a = NSAlert()
                a.messageText = "Melding op je telefoon"
                a.informativeText = "Zet in het kopieervenster het vinkje aan, dan stuurt Home Assistant een melding naar wie het kopiëren gestart heeft als het (met de backup) klaar is. Automatisch = de persoon in Home Assistant met dezelfde naam als de gebruiker in Free Space (\(user.isEmpty ? "nog niet gekozen" : user))."
                a.accessoryView = pop
                a.addButton(withTitle: "Bewaren")
                a.addButton(withTitle: "Annuleren")
                guard a.runModal() == .alertFirstButtonReturn else { return }
                let pick = pop.indexOfSelectedItem == 0 ? "auto" : pop.indexOfSelectedItem == 1 ? "off" : (pop.titleOfSelectedItem ?? "auto")
                Prefs.haNotify = pick
                appLog("Melding op telefoon: \(pick)")
                if pick != "off" { HANotify.send("Free Space", "Meldingen staan aan voor \(user.isEmpty ? (Prefs.macName ?? "deze Mac") : user).") }
            }
        }
    }

    @objc private func toggleDock() {
        Prefs.dockOnlyWithWindow.toggle()
        appLog("Dock-icoon alleen met open venster: \(Prefs.dockOnlyWithWindow)")
        updateDockIcon()
    }

    @objc private func toggleLogin() {
        guard #available(macOS 13.0, *) else { return }
        let s = SMAppService.mainApp
        do {
            if s.status == .enabled { try s.unregister() } else { try s.register() }
            appLog("Openen bij inloggen: \(s.status == .enabled)")
        } catch {
            appLog("Openen bij inloggen lukte niet: \(error.localizedDescription)")
            let a = NSAlert()
            a.messageText = "Openen bij inloggen lukte niet"
            a.informativeText = "Zet Free Space in de map Apps en probeer opnieuw, of voeg het toe via Systeeminstellingen › Algemeen › Inlogonderdelen."
            a.runModal()
        }
    }

    @objc private func toggleMhl() {
        Prefs.mhlAlways.toggle()
        appLog("MHL-bestand bij elke kopie: \(Prefs.mhlAlways)")
        main.pushMounted()          // het vinkje in de kopieervensters begint op deze keuze
    }

    @objc private func setDiskCatalog(_ sender: NSMenuItem) {
        guard let a = sender.representedObject as? [String], a.count == 2 else { return }
        let p = Prefs.disk(a[0])
        Prefs.setDisk(a[0], DiskPref(catalogID: a[1], mode: p?.mode ?? "auto", thumbs: p?.thumbs))
        appLog("Schijf \(a[0]): hoort voortaan bij \(CatalogStore.shared.catalogs.first { $0.id == a[1] }?.name ?? a[1])")
        DiskWatcher.shared.refresh()
    }
    @objc private func setMacCatalog(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { Prefs.macCatalogID = id }
        appLog("Deze Mac bijhouden in: \(Prefs.macCatalogID ?? "?")")
        main.pushMounted()
    }

    /// Naam van deze Mac kiezen uit de Macs die al in de catalogus staan (zo komt dezelfde Mac er niet twee keer in).
    @objc private func chooseMacName() {
        var names: [String] = []
        let id = Prefs.macCatalogID ?? CatalogStore.shared.selectedID
        if let c = CatalogStore.shared.catalogs.first(where: { $0.id == id }) {
            let base = c.baseURL.flatMap { API.reachable($0) ? $0 : nil } ?? LocalServer.shared.url(for: c.id)
            if let b = base, let r = try? API.get(b, "api/disks"), let list = r["list"] as? [[String: Any]] {
                names = list.filter { ($0["kind"] as? String) == "intern" }.compactMap { $0["name"] as? String }
            }
        }
        let other = "Andere naam…"
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false)
        pop.addItems(withTitles: names + [other])
        if let cur = Prefs.macName, let i = names.firstIndex(of: cur) { pop.selectItem(at: i) }
        let a = NSAlert()
        a.messageText = "Naam van deze Mac"
        a.informativeText = names.isEmpty ? "Er staat nog geen Mac in de catalogus. Kies een naam." :
            "Kies de naam waarmee deze Mac al in de catalogus staat, zodat ze er niet twee keer in komt."
        a.accessoryView = pop
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annuleren")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var name = pop.titleOfSelectedItem ?? ""
        if name == other || names.isEmpty {
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            f.stringValue = Prefs.macName ?? Host.current().localizedName ?? ""
            let b = NSAlert()
            b.messageText = "Nieuwe naam voor deze Mac"
            b.accessoryView = f
            b.addButton(withTitle: "OK")
            b.addButton(withTitle: "Annuleren")
            guard b.runModal() == .alertFirstButtonReturn else { return }
            name = f.stringValue.trimmingCharacters(in: .whitespaces)
        }
        if !name.isEmpty { Prefs.macName = name; main.pushMounted() }
    }

    /// Mappen die in een nieuw project gemaakt worden, per soort.
    @objc private func editTemplates() {
        let t = Prefs.templates
        func field(_ s: String, _ w: CGFloat) -> NSTextField {
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: w, height: 24))
            f.stringValue = s
            return f
        }
        let vf = field((t["video"]?.folders ?? []).joined(separator: ", "), 380), vm = field(t["video"]?.media ?? "", 380)
        let ff = field((t["foto"]?.folders ?? []).joined(separator: ", "), 380), fm = field(t["foto"]?.media ?? "", 380)
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Video: mappen"), vf],
                                      [NSTextField(labelWithString: "Video: bestanden in"), vm],
                                      [NSTextField(labelWithString: "Foto: mappen"), ff],
                                      [NSTextField(labelWithString: "Foto: bestanden in"), fm]])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.frame = NSRect(x: 0, y: 0, width: 540, height: 130)
        let a = NSAlert()
        a.messageText = "Mapstructuren voor projecten"
        a.informativeText = "Mappen gescheiden door komma's. Een submap maak je met een schuine streep, bv. 02_MEDIA/VIDEO. Bij \"bestanden in\" staat de map waar de bestanden van de kaart in komen; leeg = bovenaan in het project. Bij Los worden geen mappen gemaakt."
        a.accessoryView = grid
        a.addButton(withTitle: "Bewaren")
        a.addButton(withTitle: "Annuleren")
        a.addButton(withTitle: "Standaard terugzetten")
        NSApp.activate(ignoringOtherApps: true)
        let r = a.runModal()
        let split = { (s: String) in s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        if r == .alertFirstButtonReturn {
            Prefs.setTemplate("video", folders: split(vf.stringValue), media: vm.stringValue.trimmingCharacters(in: .whitespaces))
            Prefs.setTemplate("foto", folders: split(ff.stringValue), media: fm.stringValue.trimmingCharacters(in: .whitespaces))
        } else if r == .alertThirdButtonReturn {
            Prefs.setTemplate("video", folders: nil, media: "")
            Prefs.setTemplate("foto", folders: nil, media: "")
        } else { return }
        // ook voor het team, als de geopende catalogus teaminstellingen heeft
        let now = Prefs.templates
        let video: [String: Any] = ["folders": now["video"]?.folders ?? [], "media": now["video"]?.media ?? ""]
        let foto: [String: Any] = ["folders": now["foto"]?.folders ?? [], "media": now["foto"]?.media ?? ""]
        let tpl: [String: Any] = ["video": video, "foto": foto]
        if let d = try? JSONSerialization.data(withJSONObject: tpl), let js = String(data: d, encoding: .utf8) {
            main.runJS("if(typeof S !== 'undefined' && S.team && S.team.configured) api('/api/team', {settings: {templates: \(js)}, by: localStorage.getItem('user') || ''}).then(t => { S.team = t; });")
        }
    }

    @objc private func thumbsNow(_ sender: NSMenuItem) {
        if let n = sender.representedObject as? String { ThumbJobs.shared.start(n) }
    }
    @objc private func thumbsStop(_ sender: NSMenuItem) {
        if let n = sender.representedObject as? String { ThumbJobs.shared.stop(n) }
    }
    @objc private func thumbsToggle(_ sender: NSMenuItem) {
        guard let n = sender.representedObject as? String else { return }
        var p = Prefs.disk(n) ?? DiskPref(catalogID: "", mode: "auto")
        p.thumbs = !(p.thumbs ?? false)
        Prefs.setDisk(n, p)
    }
    @objc private func reconnect() { main.reconnect() }
    @objc private func focusSearch() { main.focusSearch() }

    // MARK: catalogi beheren

    @objc private func addCatalog() {
        let store = CatalogStore.shared
        let q = NSAlert()
        q.messageText = "Catalogus toevoegen"
        q.informativeText = "Waar komt de catalogus te staan?\n\nOp deze Mac: alleen voor jou, er is geen Home Assistant of server nodig.\nOp een server of Home Assistant: om samen te gebruiken, ook vanaf andere computers."
        q.addButton(withTitle: "Op deze Mac")
        q.addButton(withTitle: "Op een server of Home Assistant")
        q.addButton(withTitle: "Annuleren")
        NSApp.activate(ignoringOtherApps: true)
        let r = q.runModal()
        if r == .alertThirdButtonReturn { return }
        if r == .alertFirstButtonReturn {
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            f.placeholderString = "bv. Mijn schijven"
            let a = NSAlert()
            a.messageText = "Naam van de catalogus"
            a.accessoryView = f
            a.addButton(withTitle: "Maken")
            a.addButton(withTitle: "Annuleren")
            a.window.initialFirstResponder = f
            guard a.runModal() == .alertFirstButtonReturn else { return }
            let name = f.stringValue.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return }
            let c = Catalog(id: UUID().uuidString, name: name, url: "", keepLocal: false, localPort: store.newPort(), localOnly: true)
            store.update(c)
            main.select(c.id)
            if Prefs.macCatalogID == nil { Prefs.macCatalogID = c.id }
            return
        }
        let c = Catalog(id: UUID().uuidString, name: "", url: "http://", keepLocal: false, localPort: store.newPort())
        if let edited = CatalogEditor.run(c, title: "Catalogus toevoegen") {
            store.update(edited)
            main.select(edited.id)
            if edited.keepLocal { SyncManager.shared.sync(edited) }
        }
    }

    @objc private func editCatalog() {
        let store = CatalogStore.shared
        if let c = store.selected, c.isLocalOnly {
            // alleen de naam kan wijzigen
            let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
            f.stringValue = c.name
            let a = NSAlert()
            a.messageText = "\(c.name) bewerken"
            a.informativeText = "Deze catalogus staat alleen op deze Mac."
            a.accessoryView = f
            a.addButton(withTitle: "Bewaren")
            a.addButton(withTitle: "Annuleren")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            var e = c
            e.name = f.stringValue.trimmingCharacters(in: .whitespaces)
            if !e.name.isEmpty { store.update(e); main.select(e.id) }
            return
        }
        guard let c = store.selected, let edited = CatalogEditor.run(c, title: "\(c.name) bewerken") else { return }
        if !edited.keepLocal && c.keepLocal {
            // kopie niet meer bewaren: weghalen van deze Mac
            LocalServer.shared.stop()
            try? FileManager.default.removeItem(at: store.folder(for: c.id))
            store.setEtag(c.id, nil)
        }
        store.update(edited)
        if edited.name != c.name { NetFinder.pushName(edited) }      // collega's zien dezelfde naam
        main.rebuildPopup()
        main.connect()
        if edited.keepLocal { SyncManager.shared.sync(edited) }
    }

    @objc private func removeCatalog() {
        let store = CatalogStore.shared
        guard let c = store.selected else { return }
        let a = NSAlert()
        a.messageText = "\(c.name) verwijderen uit de app?"
        a.informativeText = c.isLocalOnly
            ? "Deze catalogus staat alleen op deze Mac. Alles wat erin staat wordt definitief gewist. Je schijven zelf blijven onaangeroerd."
            : "De catalogus op Home Assistant blijft gewoon bestaan. Alleen de verbinding en de kopie op deze Mac worden weggehaald."
        a.addButton(withTitle: "Verwijderen")
        a.addButton(withTitle: "Annuleren")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        LocalServer.shared.stop()
        OwnServer.shared.stop(c.id)
        let n = Prefs.forgetDisks(ofCatalog: c.id)
        appLog("Catalogus \(c.name) verwijderd, \(n) schijfinstelling(en) opgeruimd")
        store.remove(id: c.id)
        main.rebuildPopup()
        main.connect()
    }

    // MARK: menu bovenaan het scherm

    private func buildMainMenu() {
        let bar = NSMenu()
        func sub(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            item.submenu = m
            bar.addItem(item)
            return m
        }
        let app = sub("Free Space")
        app.addItem(withTitle: "Over Free Space", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Teaminstellingen…", action: #selector(teamSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Collega uitnodigen…", action: #selector(inviteColleague), keyEquivalent: "").target = self
        app.addItem(withTitle: "Welkomstscherm opnieuw tonen", action: #selector(showWelcomeAgain), keyEquivalent: "").target = self
        app.addItem(withTitle: "Zoeken naar updates…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        app.addItem(withTitle: "Logboek tonen", action: #selector(showLog), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Verberg Free Space", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
        app.addItem(withTitle: "Sluiten en doorwerken op de achtergrond", action: #selector(goBackground), keyEquivalent: "q").target = self

        let edit = sub("Wijzig")
        edit.addItem(withTitle: "Herstel", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Opnieuw", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Knip", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Kopieer", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Plak", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Selecteer alles", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Zoeken", action: #selector(focusSearch), keyEquivalent: "f").target = self

        let cat = NSMenuItem(title: "Catalogus", action: nil, keyEquivalent: "")
        catalogMenu.delegate = self
        cat.submenu = catalogMenu
        bar.addItem(cat)

        let kaart = sub("Kaart")
        for (i, (t, k)) in MapWindowController.kinds.enumerated() {
            let it = NSMenuItem(title: i == 0 ? "Bekijk op kaart…" : "Alleen \(t.lowercased())…", action: #selector(showMap(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = k
            kaart.addItem(it)
            if i == 0 { kaart.addItem(.separator()) }
        }

        let win = sub("Venster")
        win.addItem(withTitle: "Minimaliseer", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        win.addItem(withTitle: "Free Space", action: #selector(showWindow), keyEquivalent: "0").target = self
        win.addItem(.separator())
        win.addItem(withTitle: "Startpagina", action: #selector(goHome), keyEquivalent: "H").target = self
        win.addItem(withTitle: "Waar past een project?", action: #selector(whereFits), keyEquivalent: "").target = self
        NSApp.windowsMenu = win

        NSApp.mainMenu = bar
    }
}

/// Klein venstertje om een catalogus toe te voegen of te bewerken.
enum CatalogEditor {
    static func run(_ c: Catalog, title: String) -> Catalog? {
        let name = NSTextField(string: c.name)
        name.placeholderString = "bv. Thuis"
        let url = NSTextField(string: c.url)
        url.placeholderString = "http://192.168.1.200:8099"
        let keep = NSButton(checkboxWithTitle: "Op deze Mac werken, ook zonder verbinding (wijzigingen worden later doorgegeven)", target: nil, action: nil)
        keep.state = c.keepLocal ? .on : .off
        for f in [name, url] { f.frame.size.width = 340 }
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Naam"), name],
            [NSTextField(labelWithString: "Adres"), url],
            [NSGridCell.emptyContentView, keep],
        ])
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.frame = NSRect(x: 0, y: 0, width: 470, height: 90)
        name.widthAnchor.constraint(equalToConstant: 340).isActive = true

        let a = NSAlert()
        a.messageText = title
        a.informativeText = "Het adres is dat van de add-on op Home Assistant, met poort 8099."
        a.accessoryView = grid
        a.addButton(withTitle: "Bewaren")
        a.addButton(withTitle: "Annuleren")
        a.window.initialFirstResponder = name
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        var out = c
        out.name = name.stringValue.trimmingCharacters(in: .whitespaces)
        out.url = url.stringValue.trimmingCharacters(in: .whitespaces)
        out.keepLocal = keep.state == .on
        if out.name.isEmpty || out.baseURL == nil { return nil }
        return out
    }
}

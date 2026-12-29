// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import AppKit
import WebKit

/// Het venster: bovenaan een balk met de catalogus-keuze en de status, daaronder de catalogus zelf.
final class MainWindowController: NSWindowController, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let web: WKWebView
    private let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let bar = NSView()
    private let status = NSTextField(labelWithString: "")
    private let syncButton = NSButton(title: "Nu doorgeven", target: nil, action: nil)
    private let reloadButton = NSButton(title: "Opnieuw verbinden", target: nil, action: nil)
    private var mode: Mode = .none
    /// Waar de catalogus nu vandaan komt: Home Assistant of de kopie op deze Mac.
    private(set) var activeURL: URL?
    /// In de catalogus die nu open staat mag geschreven worden (Home Assistant zelf, of de werkkopie op deze Mac).
    var isOnline: Bool { mode == .online || mode == .local }
    private var pendingCardJS: String?
    /// Adres uit een uitnodigingslink, voor het welkomstscherm.
    var pendingJoin: String?
    private var probeTimer: Timer?
    /// Is Home Assistant van de geopende catalogus nu bereikbaar? (nil: nog niet gekeken)
    private var haUp: Bool? = nil

    enum Mode { case none, connecting, online, local, unreachable }
    static let liveThumbs = LiveThumbHandler()

    init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let ucc = WKUserContentController()
        // Groen bolletje bij schijven die aan deze Mac hangen (de pagina zelf weet dat niet).
        let js = """
        (function(){
          window.__scMounted = window.__scMounted || [];
          function apply(){
            document.querySelectorAll('.disk').forEach(function(el){
              var nm = el.querySelector('.nm'), dot = el.querySelector('.dot');
              if(!nm || !dot) return;
              var on = window.__scMounted.indexOf(nm.textContent) >= 0 || el.dataset.other === '1';
              if(on !== dot.classList.contains('on')) dot.classList.toggle('on', on);
              dot.title = on ? 'Aangesloten aan deze Mac' : '';
            });
          }
          window.__scApply = apply;
          new MutationObserver(function(){ apply(); }).observe(document.documentElement, {childList: true, subtree: true});
          apply();
        })();
        """
        ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        cfg.userContentController = ucc
        cfg.setURLSchemeHandler(MainWindowController.liveThumbs, forURLScheme: "fsthumb")   // beeldjes live van het bestand
        web = DropWebView(frame: .zero, configuration: cfg)
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Schijfcatalogus-app/\(appVersion)"
        if #available(macOS 13.3, *) { web.isInspectable = true }

        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.title = "Free Space"
        win.minSize = NSSize(width: 760, height: 480)
        win.setFrameAutosaveName("Hoofdvenster")
        if win.frame.origin == .zero { win.center() }
        super.init(window: win)
        ucc.add(self, name: "app")
        web.navigationDelegate = self
        web.uiDelegate = self
        buildLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(syncChanged(_:)), name: .syncChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(jobsChanged), name: .jobsChanged, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(volumesChanged(_:)), name: NSWorkspace.didMountNotification, object: nil)
        ws.addObserver(self, selector: #selector(volumesChanged(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: opbouw

    /// Achtergrond van de catalogus (huisstijl): de balk bovenaan en het venster in dezelfde kleur.
    /// Bij een eigen achtergrond krijgt de balk de kleur van de pagina, anders zijn eigen donkere kleur.
    func setTheme(_ hex: String, light: Bool) {
        guard let win = window else { return }
        var color = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.10, alpha: 1)
        if hex.count == 7, hex.hasPrefix("#"), let v = Int(hex.dropFirst(), radix: 16), hex.uppercased() != "#161618" {
            color = NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
        bar.layer?.backgroundColor = color.cgColor
        win.backgroundColor = color
        win.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    }

    private func buildLayout() {
        guard let win = window else { return }
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        let root = NSView()
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.10, alpha: 1).cgColor

        popup.target = self
        popup.action = #selector(popupChanged)
        popup.controlSize = .regular
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.lineBreakMode = .byTruncatingTail
        syncButton.target = self
        syncButton.action = #selector(syncNow)
        syncButton.bezelStyle = .rounded
        reloadButton.target = self
        reloadButton.action = #selector(reconnect)
        reloadButton.bezelStyle = .rounded

        let stack = NSStackView(views: [popup, status, NSView(), syncButton, reloadButton])
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 86, bottom: 0, right: 12)   // ruimte voor de vensterknoppen
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.views[2].setContentHuggingPriority(.defaultLow, for: .horizontal)
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.addSubview(stack)

        bar.translatesAutoresizingMaskIntoConstraints = false
        web.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(bar)
        root.addSubview(web)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: root.topAnchor),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 40),
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            web.topAnchor.constraint(equalTo: bar.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        win.contentView = root
        win.backgroundColor = NSColor(calibratedRed: 0.07, green: 0.08, blue: 0.10, alpha: 1)
        win.appearance = NSAppearance(named: .darkAqua)
        rebuildPopup()
    }

    func rebuildPopup() {
        let store = CatalogStore.shared
        popup.removeAllItems()
        for c in store.catalogs {
            popup.addItem(withTitle: c.name)
            popup.lastItem?.representedObject = c.id
        }
        if let i = store.catalogs.firstIndex(where: { $0.id == store.selectedID }) { popup.selectItem(at: i) }
        updateStatus()
    }

    // MARK: verbinden

    @objc private func popupChanged() {
        guard let id = popup.selectedItem?.representedObject as? String else { return }
        select(id)
    }

    func select(_ id: String) {
        CatalogStore.shared.selectedID = id
        rebuildPopup()
        connect()
    }

    @objc func reconnect() { connect() }

    /// Eigen wijzigingen doorgeven en daarna de nieuwste catalogus ophalen.
    @objc func syncNow() {
        guard let c = CatalogStore.shared.selected else { return }
        if Jobs.shared.pendingCount(c) > 0 { Jobs.shared.sendPending() } else { SyncManager.shared.sync(c, force: false) }
    }

    /// Catalogus met "op deze Mac werken": altijd de werkkopie op deze Mac openen.
    /// Anders (of als er nog geen kopie is): Home Assistant zelf.
    func connect() {
        guard let c = CatalogStore.shared.selected, let base = c.baseURL else { return showMessage("Geen catalogus", "Voeg een catalogus toe via het menu Catalogus.") }
        haUp = nil
        if c.isLocalOnly {
            // catalogus die alleen op deze Mac bestaat: eigen server, geen Home Assistant
            LocalServer.shared.stop()
            ProxyServer.shared.stop()
            mode = .connecting
            updateStatus()
            OwnServer.shared.ensure(c) { [weak self] u in
                guard let self = self, CatalogStore.shared.selectedID == c.id else { return }
                if let u = u {
                    self.mode = .online
                    self.haUp = true
                    self.activeURL = u
                    self.web.load(URLRequest(url: u))
                } else {
                    self.mode = .unreachable
                    self.showMessage("Catalogus start niet", "De catalogus op deze Mac kon niet starten. Kijk in eigen-server.log in de map van de catalogus.")
                }
                self.updateStatus()
            }
            return
        }
        startProbing()
        if c.keepLocal && CatalogStore.shared.hasLocalCopy(c.id) {
            openLocalCopy(c)
            probe()
            return
        }
        LocalServer.shared.stop()
        if ProxyServer.shared.runningID != c.id { ProxyServer.shared.stop() }
        mode = .connecting
        updateStatus()
        var req = URLRequest(url: base.appendingPathComponent("api/status"))
        req.timeoutInterval = 3
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async {
                guard let self = self, CatalogStore.shared.selectedID == c.id else { return }
                self.haUp = ok
                if ok {
                    self.mode = .online
                    NetFinder.remember(c)                               // om hem terug te vinden als het adres verandert
                    if c.keepLocal { SyncManager.shared.sync(c) }      // eerste kopie maken; daarna verder op de Mac
                    // de pagina uit de app zelf tonen; /api gaat door naar Home Assistant
                    ProxyServer.shared.start(c) { [weak self] u in
                        guard let self = self, CatalogStore.shared.selectedID == c.id, self.mode == .online else { return }
                        let target = u ?? base
                        if u == nil { appLog("\(c.name): eigen pagina start niet, pagina van Home Assistant gebruikt") }
                        self.activeURL = target
                        self.web.load(URLRequest(url: target))
                    }
                } else {
                    self.mode = .unreachable
                    self.activeURL = nil
                    self.showMessage("\(c.name) is niet bereikbaar",
                                     (c.keepLocal ? "Home Assistant (\(c.url)) antwoordt niet, en er staat nog geen kopie op deze Mac. Die wordt gemaakt zodra je verbonden bent."
                                                  : "Home Assistant (\(c.url)) antwoordt niet. Zit je op het juiste netwerk? Deze catalogus wordt niet op deze Mac bewaard.")
                                     + "\n\nKreeg Home Assistant misschien een ander adres? Dan kan de app het zoeken.",
                                     search: true)
                }
                self.updateStatus()
            }
        }.resume()
    }

    private func openLocalCopy(_ c: Catalog) {
        ProxyServer.shared.stop()
        mode = .connecting
        updateStatus()
        LocalServer.shared.ensure(c) { [weak self] url in
            guard let self = self, CatalogStore.shared.selectedID == c.id else { return }
            if let url = url {
                self.mode = .local
                self.activeURL = url
                self.web.load(URLRequest(url: url))
            } else {
                self.mode = .unreachable
                self.showMessage("Kopie kan niet geopend worden", "De werkkopie op deze Mac start niet op. Kijk in server.log in de map van de catalogus.")
            }
            self.updateStatus()
        }
    }

    /// Elke minuut kijken of Home Assistant bereikbaar is. Komt hij terug (bv. je komt thuis),
    /// dan worden de eigen wijzigingen doorgegeven en daarna de nieuwste catalogus opgehaald.
    private func startProbing() {
        guard probeTimer == nil else { return }
        probeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.probe() }
    }

    /// macOS laat het netwerk weer toe: niet wachten op de volgende minuut.
    func netBack() { probe() }

    private func probe() {
        guard let c = CatalogStore.shared.selected, let base = c.baseURL else { return }
        var req = URLRequest(url: base.appendingPathComponent("api/status"))
        req.timeoutInterval = 3
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async {
                guard let self = self, CatalogStore.shared.selectedID == c.id else { return }
                let was = self.haUp
                self.haUp = ok
                if ok {
                    if was != true { NetFinder.remember(c) }
                    if self.mode == .unreachable { self.connect(); return }
                    if c.keepLocal && was != true {
                        appLog("\(c.name): Home Assistant bereikbaar, wijzigingen doorgeven en catalogus ophalen")
                        if Jobs.shared.pendingCount(c) > 0 { Jobs.shared.sendPending() } else { SyncManager.shared.sync(c) }
                    } else if c.keepLocal && Jobs.shared.pendingCount(c) > 0 {
                        Jobs.shared.sendPending()
                    }
                }
                self.updateStatus()
            }
        }.resume()
    }

    @objc private func jobsChanged() {
        updateStatus()
        // schijven aan andere Macs: zijbalk bijwerken als dat veranderde
        if mode == .online || mode == .local, let d = try? JSONSerialization.data(withJSONObject: Jobs.shared.othersOnline),
           let o = String(data: d, encoding: .utf8), o != lastOthers {
            lastOthers = o
            web.evaluateJavaScript("window.__scOthers = \(o); if(window.loadDisks) loadDisks();", completionHandler: nil)
        }
        // wat er bezig is naar de pagina (alleen als er iets veranderde)
        if mode == .online || mode == .local {
            let j = Welcome.json(Jobs.shared.pageState())
            if j != lastJob {
                lastJob = j
                web.evaluateJavaScript("window.__scJob = \(j); if(window.jobState) jobState();", completionHandler: nil)
            }
        }
        // voortgang van de miniaturen naar de pagina (alleen als er iets veranderde)
        guard mode == .online || mode == .local,
              let d = try? JSONSerialization.data(withJSONObject: ThumbJobs.shared.pageState()),
              let s = String(data: d, encoding: .utf8), s != lastThumbs else { return }
        lastThumbs = s
        web.evaluateJavaScript("window.__scThumbs = \(s); if(window.thumbState) thumbState();", completionHandler: nil)
    }
    private var lastThumbs = "{}"
    private var lastJob = "{}"
    /// Vrije plaats zoals laatst aan de pagina doorgegeven (naam -> bytes), om veranderingen op te merken.
    private var lastFree: [String: Int64] = [:]
    private var freeTimer: Timer?
    private var lastOthers = "{}"

    /// Knop "Schijf indexeren" in de pagina: een aangesloten schijf kiezen en die inlezen.
    func pickAndIndex() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.directoryURL = URL(fileURLWithPath: "/Volumes")
        p.message = "Kies de schijf die je wil indexeren (de schijf zelf, niet een map erin)"
        p.prompt = "Indexeren"
        guard let w = window else { return }
        p.beginSheetModal(for: w) { r in
            guard r == .OK, let u = p.url else { return }
            let comps = u.standardizedFileURL.pathComponents      // ["/", "Volumes", "NAAM", ...]
            if comps.count >= 3 && comps[1] == "Volumes" {
                Jobs.shared.volume(URL(fileURLWithPath: "/Volumes/" + comps[2]), manual: true)
            } else {
                let a = NSAlert()
                a.messageText = "Dat is geen externe schijf"
                a.informativeText = "Kies een schijf onder Locaties. Je Mac zelf wordt bijgewerkt via het menu: Mac nu bijwerken."
                a.runModal()
            }
        }
    }

    @objc private func syncChanged(_ n: Notification) {
        if let s = n.object as? String, s.hasPrefix("restart:") {
            let id = String(s.dropFirst(8))
            if id == CatalogStore.shared.selectedID, let c = CatalogStore.shared.selected {
                if mode == .local {
                    // nieuwe catalogus van Home Assistant: werkkopie herstarten, de pagina blijft staan
                    LocalServer.shared.ensure(c) { [weak self] _ in
                        self?.web.evaluateJavaScript("if(window.loadDisks) loadDisks();", completionHandler: nil)
                    }
                } else if mode == .online && c.keepLocal {
                    openLocalCopy(c)          // de eerste kopie is er: vanaf nu op deze Mac werken
                }
            }
        } else if mode == .online, let c = CatalogStore.shared.selected, c.keepLocal, CatalogStore.shared.hasLocalCopy(c.id) {
            openLocalCopy(c)
        }
        updateStatus()
    }

    func updateStatus() {
        guard let c = CatalogStore.shared.selected else { status.stringValue = ""; return }
        let copy: String = SyncManager.shared.status(c)
        let extra: String = copy.isEmpty ? "" : " · \(copy)"
        let pending = Jobs.shared.pendingCount(c)
        let wait = pending == 0 ? "" : " · \(pending) \(pending == 1 ? "wijziging wacht" : "wijzigingen wachten") om door te geven"
        var s: String
        switch mode {
        case .none, .connecting: s = "\(c.name) · verbinden…"
        case .online: s = c.isLocalOnly ? "\(c.name) · alleen op deze Mac" : "\(c.name) · verbonden met Home Assistant\(extra)"
        case .local:
            let net = haUp == true ? "verbonden met Home Assistant" : haUp == false ? (NetAccess.shared.state == "denied" ? "netwerk geblokkeerd door macOS" : "Home Assistant niet bereikbaar") : "verbinding nakijken…"
            s = "\(c.name) · op deze Mac · \(net)\(wait)\(pending == 0 ? extra : "")"
        case .unreachable: s = "\(c.name) · niet bereikbaar"
        }
        reloadButton.title = "Opnieuw verbinden"
        reloadButton.isHidden = mode == .local
        status.stringValue = s
        syncButton.title = pending > 0 ? "Nu doorgeven" : "Bijwerken"
        syncButton.isHidden = !(c.keepLocal && mode == .local && haUp == true)
        syncButton.isEnabled = !SyncManager.shared.busy.contains(c.id) && !Jobs.shared.sending
        window?.title = "Free Space · \(c.name)"
        (NSApp.delegate as? AppDelegate)?.updateStatusItem()
    }

    private func showMessage(_ title: String, _ text: String, search: Bool = false) {
        func esc(_ t: String) -> String {
            let a: String = t.replacingOccurrences(of: "&", with: "&amp;")
            return a.replacingOccurrences(of: "<", with: "&lt;")
        }
        let html = """
        <html><head><meta charset="utf-8"><style>
        body{background:#0f1115;color:#e6e8eb;font:14px -apple-system,system-ui;display:flex;align-items:center;justify-content:center;height:100vh;margin:0}
        .b{max-width:520px;padding:28px;border:1px solid #2a2f37;border-radius:12px;background:#161a20}
        h2{margin:0 0 10px;font-size:18px} p{color:#9aa3ad;line-height:1.5;white-space:pre-wrap}
        button{background:#2ECDD8;color:#062a2e;border:0;border-radius:8px;padding:9px 16px;font-weight:600;cursor:pointer;margin:8px 8px 0 0}
        button.s{background:#2a2f37;color:#e6e8eb}
        </style></head><body><div class="b"><h2>\(esc(title))</h2><p>\(esc(text))</p>
        <button onclick="window.webkit.messageHandlers.app.postMessage('retry')">Opnieuw proberen</button>\(search ? "<button class=\"s\" onclick=\"window.webkit.messageHandlers.app.postMessage({cmd:'netSearch'})\">Automatisch zoeken</button>" : "")</div></body></html>
        """
        web.loadHTMLString(html, baseURL: nil)
    }

    // MARK: aangesloten schijven doorgeven aan de pagina

    @objc private func volumesChanged(_ n: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.pushMounted() }
    }

    /// Vrije plaats van aangesloten kaarten en schijven bijhouden terwijl het venster open is
    /// (na kopiëren, verplaatsen of de prullenbak legen). Alleen bij een verandering van meer dan 1 MB.
    func startFreeWatch() {
        guard freeTimer == nil else { return }
        freeTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self = self, self.window?.isVisible == true, !self.lastFree.isEmpty else { return }
            DispatchQueue.global(qos: .utility).async {
                let now = Self.freeNow()
                DispatchQueue.main.async {
                    let changed = now.keys != self.lastFree.keys
                        || now.contains { abs($0.value - (self.lastFree[$0.key] ?? 0)) > 1_000_000 }
                    if changed { self.pushMounted() }
                }
            }
        }
    }

    /// Plaats op een kaart die niet in zichtbare bestanden zit: vooral verwijderde bestanden in de
    /// prullenbak op de kaart (.Trashes mag de app niet zelf lezen). Gebruikt min de zichtbare bestanden.
    static func hiddenUsed(_ vol: URL, free: Int64, total: Int) -> Int64 {
        guard total > 0 else { return 0 }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        guard let en = FileManager.default.enumerator(at: vol, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return 0 }
        var seen: Int64 = 0, n = 0
        while let u = en.nextObject() as? URL {
            n += 1
            if n > 50000 { return 0 }          // te veel bestanden: niet raden
            guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            seen += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return max(0, Int64(total) - free - seen)
    }

    private static func freeNow() -> [String: Int64] {
        let cards = Set(Jobs.mountedCards())
        var out: [String: Int64] = [:]
        for u in Jobs.mountedDisks() + Jobs.mountedCards() {
            out[cards.contains(u) ? u.lastPathComponent : Jobs.volumeName(u)] = Jobs.freeSpace(u) ?? 0
        }
        return out
    }

    /// De pagina laten weten wat er aan deze Mac hangt, hoeveel plaats er vrij is en welke eigen bestemmingen er zijn.
    func pushMounted() {
        let vols = Jobs.mountedDisks() + Jobs.mountedCards()
        let cards = Set(Jobs.mountedCards())
        // kaarten: naam van de map onder /Volumes (twee Canon-kaarten: EOS_DIGITAL en EOS_DIGITAL 1)
        let nameOf = { (u: URL) in cards.contains(u) ? u.lastPathComponent : Jobs.volumeName(u) }
        var names = vols.map(nameOf)
        names.append(Prefs.macShownName)                    // deze Mac zelf is altijd "aangesloten"
        // schijven op hun ID (zoals bij het inlezen): "vol:UUID" -> naam onder /Volumes.
        // Zo lijkt een andere schijf met dezelfde naam niet aangesloten.
        var ids: [String: String] = [:]
        for u in Jobs.mountedDisks() {
            if let id = (try? u.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString { ids["vol:" + id] = nameOf(u) }
        }
        var free: [String: Int64] = [:]
        let infos: [[String: Any]] = vols.map { u in
            let v = try? u.resourceValues(forKeys: [.volumeTotalCapacityKey])
            let f = Jobs.freeSpace(u) ?? 0
            free[nameOf(u)] = f
            // wat er nog in de prullenbak op de kaart of schijf zit: neemt plaats in tot de prullenbak leeg is
            let total = v?.volumeTotalCapacity ?? 0
            return ["name": nameOf(u), "free": f, "total": total, "trash": cards.contains(u) ? Self.hiddenUsed(u, free: f, total: total) : 0]
        }
        lastFree = free
        startFreeWatch()
        let cid = CatalogStore.shared.selectedID
        let dests: [[String: Any]] = Prefs.showDest ? Prefs.dests.filter { $0.catalogID == cid }.map { ["id": $0.id, "name": $0.name] } : []
        func js(_ o: Any) -> String {
            guard let d = try? JSONSerialization.data(withJSONObject: o), let s = String(data: d, encoding: .utf8) else { return "[]" }
            return s
        }
        lastThumbs = js(ThumbJobs.shared.pageState())
        var prefs: [String: Any] = ["first": !Prefs.welcomed, "user": Prefs.userName ?? "", "mac": Prefs.macShownName, "macLive": true,
                                    "autoIndex": Prefs.autoIndex, "autoCard": Prefs.autoCard, "mhlAlways": Prefs.mhlAlways, "askNet": NetAccess.needed,
                                    "wrangle": Prefs.useWrangle && Wrangle.tool != nil && Wrangle.works]
        if let t = Prefs.pendingTeam { prefs["pendingTeam"] = t }
        if let j = pendingJoin { prefs["join"] = j }          // de pagina meldt obJoinSeen als ze het heeft
        let code = "window.__scApp = true; window.__scMounted = \(js(names)); window.__scMountedIds = \(js(ids)); window.__scVolumes = \(js(infos)); window.__scThumbs = \(lastThumbs); "
            + "window.__scDest = \(js(dests)); window.__scPrefs = \(js(prefs)); window.__scOthers = \(js(Jobs.shared.othersOnline)); if(window.__scApply) window.__scApply(); if(window.loadDisks) loadDisks(); "
            + "if(window.obNative) obNative(); window.__scJob = \(Welcome.json(Jobs.shared.pageState())); if(window.jobState) jobState(); " + NetAccess.shared.pageJS + CopyProgressWindow.pageJS
        web.evaluateJavaScript(code, completionHandler: nil)
    }

    /// Een bestand in zijn map tonen (van op de kaart).
    func openEntry(_ id: Int) {
        guard mode == .online || mode == .local else { return }
        web.evaluateJavaScript("reveal(\(id));", completionHandler: nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Naar een net ingelezen kaart springen.
    func openCard(_ name: String) {
        guard mode == .online || mode == .local else { return }
        pushMounted()
        let n = (try? JSONSerialization.data(withJSONObject: [name])).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        web.evaluateJavaScript("if(window.openDiskByName) openDiskByName(\(n)[0]);", completionHandler: nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pushMounted()
        Share.shared.pageLoaded()
        if let js = pendingCardJS {
            pendingCardJS = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { webView.evaluateJavaScript(js, completionHandler: nil) }
        }
    }

    // MARK: berichten van de pagina

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.body as? String == "retry" { connect() }
        if let dict = message.body as? [String: Any] {
            if dict["cmd"] as? String == "eject", let n = dict["name"] as? String { Jobs.shared.ejectVolume(n); return }
            if dict["cmd"] as? String == "indexPick" { pickAndIndex(); return }
            if dict["cmd"] as? String == "quicklook" { QuickLook.shared.handle(dict, web: self); return }
            if dict["cmd"] as? String == "thumbs", let n = dict["name"] as? String {
                if ThumbJobs.shared.isBusy(n) { ThumbJobs.shared.stop(n) } else { ThumbJobs.shared.start(n) }
                return
            }
            if dict["cmd"] as? String == "theme" { setTheme(dict["bg"] as? String ?? "", light: dict["light"] as? Bool == true); return }
            if let cmd = dict["cmd"] as? String, cmd.hasPrefix("ob") || cmd == "team" { Welcome.handle(cmd, dict, window: self); return }
            if let cmd = dict["cmd"] as? String, cmd.hasPrefix("send") || cmd.hasPrefix("recv") { Share.shared.handle(cmd, dict); return }
            if dict["cmd"] as? String == "netSearch" { searchAddress(); return }
            if dict["cmd"] as? String == "liveList" { liveList(dict["req"] as? Int ?? 0, dict["path"] as? String ?? "/"); return }
            if dict["cmd"] as? String == "pickFolder" { pickCompareFolder(dict["side"] as? String ?? "a"); return }
            if dict["cmd"] as? String == "fcList" { compareList(dict["req"] as? Int ?? 0, dict["abs"] as? String ?? ""); return }
            if dict["cmd"] as? String == "useAddress", let u = dict["url"] as? String { useAddress(u); return }
            if dict["cmd"] as? String == "context" { showContextMenu(dict) } else { Offload.shared.handle(dict) }
        }
    }

    // MARK: de Mac zelf live tonen (zonder inlezen in de catalogus)

    /// Inhoud van een map op deze Mac, rechtstreeks van de schijf. "/" = de mappen die je meestal gebruikt.
    private func liveList(_ req: Int, _ path: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser.standardizedFileURL
            let clean = path.split(separator: "/").filter { $0 != ".." && $0 != "." }.joined(separator: "/")
            var urls: [URL] = []
            if clean.isEmpty {
                urls = ["Desktop", "Documents", "Downloads", "Movies", "Pictures"].map { home.appendingPathComponent($0) }
                    .filter { fm.fileExists(atPath: $0.path) }
            } else {
                let dir = home.appendingPathComponent(clean, isDirectory: true)
                urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey],
                                                    options: [.skipsHiddenFiles])) ?? []
            }
            var out: [[String: Any]] = []
            for u in urls.prefix(5000) {
                let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey])
                let isDir = v?.isDirectory == true && v?.isPackage != true
                let rel = "/" + String(u.standardizedFileURL.path.dropFirst(home.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                var e: [String: Any] = ["name": u.lastPathComponent, "path": rel, "is_dir": isDir ? 1 : 0,
                                        "size": v?.fileSize ?? 0, "mtime": v?.contentModificationDate?.timeIntervalSince1970 ?? 0]
                if isDir {
                    e["child_count"] = ((try? fm.contentsOfDirectory(atPath: u.path)) ?? []).filter { !$0.hasPrefix(".") }.count
                }
                out.append(e)
            }
            let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("[]".utf8)
            let js = String(data: data, encoding: .utf8) ?? "[]"
            DispatchQueue.main.async { self.runJS("if(window.liveListDone) liveListDone(\(req), \(js));") }
        }
    }

    // MARK: map kiezen in Finder (twee mappen vergelijken)

    private func pickCompareFolder(_ side: String) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.prompt = "Kiezen"
        p.message = side == "a" ? "Kies de linker map om te vergelijken" : "Kies de rechter map om te vergelijken"
        if let last = UserDefaults.standard.string(forKey: "lastCompareDir"), Offload.reachableWithoutWaiting(last) {
            p.directoryURL = URL(fileURLWithPath: last)
        }
        // als blad: runModal vanuit de pagina kan de app laten vastlopen
        p.beginSheetModal(for: window!) { resp in
            guard resp == .OK, let u = p.url?.standardizedFileURL else { return }
            UserDefaults.standard.set(u.deletingLastPathComponent().path, forKey: "lastCompareDir")
            // welke schijf is het (voor de naam bovenaan)? De map zelf hoeft niet in de catalogus te staan:
            // ze wordt rechtstreeks van de schijf gelezen.
            var disk = ""
            if let root = Offload.volumeRoot(u) { disk = Jobs.volumeName(root) }
            else if u.path.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path) { disk = Prefs.macShownName }
            let payload: [String: Any] = ["side": side, "abs": u.path, "disk": disk, "name": u.lastPathComponent]
            if let d = try? JSONSerialization.data(withJSONObject: payload), let js = String(data: d, encoding: .utf8) {
                self.runJS("(function(o){ fcFromFinder(o); })(\(js));")
            }
        }
    }

    /// Alle bestanden in een map (ook submappen) rechtstreeks van de schijf, om te vergelijken.
    private func compareList(_ req: Int, _ abs: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let base = URL(fileURLWithPath: abs).standardizedFileURL
            let n0 = base.path.count + 1
            var files: [[String: Any]] = []
            var truncated = false
            let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]
            let en = FileManager.default.enumerator(at: base, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            let ok = FileManager.default.fileExists(atPath: base.path)
            while let u = en?.nextObject() as? URL {
                let name = u.lastPathComponent
                if Indexer.skip.contains(name) || name.hasPrefix("._") { en?.skipDescendants(); continue }
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true { continue }
                if files.count >= 60000 { truncated = true; break }
                files.append(["rel": String(u.standardizedFileURL.path.dropFirst(n0)), "size": v.fileSize ?? 0,
                              "mtime": v.contentModificationDate?.timeIntervalSince1970 ?? 0])
            }
            let out: [String: Any] = ["ok": ok, "files": files, "truncated": truncated]
            let data = (try? JSONSerialization.data(withJSONObject: out)) ?? Data("{}".utf8)
            let js = String(data: data, encoding: .utf8) ?? "{}"
            DispatchQueue.main.async { self.runJS("if(window.fcListDone) fcListDone(\(req), \(js));") }
        }
    }

    // MARK: rechtermuisklik op bestanden

    private var contextMsg: [String: Any] = [:]

    private func showContextMenu(_ msg: [String: Any]) {
        contextMsg = msg
        let n = (msg["items"] as? [Any])?.count ?? 0
        let menu = NSMenu()
        func add(_ title: String, _ sel: Selector, _ obj: Any? = nil) {
            let it = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            it.target = self
            it.representedObject = obj
            menu.addItem(it)
        }
        // bovenaan waar het menu bij hoort
        let first = ((msg["items"] as? [[String: Any]])?.first?["path"] as? String ?? "").split(separator: "/").last.map(String.init)
        if let title = n > 1 ? "\(n) items" : first {
            let h = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            h.isEnabled = false
            menu.addItem(h)
        }
        add("Toon in Finder", #selector(ctxReveal))
        if n == 1, let it = (msg["items"] as? [[String: Any]])?.first, it["is_dir"] as? Bool == true || (it["is_dir"] as? Int) == 1 {
            add("Naam wijzigen…", #selector(ctxRename))
        }
        add("Kopiëren", #selector(ctxCopy))
        add("Plakken", #selector(ctxJS(_:)), "pasteHere()")
        menu.addItem(.separator())
        add(n > 1 ? "Stuur \(n) items naar…" : "Stuur naar…", #selector(ctxSend))
        menu.addItem(.separator())
        add("Toevoegen aan bestaand project…", #selector(ctxJS(_:)), "selToProject()")
        add("Nieuw project…", #selector(ctxJS(_:)), "selNewProject()")
        for d in (msg["dests"] as? [[String: Any]]) ?? [] {
            if let id = d["id"] as? String, let name = d["name"] as? String {
                add("Naar \(name)…", #selector(ctxJS(_:)), "selToDest('\(id)')")
            }
        }
        let p = web.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        menu.popUp(positioning: nil, at: p, in: web)
    }

    @objc private func ctxReveal() {
        var m = contextMsg
        m["cmd"] = "reveal"
        Offload.shared.handle(m)
    }

    /// Naar een ander toestel op het netwerk: het venster in de pagina, met deze bestanden al gekozen.
    @objc private func ctxSend() {
        guard let disk = contextMsg["disk"] as? String else { return }
        runJS("sendShut = false;")
        Share.shared.send(disk: disk, paths: (contextMsg["items"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String })
    }

    /// Een map hernoemen op de aangesloten schijf. Een projectmap neemt haar bewaartermijn, favoriet en tags mee.
    @objc private func ctxRename() {
        guard let disk = contextMsg["disk"] as? String, let it = (contextMsg["items"] as? [[String: Any]])?.first,
              let path = it["path"] as? String, let root = Offload.mount(disk) else {
            let a = NSAlert(); a.messageText = "Schijf niet aangesloten"; a.informativeText = "Sluit de schijf aan om een map te hernoemen."; a.runModal()
            return
        }
        let src = root.appendingPathComponent(String(path.drop(while: { $0 == "/" })))
        let old = src.lastPathComponent
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        f.stringValue = old
        let a = NSAlert()
        a.messageText = "Naam wijzigen"
        a.informativeText = "Nieuwe naam voor de map \(old) op \(disk)."
        a.accessoryView = f
        a.addButton(withTitle: "Wijzigen")
        a.addButton(withTitle: "Annuleren")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let new = f.stringValue.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != old, !new.contains("/"), !new.contains(":") else { return }
        let dst = src.deletingLastPathComponent().appendingPathComponent(new)
        if FileManager.default.fileExists(atPath: dst.path) {
            let b = NSAlert(); b.messageText = "Die naam bestaat al"; b.informativeText = "Er staat al een map \(new) op die plaats."; b.runModal()
            return
        }
        do { try FileManager.default.moveItem(at: src, to: dst) } catch {
            let b = NSAlert(); b.messageText = "Hernoemen lukte niet"; b.informativeText = error.localizedDescription; b.runModal()
            return
        }
        appLog("\(disk): map \(old) hernoemd naar \(new)")
        // projectgegevens meenemen naar de nieuwe naam (de catalogus weet of het een project is:
        // datum of projectnummer, zoals ingesteld; voor een gewone map verandert er niets)
        if let base = activeURL {
            DispatchQueue.global().async { _ = try? API.post(base, "api/project_rename", ["old": old, "new": new]) }
        }
        // schijf opnieuw inlezen (de Mac zelf: via Mac bijwerken)
        if disk == Prefs.macName { Jobs.shared.indexMac(manual: true) } else { Jobs.shared.volume(root, manual: true) }
    }

    @objc private func ctxCopy() {
        var m = contextMsg
        m["cmd"] = "copy"
        Offload.shared.handle(m)
    }

    @objc private func ctxJS(_ sender: NSMenuItem) {
        if let js = sender.representedObject as? String { web.evaluateJavaScript("if(window.ctxPick) ctxPick(); " + js, completionHandler: nil) }
    }

    // MARK: WebKit

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { loadFailed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { loadFailed(error) }

    private func loadFailed(_ error: Error) {
        if (error as NSError).code == NSURLErrorCancelled { return }
        connect()
    }

    /// Links die in een nieuw venster willen openen: gewoon in dit venster.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if let host = url.host, let base = CatalogStore.shared.selected?.baseURL?.host, host == base || host == "127.0.0.1" {
                webView.load(URLRequest(url: url))
            } else {
                NSWorkspace.shared.open(url)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert()
        a.messageText = message
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annuleren")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    /// Na een indexering: de pagina vernieuwen als ze deze catalogus toont.
    func reloadIfShowing(_ id: String) {
        guard CatalogStore.shared.selectedID == id else { return }
        if mode == .local {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.web.evaluateJavaScript("if(window.loadDisks) loadDisks(); if(window.refreshColsKeep) refreshColsKeep();", completionHandler: nil)
            }
            return
        }
        guard mode == .online else { return }
        // niet de hele pagina herladen (dan sta je terug op de startpagina): alleen de lijst bijwerken
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            self.web.evaluateJavaScript("if(window.loadDisks) loadDisks(); if(window.refreshColsKeep) refreshColsKeep();", completionHandler: nil)
        }
    }

    func runJS(_ js: String) { web.evaluateJavaScript(js, completionHandler: nil) }

    // MARK: Home Assistant kreeg een ander adres

    /// Het netwerk afzoeken naar de geopende catalogus.
    @objc func searchAddress() {
        guard let c = CatalogStore.shared.selected, !c.isLocalOnly else { return }
        window?.makeKeyAndOrderFront(nil)
        mode = .unreachable
        activeURL = nil
        updateStatus()
        web.loadHTMLString(Self.page("""
            <h2>\(Self.esc(c.name)) zoeken</h2><p>De app kijkt naar Home Assistant op het netwerk en naar elk adres in dit netwerk. Dit duurt hoogstens een halve minuut.</p>
            <div class="spin"></div>
            """), baseURL: nil)
        DispatchQueue.global().async {
            let found = NetFinder.search()
            DispatchQueue.main.async { self.showFound(c, found) }
        }
    }

    private func showFound(_ c: Catalog, _ found: [[String: Any]]) {
        guard CatalogStore.shared.selectedID == c.id, mode == .unreachable else { return }
        let ranked = found.map { ($0, NetFinder.score(c, $0)) }.sorted { $0.1 > $1.1 }
        let retry = "<button onclick=\"window.webkit.messageHandlers.app.postMessage('retry')\">Opnieuw proberen</button>"
            + "<button class=\"s\" onclick=\"window.webkit.messageHandlers.app.postMessage({cmd:'netSearch'})\">Opnieuw zoeken</button>"
        if ranked.isEmpty {
            web.loadHTMLString(Self.page("""
                <h2>Niets gevonden</h2><p>Er staat geen Free Space op dit netwerk. Zit je op het juiste netwerk, en staat Home Assistant aan?
                Je kan het adres ook zelf invullen via het menu Catalogus › \(Self.esc(c.name)) bewerken.</p>\(retry)
                """), baseURL: nil)
            return
        }
        var rows = ""
        for (r, sc) in ranked {
            let url = r["url"] as? String ?? ""
            let names = (r["disk_names"] as? [String]) ?? []
            let team = ((r["team"] as? [String: Any])?["team_name"] as? String) ?? ""
            let badge = sc == 2 ? "<span class=\"ok\">Dit is \(Self.esc(c.name))</span>" : sc == 1 ? "<span class=\"mb\">Lijkt op \(Self.esc(c.name))</span>" : ""
            let sample = names.prefix(4).map { Self.esc($0) }.joined(separator: ", ") + (names.count > 4 ? " …" : "")
            let safe = url.filter { !"'\"\\<>&".contains($0) }
            let js = "window.webkit.messageHandlers.app.postMessage({cmd:'useAddress',url:'\(safe)'})"
            rows += """
                <div class="f"><div class="t"><b>\(Self.esc(team.isEmpty ? "Free Space" : team))</b>\(badge)</div>
                <code>\(Self.esc(url))</code><small>\(names.count) \(names.count == 1 ? "schijf" : "schijven")\(sample.isEmpty ? "" : ": " + sample)</small>
                <button onclick="\(js)">Dit adres gebruiken</button></div>
                """
        }
        let intro = ranked.first?.1 == 2 ? "Gevonden. Klopt het, kies dan het adres en de app verbindt opnieuw."
            : "Kijk aan de schijven welke \(Self.esc(c.name)) is, en kies dat adres."
        web.loadHTMLString(Self.page("<h2>\(Self.esc(c.name)) gevonden?</h2><p>\(intro)</p>\(rows)<div style=\"margin-top:6px\">\(retry)</div>"), baseURL: nil)
    }

    /// Het nieuwe adres bewaren voor de geopende catalogus en opnieuw verbinden.
    private func useAddress(_ url: String) {
        guard var c = CatalogStore.shared.selected else { return }
        appLog("\(c.name): nieuw adres \(url) (was \(c.url))")
        c.url = url
        CatalogStore.shared.update(c)
        rebuildPopup()
        connect()
    }

    private static func esc(_ t: String) -> String {
        t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func page(_ body: String) -> String {
        """
        <html><head><meta charset="utf-8"><style>
        body{background:#0f1115;color:#e6e8eb;font:14px -apple-system,system-ui;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0}
        .b{width:560px;max-width:92vw;padding:28px;border:1px solid #2a2f37;border-radius:12px;background:#161a20}
        h2{margin:0 0 10px;font-size:18px} p{color:#9aa3ad;line-height:1.5}
        button{background:#2ECDD8;color:#062a2e;border:0;border-radius:8px;padding:8px 14px;font-weight:600;cursor:pointer;margin:8px 8px 0 0}
        button.s{background:#2a2f37;color:#e6e8eb}
        .f{border:1px solid #2a2f37;border-radius:10px;padding:12px 14px;margin:10px 0;background:#1b2028}
        .f .t{display:flex;gap:10px;align-items:center} .f code{display:block;color:#9aa3ad;font:12px ui-monospace,Menlo;margin:4px 0}
        .f small{display:block;color:#7d8590}
        .ok{background:#0f2e22;color:#9be8c4;border:1px solid #1d5a41;border-radius:99px;padding:2px 9px;font-size:12px}
        .mb{background:#2e2a12;color:#f0d98c;border:1px solid #5a4f1d;border-radius:99px;padding:2px 9px;font-size:12px}
        .spin{width:26px;height:26px;border:3px solid #2a2f37;border-top-color:#2ECDD8;border-radius:50%;animation:r 1s linear infinite;margin-top:10px}
        @keyframes r{to{transform:rotate(360deg)}}
        </style></head><body><div class="b">\(body)</div></body></html>
        """
    }

    /// Het welkomstscherm tonen (ook om opnieuw in te stellen), eventueel meteen om aan te sluiten bij een team.
    func showWelcome(join: String? = nil) {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let j = join {
            pendingJoin = j
            pushMounted()          // geeft het adres door; de pagina opent dan "Aansluiten bij een team"
        } else {
            runJS("if(window.obShow) obShow('new');")
        }
    }

    /// Teaminstellingen van de geopende catalogus aanpassen.
    func editTeam() {
        window?.makeKeyAndOrderFront(nil)
        runJS("if(window.obEdit) obEdit();")
    }

    /// Zoekvak bovenaan in de pagina activeren (Cmd+F).
    @objc func focusSearch() {
        web.evaluateJavaScript("var q=document.getElementById('q'); if(q){q.focus(); q.select();}", completionHandler: nil)
    }
}

/// Voor QuickLook: JavaScript in de pagina uitvoeren.
extension MainWindowController: WKWebViewLike {}


/// Slepen uit Finder: de pagina krijgt geen bestandspaden, dus vangt de app de drop zelf op.
/// De pagina zoekt uit waar je losliet (map, kolom of schijf) en de app kopieert of verplaatst.
final class DropWebView: WKWebView {
    private func fileURLs(_ s: NSDraggingInfo) -> [URL] {
        (s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    private func pagePoint(_ s: NSDraggingInfo) -> NSPoint {
        let p = convert(s.draggingLocation, from: nil)
        return NSPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation {
        let r = super.draggingEntered(s)
        return fileURLs(s).isEmpty ? r : op(s)
    }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation {
        // Cmd doorgeven aan de pagina: WebKit geeft de Cmd-toets niet altijd mee bij het loslaten
        let cmd = NSEvent.modifierFlags.contains(.command)
        if cmd != lastCmd { lastCmd = cmd; evaluateJavaScript("S.cmdDown = \(cmd)") }
        let r = super.draggingUpdated(s)              // de pagina kleurt de map onder de muis
        return fileURLs(s).isEmpty ? r : op(s)
    }
    private func op(_ s: NSDraggingInfo) -> NSDragOperation {
        let mask = s.draggingSourceOperationMask
        if NSEvent.modifierFlags.contains(.command), mask.contains(.move) { return .move }
        return mask.contains(.copy) ? .copy : (mask.contains(.generic) ? .generic : .move)
    }
    private var lastCmd = false
    override func draggingExited(_ s: NSDraggingInfo?) {
        lastCmd = false
        evaluateJavaScript("S.cmdDown = false")
        super.draggingExited(s)
    }
    override func prepareForDragOperation(_ s: NSDraggingInfo) -> Bool {
        fileURLs(s).isEmpty ? super.prepareForDragOperation(s) : true
    }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        let urls = fileURLs(s)
        guard !urls.isEmpty else { return super.performDragOperation(s) }
        let move = NSEvent.modifierFlags.contains(.command)
        let p = pagePoint(s)
        Offload.shared.pendingDrop = urls
        appLog("Uit Finder losgelaten: \(urls.count) items, \(move ? "verplaatsen" : "kopiëren")")
        evaluateJavaScript("finderDropAt(\(Int(p.x)), \(Int(p.y)), \(move))") { r, e in
            if let e = e { appLog("Slepen uit Finder: pagina gaf een fout: \(e.localizedDescription)") }
            if let why = r as? String { appLog("Slepen uit Finder: niet op een map of schijf losgelaten: \(why)") }
        }
        return true
    }
    override func concludeDragOperation(_ s: NSDraggingInfo?) {
        if let s = s, !fileURLs(s).isEmpty {
            evaluateJavaScript("document.querySelectorAll('.dropon').forEach(x => x.classList.remove('dropon'))")
            return
        }
        super.concludeDragOperation(s)
    }
}

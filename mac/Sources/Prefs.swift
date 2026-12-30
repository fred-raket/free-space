// Free Space - catalogus van schijven, kaarten en projecten
// Copyright (C) 2026 Fred Raket
// Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.

import Foundation

/// Wat de app per schijf onthoudt: in welke catalogus ze staat en of ze automatisch geïndexeerd mag worden.
struct DiskPref: Codable {
    var catalogID: String
    var mode: String          // "auto", "ask" of "never"
    var thumbs: Bool? = nil   // na het indexeren ook miniaturen maken
}

/// Een eigen bestemming, bv. Vakantiefoto's -> ~/Documents/Vakantie fotos
struct Dest: Codable {
    var id: String
    var name: String
    var path: String
    var catalogID: String
}

/// Kleine instellingen van de app (bewaard in de gebruikersinstellingen van macOS).
enum Prefs {
    private static let d = UserDefaults.standard

    /// Schijven automatisch indexeren bij het insteken (één vinkje voor alles).
    static var autoIndex: Bool {
        get { d.object(forKey: "autoIndex") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoIndex") }
    }

    /// Geheugenkaarten van camera's automatisch controleren bij het insteken.
    static var autoCard: Bool {
        get { d.object(forKey: "autoCard") as? Bool ?? true }
        set { d.set(newValue, forKey: "autoCard") }
    }

    /// Dock-icoon alleen zolang er een venster open is (zoals BetterDisplay); anders enkel het icoontje in de menubalk.
    static var dockOnlyWithWindow: Bool {
        get { d.object(forKey: "dockOnlyWithWindow") as? Bool ?? true }
        set { d.set(newValue, forKey: "dockOnlyWithWindow") }
    }

    /// De uitleg "Free Space werkt door op de achtergrond" is al getoond.
    static var backgroundExplained: Bool {
        get { d.bool(forKey: "backgroundExplained") }
        set { d.set(newValue, forKey: "backgroundExplained") }
    }

    /// Bij elke kopie ook een .mhl-bestand in de map zetten (standaard uit: de controlegetallen staan in de catalogus).
    static var mhlAlways: Bool {
        get { d.bool(forKey: "mhlAlways") }
        set { d.set(newValue, forKey: "mhlAlways") }
    }

    /// Melding via Home Assistant als kopiëren klaar is. "auto" = naar de telefoon van de persoon in Home Assistant
    /// met dezelfde naam als de gebruiker hier; "off" = geen; of een vaste notify-dienst. Per Mac.
    static var haNotify: String {
        get { d.string(forKey: "haNotify") ?? "auto" }
        set { d.set(newValue, forKey: "haNotify") }
    }

    /// Kopiëren met Wrangle (als het op deze Mac staat of in de app zit).
    static var useWrangle: Bool {
        get { d.object(forKey: "useWrangle") as? Bool ?? true }
        set { d.set(newValue, forKey: "useWrangle") }
    }

    /// Miniaturen ook in de kopie op deze Mac bewaren (dan zie je ze ook zonder verbinding). Uit = plaats sparen.
    static var offlineThumbs: Bool {
        get { d.object(forKey: "offlineThumbs") as? Bool ?? true }
        set { d.set(newValue, forKey: "offlineThumbs") }
    }

    /// De Mac zelf één keer per dag bijwerken.
    static var macDaily: Bool {
        get { d.object(forKey: "macDaily") as? Bool ?? true }
        set { d.set(newValue, forKey: "macDaily") }
    }

    /// "Wie ben je?": de naam waarmee deze Mac indexeert.
    static var userName: String? {
        get { d.string(forKey: "userName") }
        set { d.set(newValue, forKey: "userName") }
    }

    /// Bestanden aannemen van andere toestellen op het netwerk (elk verzoek wordt gevraagd):
    /// "open" = zolang het venster open staat, "always" = ook zonder venster (standaard), "never" = nooit.
    /// Wanneer de balk "macOS blokkeert je netwerk" laatst getoond werd (0 = nog niet sinds het netwerk laatst werkte).
    static var netWarned: Double {
        get { d.double(forKey: "netWarned") }
        set { d.set(newValue, forKey: "netWarned") }
    }

    /// Mag Free Space macOS om het netwerk vragen? Pas vanaf de eerste keer dat je "Stuur naar…" opent.
    static var netAsked: Bool {
        get { d.bool(forKey: "netAsked") }
        set { d.set(newValue, forKey: "netAsked") }
    }
    /// Heeft macOS het netwerk ooit toegelaten? Zo niet, dan is dit de eerste vraag en geen blokkering na een update.
    static var netWorked: Bool {
        get { d.bool(forKey: "netWorked") }
        set { d.set(newValue, forKey: "netWorked") }
    }
    /// Hoe vaak er iets gestuurd of ontvangen is.
    static var sendCount: Int {
        get { d.integer(forKey: "sendCount") }
        set { d.set(newValue, forKey: "sendCount") }
    }

    static var receive: String {
        get { d.string(forKey: "receiveMode") ?? "always" }
        set { d.set(newValue, forKey: "receiveMode") }
    }

    /// De laatst gekozen eigen map om in te ontvangen (naast Downloads).
    static var receiveFolder: String? {
        get { d.string(forKey: "receiveFolder") }
        set { d.set(newValue, forKey: "receiveFolder") }
    }

    static var lastMacIndex: Date? {
        get { d.object(forKey: "lastMacIndex") as? Date }
        set { d.set(newValue, forKey: "lastMacIndex") }
    }

    /// Naam van deze Mac in de catalogus, en in welke catalogus hij staat.
    static var macName: String? {
        get { d.string(forKey: "macName") }
        set { d.set(newValue, forKey: "macName") }
    }
    /// De naam waarmee deze Mac in Free Space verschijnt (ook als er nog geen gekozen is).
    static var macShownName: String { macName ?? Host.current().localizedName ?? "Deze Mac" }
    /// De Mac niet inlezen in een catalogus: alleen live tonen (bv. in een team).
    static var macIndexOff: Bool { macCatalogID == "off" }
    static var macCatalogID: String? {
        get { d.string(forKey: "macCatalogID") }
        set { d.set(newValue, forKey: "macCatalogID") }
    }

    /// Eigen bestemmingen (bv. Vakantiefoto's) tonen.
    static var showDest: Bool {
        get { d.object(forKey: "showDest") as? Bool ?? true }
        set { d.set(newValue, forKey: "showDest") }
    }

    static var dests: [Dest] {
        get { (d.data(forKey: "dests")).flatMap { try? JSONDecoder().decode([Dest].self, from: $0) } ?? [] }
        set { d.set(try? JSONEncoder().encode(newValue), forKey: "dests") }
    }

    /// Mappen per soort project. Aan te passen via het menu: Mapstructuren…
    static let defaultTemplates: [String: (folders: [String], media: String)] = [
        "video": (["00_RENDER", "01_PROJECT", "02_MEDIA", "03_MUSIC", "04_ASSETS"], "02_MEDIA"),
        "foto": (["00_FOTO_EXPORTS", "01_LR_CATALOG", "02_RAW_FOTOS"], "02_RAW_FOTOS"),
        "los": ([], ""),
    ]
    static var templates: [String: (folders: [String], media: String)] {
        var out = defaultTemplates
        for k in ["video", "foto"] {
            if let f = d.stringArray(forKey: "tpl.\(k).folders") { out[k] = (f, d.string(forKey: "tpl.\(k).media") ?? "") }
        }
        return out
    }
    static func setTemplate(_ k: String, folders: [String]?, media: String) {
        if let f = folders {
            d.set(f, forKey: "tpl.\(k).folders")
            d.set(media, forKey: "tpl.\(k).media")
        } else {
            d.removeObject(forKey: "tpl.\(k).folders")
            d.removeObject(forKey: "tpl.\(k).media")
        }
    }

    // MARK: welkomstscherm en team

    /// Het welkomstscherm is doorlopen (of overgeslagen).
    static var welcomed: Bool {
        get { d.bool(forKey: "welcomed") }
        set { d.set(newValue, forKey: "welcomed") }
    }

    /// Wie de app al gebruikte voor er een welkomstscherm was, krijgt het niet te zien.
    static func markExistingUser() {
        if d.object(forKey: "welcomed") == nil && d.data(forKey: "catalogs") != nil { d.set(true, forKey: "welcomed") }
    }

    /// Instellingen van een nieuw team die nog in de catalogus bewaard moeten worden (gebeurt door de pagina).
    static var pendingTeam: [String: Any]? {
        get { d.data(forKey: "pendingTeam").flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
        set {
            if let v = newValue, let data = try? JSONSerialization.data(withJSONObject: v) { d.set(data, forKey: "pendingTeam") }
            else { d.removeObject(forKey: "pendingTeam") }
        }
    }

    /// Teaminstellingen uit de catalogus overnemen: de mapstructuren voor nieuwe projecten.
    static func applyTeam(_ t: [String: Any]) {
        guard t["configured"] as? Bool == true || (t["configured"] as? Int) == 1,
              let tpl = t["templates"] as? [String: Any] else { return }
        for k in ["video", "foto"] {
            guard let x = tpl[k] as? [String: Any], let f = x["folders"] as? [String] else { continue }
            let media = x["media"] as? String ?? ""
            let cur = templates[k]
            if cur?.folders != f || cur?.media != media { setTemplate(k, folders: f, media: media) }
        }
    }

    static func disk(_ name: String) -> DiskPref? {
        guard let data = d.data(forKey: "disk." + name) else { return nil }
        return try? JSONDecoder().decode(DiskPref.self, from: data)
    }

    /// Waren bij de laatste keer alle miniaturen van deze schijf af?
    static func thumbsDone(_ name: String) -> Bool { d.bool(forKey: "thumbsDone." + name) }
    static func setThumbsDone(_ name: String, _ v: Bool) { d.set(v, forKey: "thumbsDone." + name) }

    /// Catalogus verwijderd: de schijven die erbij hoorden vergeten, zodat ze bij het volgende
    /// aansluiten opnieuw als nieuwe schijf gevraagd worden (en niet in een andere catalogus opduiken).
    static func forgetDisks(ofCatalog id: String) -> Int {
        var n = 0
        for key in d.dictionaryRepresentation().keys where key.hasPrefix("disk.") {
            let name = String(key.dropFirst(5))
            if disk(name)?.catalogID == id { setDisk(name, nil); setThumbsDone(name, false); n += 1 }
        }
        return n
    }

    static func setDisk(_ name: String, _ p: DiskPref?) {
        if let p = p, let data = try? JSONEncoder().encode(p) {
            d.set(data, forKey: "disk." + name)
        } else {
            d.removeObject(forKey: "disk." + name)
        }
    }
}

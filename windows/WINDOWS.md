# Free Space op Windows - stand van zaken en opdracht

Voor Claude Code op Freds Windows-laptop. Lees ook `CLAUDE.md` (afspraken: Nederlands, kort, geen emoji, commit of push pas als Fred het vraagt, geen vermelding van Claude in commits). Werk op de tak `windows`, niet op `main`.

## Wat er al is

- `windows/launcher.py`: het programma. Eigen venster (pywebview, WebView2), icoon bij de klok (pystray), server in hetzelfde proces. Gegevens en `app.log` in `%APPDATA%\FreeSpace`. Zonder pywebview of WebView2: de browser.
- `windows/build.py`: maakt `windows/build/FreeSpace/FreeSpace.exe` en de zip, met een eigen omgeving in `windows/.venv`. Ook gebruikt in `release.yml` (daar nog niet gedraaid). Testen naast de gewone versie: `FREESPACE_INSTANCE=test` en een andere `APPDATA`.
- `free_space/app/`: server, catalogus en pagina. Alleen de Python-standaardbibliotheek. Werkt op Windows.
- `free_space/app/send.py`: bestanden sturen en ontvangen volgens het LocalSend-protocol v2. Getest op de Mac (Python 3.9 en 3.12, ook met LocalSend CLI 1.19.1). **Nog nooit op Windows gedraaid.** Nog niet gekoppeld aan de server of de pagina.
- Alles in `mac/` is Swift en werkt alleen op de Mac. Niet aanpassen vanaf Windows.
- Wrangle (kopiëren en controleren) heeft een officiële Windows-versie 0.4.0. Nog niet geprobeerd.

## Stap 1, nu: sturen testen

1. `python windows/stuurtest.py zelftest` moet eindigen met `ALLES OK`. Zoek en herstel fouten in `send.py`; ze mogen de Mac niet stukmaken.
2. Mac naar Windows: op de laptop `python windows/stuurtest.py ontvang --ja`. Windows vraagt toestemming voor het netwerk: Fred klikt zelf op Toestaan, voor privénetwerken. Zet de firewall nooit uit.
3. Windows naar Mac: Fred start op de Mac hetzelfde `ontvang --ja`, op de laptop `python windows/stuurtest.py proef <naam of adres van de Mac>`.
4. Noteer: vinden ze elkaar vanzelf, wat vraagt de firewall, hoeveel MB/s, wat ging mis.

Stand op 28 december 2026 (Windows 10, Python 3.12.10):
- Punt 1 klaar: zelftest `ALLES OK`.
- Punt 3 klaar (28 december 2026, Windows naar Mac over wifi): vanzelf gevonden, 203 bestanden aangekomen, teruggelezen en gelijk. Groot bestand ongeveer 17 MB/s. Kleine bestanden gingen traag (5 per seconde, een antwoord over wifi duurt 100 ms), daarom gaan bestanden onder 4 MB nu met acht tegelijk (`SMALL`, `TOGETHER`): 200 bestanden in 8 s in plaats van 38 s.
- Punt 2 klaar (28 december 2026, Mac naar Windows over wifi, netwerk stond op Openbaar): vanzelf gevonden, 203 bestanden aangekomen, teruggelezen en gelijk. Groot bestand ongeveer 30 MB/s. De Mac had nog de oude `send.py` (kleine bestanden een voor een).
- Deze pc tonen en inlezen GEBOUWD (29 december 2026, niet getest door Fred): `windows/pc.py` (mappen via Known Folders, `listing`, `scan`, `resolve`, `cloud_only`), `App.pc_index`/`pc_due`/`push_pc`/`free_name` in `launcher.py`, `winPc`/`pcInspector`/`pcDialog` in de pagina. `uuid` = `mac:` + naam, zodat de regel `share_macs` op de server ook voor pc's geldt. Vanzelf inlezen alleen bij een catalogus op de pc zelf, nooit naar een team. Paden beginnen met de naam van de map (`/Documenten/...`), het echte pad gaat niet naar de catalogus. Tests: `pc.known_path` vervangen, nooit de echte mappen.
- Knop Stuur naar... op Windows GEBOUWD (28 december 2026, niet getest door Fred): `free_space/app/sharing.py` (tot 28 december 2026 in `windows/`; `Sharing`: toestel alleen op het netwerk als het venster open staat, er iets loopt of ontvangen aan staat; vraag bij elk verzoek; na weigeren 30 s stil voor dat adres), `share_command` in `launcher.py`, `winSend` in de pagina (eigen venster `#sendBg`, los van `modal()`). Instelling `receive` in `app.json`, zie onderaan voor de drie standen. Getest met een tweede toestel op dezelfde pc. Nog te doen: de exe met de Mac en met LocalSend op een telefoon, de knop in de Mac-app (op de Mac). Vanuit de catalogus: rechtermuisknop (`#ctx` in de pagina, `sendItems` > `send_items` in `launcher.py`, `disks.inside` houdt elk pad binnen de schijf).
- Hersteld in `send.py`: paden van meer dan 260 tekens (`long_path`, ervoor `\\?\`), namen als `con .txt` en met een kapot teken, een map met de naam van een bestand, een weigering die soms niet aankwam (`drain`).
- `disk_hash` leest op Windows nu van de schijf zelf (`FILE_FLAG_NO_BUFFERING`, `_open_unbuffered`): 631 MB/s, uit het geheugen 798 MB/s. Kan een schijf het niet, dan gewoon lezen.
- De wifi van de laptop stond op Openbaar. Toestaan voor privénetwerken werkt pas als dat netwerk op Privé staat.

Let op bij Windows: een open bestand kan niet weg.

## Daarna, pas als Fred het vraagt

2. GEBOUWD 28 december 2026 (niet getest door Fred): eigen venster en icoon bij de klok. Nog na te kijken: de kiezer met een echte schijf, afmelden met het venster open, "Bereikbaar voor andere toestellen", een pc zonder WebView2.
   - Miniaturen (28 december 2026, niet getest door Fred): `windows/thumbs.py` (`make` per bestand, `worker` = `FreeSpace.exe --miniaturen` in een eigen proces, `Maker` met tijdslimiet van 30 s), `App.thumbs`/`make_thumbs` in `launcher.py`, `winThumbs` in de pagina. Getest met zelfgemaakte JPG, PNG, TIFF, H.264 en nagebootste NEF/CR3, niet met echte camerabestanden, HEIC of HEVC. Fred wil geen menu Venster op Windows.
   - Schijven en menubalk (28 december 2026, niet getest door Fred, nog niet met een echte schijf): `windows/disks.py` (aangesloten schijven, `candidates`, `scan` met de regels van `Indexer.swift`, `upload`), `disk_list`/`disk_index`/`watch_disks` in `launcher.py`, `winDiskDialog`/`winMenus` in de pagina. De koppeling serienummer > schijf staat per catalogus in `app.json` (`disks`). De ID in de catalogus (`vol:` van de Mac) nooit overschrijven; een nieuwe schijf krijgt `web:<naam>`, die koppelt de Mac-app zelf. Na te kijken met een echte schijf: namen met accenten (de Mac kan é anders schrijven dan Windows, dan lijkt een bestand verwijderd en nieuw). In Python nooit `localhost`, wel `127.0.0.1` (scheelt 2 s per vraag).
   - Catalogi en teams (28 december 2026, niet getest door Fred): `windows/catalogs.py` (lijst, zoeken op het netwerk), `App.command` in `launcher.py` (zelfde berichten als de Mac-app, `Bridge`), `winPrefs`/`catalogDialog` in de pagina. Elke catalogus heeft een eigen proces (`FreeSpace.exe --server`), een team loopt via `CATALOG_PROXY`. Nog niet: werkkopie zonder verbinding (`Sync.swift`), een team terugvinden op een nieuw IP-adres. Getest met een nagemaakt team op dezelfde pc, niet met Home Assistant.
3. Schijven herkennen en inlezen.
4. Kaarten kopiëren met Wrangle. Dezelfde regels als op de Mac: nooit overschrijven, altijd controleren, een kaart nooit wissen.
5. Miniaturen, toestel en plaats, updates.

Nieuwe dingen die op Mac en Windows hetzelfde moeten doen, komen in Python in `free_space/app/`.

Nog geen schijven of kaarten van Fred gebruiken. Formatteer of herstel nooit een schijf.

## Opdracht voor de Mac: "Stuur naar…" in de Mac-app

GEBOUWD 28 december 2026 op de Mac, nog niet getest met de Windows-laptop:
- `sharing.py` staat nu in `free_space/app/`, voor Mac en Windows. Op Windows gedraaid op 28 december 2026: zelftest `ALLES OK`, `windows/build.py` werkt. `downloads()` en `mark()` kiezen zelf per systeem.
- De Mac-app: `mac/Sources/Share.swift` start `sharing.py` als eigen proces (`main()`, één JSON per regel).
- `send.py`: een afgewerkte verbinding bleef open staan (`_Handler.finish`). Hersteld, ook voor Windows; zelftest op de Mac `ALLES OK`.
- Ontvangen heeft nu drie standen (`MODES`): zolang het venster open is (standaard, beslist door Fred), altijd, nooit. Op Windows getest met een tweede toestel op dezelfde pc: open, dicht, klein in de taakbalk, altijd, nooit, sluiten tijdens een vraag, herstart, starten met `--achtergrond`. `App.seen` kijkt naar het venster zelf (sluiten en meteen openen loopt in twee draden). Windows vraagt nu dus al bij de eerste start om toegang tot het netwerk.
- Getest door Fred op 29 december 2026, Mac en laptop op dezelfde wifi: beide richtingen gelukt, naar Windows met een MP4 van 11 GB. Nog te doen: LocalSend op een telefoon.
- Hersteld op Windows: het groene bolletje bij een aangesloten schijf (`diskOn(d)` in `diskCard`). Freds T7 en T9 (exFAT) zijn op 28 december 2026 op de laptop ingelezen en gekoppeld, zonder dubbele schijven.
- GEBOUWD op Windows, 28 december 2026: map kiezen bij ontvangst (`Sharing.choose`, `custom`, `pick`; `recvPlace` en `recvPick`, `recvFolder` in `app.json`) en uitwerpen (`windows/eject.py`, `App.eject`, `winEjected`). Uitwerpen is alleen met een nagemaakte schijf getest; Freds T7 en T9 worden wel als USB-schijf herkend. `App.dialog` zet de werkmap terug, anders houdt een keuzevenster de schijf vast.

GEBOUWD op de Mac, 28 december 2026 (getest in een proefapp met het echte venster, nog niet door Fred):
- Het venster toont alleen Downloads en "Zelf kiezen…"; de naam van de vorige map komt er pas na het kiezen (beslist door Fred, ook voor Windows).
- Map kiezen bij ontvangst: `Share.pickPlace` (`NSOpenPanel` als blad), `Prefs.receiveFolder`. Een pad van de pagina wordt nooit doorgegeven.
- Minimaliseren tijdens sturen of ontvangen: rondje bij de schijf (`sendCopy`, `vol` in de stand: "E:" via `letter` uit `winMounted`) en onderaan (`#ftSend`), klik = venster terug. Gevraagd door Fred, op Windows zag hij niets, en `Sharing.go` geeft nu ook een melding als sturen klaar of mislukt is. Op Windows getest op 29 december 2026 met een tweede toestel op dezelfde pc. Daar hersteld: het rondje bij de schijf werd niet getekend (`copySlot`), de schijf van de pc zelf geeft nu een lege `vol`, en de melding komt ook als het venster achter een ander programma staat.
- Rechtermuisknop: het menu op de Mac wacht niet meer op `clickItem` en toont de naam. `S.inspTurn`: een traag antwoord van een vorige klik verandert de selectie niet meer (geldt ook voor Windows, nagekeken met een trage catalogus). `ctxPick` zet bij het kiezen in het Mac-menu de selectie terug van toen het openging.

## Melding bij een verzoek: GEBOUWD op Windows, 29 december 2026 (niet getest door Fred)

`windows/notice.py` (eigen venster met ctypes, `WS_EX_NOACTIVATE`, knoppen zijn echte Windows-knoppen), `App.attention`/`ask_changed`/`looking` in `launcher.py`. In rust 0,000 s processor in 30 s. Gemeten: de melding verandert het voorste venster niet. Bij starten met `--achtergrond` toont en verbergt pywebview zijn venster wel even (`winforms.py`, `Show`/`Hide`): 0,1 s heeft het de toetsen, nog niet opgelost. Een echte Windows-melding met knoppen vraagt een geregistreerd programma. De opdracht was:

Fred wil altijd bereikbaar zijn zolang Free Space draait, ook zonder venster, met een melding in plaats van een venster dat opspringt. Op de Mac gebouwd, het gedeelde deel (`send.py`, `sharing.py`, de pagina) is op Windows nog niet gedraaid.

1. Zelftest draaien: `send.py` luistert nu met één `select` zonder klok (`_listen`, stoppen via `socketpair`). Nakijken dat stoppen en weer aanmelden vlot gaat, en dat het in rust 0% processor gebruikt.
2. Een melding met de knoppen Aannemen en Weigeren: "Fred wil je 12 bestanden sturen", met de eerste namen en de grootte. `pystray` kan geen knoppen, dus een echte Windows-melding of een klein eigen venster rechtsonder. Het mag de cursor niet afpakken. Bij het starten in `make_sharing` is `front` nu `self.show`: dat wordt deze melding, behalve als het venster vooraan staat. Lukt de melding niet, dan `self.show`.
3. Knoppen > `sharing.answer(id, ja)`. Komt er daarna een `note` in `state()["ask"]` (te weinig plaats), dan het venster tonen. Is de vraag weg of beantwoord, dan ook de melding weg. Klik op de melding zelf = venster openen.
4. Pas als dat werkt: `receive_mode()` in `launcher.py` standaard "always". Wie zelf koos, houdt zijn keuze.
5. De lijst "Laatst gezien … nu niet bereikbaar" nakijken in het venster Stuur naar.

## Sturen vanuit Verkenner: Kopiëren naar GEBOUWD op Windows, 29 december 2026 (niet getest door Fred), Delen nog niet

`windows/sendto.py`: snelkoppeling (`IShellLinkW`), en doorgeven met een bestandje in `%APPDATA%\FreeSpace\stuur` plus het signaal `Toon` (`leave`, `collect`, `App.signal`, `App.offer`). Standaard aan bij de gebouwde exe, onthouden in `sendto` in `app.json`; een testkopie (`FREESPACE_INSTANCE`) maakt er vanzelf geen. Berichten van de pagina die met `send` beginnen gaan naar `share_command`, daarom heet dit bericht `explorer`. De opdrachtregel van Windows houdt op bij 32.767 tekens (ongeveer 300 bestanden): kies dan de map. De opdracht was:

Fred wil Free Space in **Delen** (rechtermuisknop > Delen), met **Kopiëren naar** (Send to) als tweede keuze. Op de Mac is het "Stuur met Free Space…" in Finder.

Begin met Kopiëren naar, dat kan zonder handtekening:

1. Snelkoppeling "Free Space" in de map `shell:sendto` (per gebruiker, geen beheerder nodig), die `FreeSpace.exe --stuur <paden>` start. Aan en uit te zetten zoals starten met Windows, en weg als de gebruiker ze uitzet.
2. `--stuur` in `launcher.py`: draait Free Space al, dan de paden doorgeven aan dat programma (nu gaat er alleen een signaal `Toon`, zonder inhoud). Alleen binnen dezelfde gebruiker, nooit via een open netwerkpoort. Draait het nog niet, dan gewoon starten en daarna doorgeven.
3. Daar `sendItems` met `paths`, `wanted` = aantal en `there` = true naar `sharing.py`, het venster tonen, en in de pagina `sendShow()` oproepen (anders blijft het stuurvenster dicht). Testen met spaties, accenten, een map, veel bestanden tegelijk (de opdrachtregel heeft een maximumlengte) en een netwerkschijf.

Daarna Delen. Dat vraagt een pakket-identiteit: een klein MSIX-pakket naast het gewone programma ("package with external location") met een share target in het manifest. Dat pakket moet getekend zijn met een certificaat dat de pc vertrouwt.

4. Eerst alleen op Freds laptop uitproberen of het werkt met onze Python-app. Een eigen testcertificaat vertrouwen verandert de beveiliging van de laptop: eerst aan Fred vragen, en het daarna weer verwijderen. Nooit gebruikers een eigen certificaat laten vertrouwen.
5. Voor gebruikers zijn er twee gratis wegen om te bekijken: SignPath Foundation (tekent open source, zij staan dan als uitgever vermeld) of de Microsoft Store (tekent zelf, account voor een persoon is gratis). Dat beslist Fred.

## Delen in Verkenner: PROEF GELUKT op Freds laptop, 29 december 2026 (zit nog niet in de app)

Free Space stond in het deelvenster van Windows 10 (19045) en de bestanden kwamen in Stuur naar, met een map, accenten en &, met Free Space dicht en al open. Getest met een eigen programmaatje dat het deelvenster opent, niet met de knop Delen in Verkenner zelf. Certificaat, sleutel en pakket zijn weer verwijderd.

- Bronnen in `windows/delen/`: `Delen.cs` (klein C#-programma van 1 taak: paden aannemen en `FreeSpace.exe --stuur` starten), `Delen.manifest` (koppelt de exe aan het pakket), `AppxManifest.xml` (pakket met external location, alleen met twee logo's erbij). Python hoeft niets van het pakket te weten.
- Bouwen: `csc.exe` van .NET Framework 4 (zit in Windows) met de winmd-bestanden uit `System32\WinMetadata`. `AsTask` compileert daar niet mee, daarom wacht `Delen.cs` zelf. Pakket: `makeappx pack /nv` en `signtool`, uit NuGet `Microsoft.Windows.SDK.BuildTools` (22 MB).
- Registreren: `Add-AppxPackage -Path ... -ExternalLocation <map van FreeSpace.exe>`, per gebruiker, zonder beheerder. `Publisher` moet in de drie bestanden gelijk zijn aan de naam in het certificaat.
- Een certificaat dat alleen in `CurrentUser\TrustedPeople` staat, weigert Windows (0x800B0109). Het moet voor de hele computer, dus met beheerdersrechten. Voor gebruikers kan het daarom alleen met een echt certificaat (SignPath) of de Microsoft Store: dat beslist Fred.
- Nog te doen als er een certificaat is: bouwen in `build.py` en `release.yml`, registreren en weghalen vanuit de app (aan/uit zoals Kopiëren naar), en opnieuw registreren als de map verhuist.

## Vanzelf verkleinen: NAGEKEKEN op Windows, 29 december 2026 (niet getest door Fred)

In orde. Twee dingen bijgekomen in de pagina, dus ook voor de Mac: na een verzoek tussendoor verkleint een lopende overdracht opnieuw, en "klaar" blijft staan zolang Free Space niet het actieve venster is (`document.hasFocus()`). Op de Mac nog nakijken. De opdracht was:

Zodra het andere toestel aanneemt, verkleint het stuurvenster naar een melding onderaan met de voortgang (`#sendpill` in de pagina, gedeeld met de Mac). Nakijken bij sturen en ontvangen: verkleinen, klik haalt het venster terug, het kruisje laat alleen de regel onderaan over, klaar wordt kort gemeld, een fout of weigering toont het venster weer. De melding van Windows komt niet als je al naar Free Space kijkt.

## Voorstel om iets in een project te zetten: GEBOUWD op Windows, 29 december 2026 (niet getest door Fred)

`App.find_projects` in `launcher.py`, ook voor de eigen pc. Dragen twee schijven in de catalogus dezelfde naam, dan geen voorstel: `project_places` geeft geen uuid. De melding van Windows noemt het project, een klik erop toont de keuze. De opdracht was:

Stuurt iemand iets uit een project dat ook op een aangesloten schijf van deze pc staat, dan toont de vraag om aan te nemen een extra knop met die map. `sharing.py` en de pagina doen het werk, `launcher.py` moet nog twee dingen aanleveren:

1. In `make_sharing`: `projects=` een functie die een lijst namen krijgt en `[{"name", "path", "disk"}]` teruggeeft. Uit `api/project_places` van de gekozen catalogus, namen vergelijken met `sharing._same`, de schijf zoeken zoals in `send_items` (`disks.remembered` met de uuid uit `catalog_disks`, want `project_places` geeft alleen de naam van de schijf), en het pad via `disks.inside`. Alleen schijven die nu aangesloten zijn. Een fout of trage schijf mag: `_quick` wacht hoogstens 2 seconden.
2. In `share_command` bij `recvPlace`: ook `project=m.get("project") is True` doorgeven aan `s.choose`.

Testen: muziek uit `03_MUSIC` naar een project met dezelfde naam, een los bestand (geen extra knop), hetzelfde project op twee schijven (geen extra knop).

Voor Claude Code op Freds Mac, op de tak `windows`. Eerst nakijken dat er niets stuk is:

1. `python3 windows/stuurtest.py zelftest` moet `ALLES OK` geven (`send.py` is op Windows gewijzigd, ook voor de Mac).
2. `bash mac/build.sh`, en kijken of de app gewoon werkt: `index.html` en `server.py` zijn ook gewijzigd. `inMacApp()`, `IS_WINAPP` en `inAppShell()` niet door elkaar halen.

Daarna de knop:

- De motor `free_space/app/send.py` zit al in de Mac-app (`Resources/server`). De stand en de regels stonden in `windows/sharing.py` (`Sharing`): het deel zonder Windows naar `free_space/app/sharing.py` verhuizen, zodat Mac en Windows hetzelfde gebruiken. `downloads()` en `mark()` zijn per systeem (op de Mac: `com.apple.quarantine`).
- De app start het met `LocalServer.python` als eigen proces, met JSON per regel over stdin en stdout. Stopt de app, dan stopt het proces ook.
- De pagina heeft het venster al (`winSend`, `sendOpen`, `#sendBg`). Berichten: `sendOpen`, `sendClose`, `sendPick`, `sendClear`, `sendFind`, `sendGo`, `sendStop`, `recvSet`, `recvAnswer`, `recvStop`, `recvFolder`. Bestanden kiezen doet de app zelf (`NSOpenPanel` als blad), de pagina krijgt geen pad. "deze pc" en de zin over Windows aanpassen voor de Mac.
- Fred gebruikt het vooral met de rechtermuisknop: "Stuur naar…" op een bestand, map of selectie. Op de Mac in het bestaande menu (`showContextMenu` in `MainWindow.swift`, bericht `context`), daarna hetzelfde venster met die bestanden al gekozen. De knop bovenaan (`#btnSend`) komt er ook.
- `Info.plist`: `NSLocalNetworkUsageDescription`, anders krijgt de app op een nieuwe macOS geen toegang tot het lokale netwerk.
- Zelfde regels: elk verzoek vragen, nooit overschrijven, altijd teruglezen.
- Testen met Free Space op de Windows-laptop, in beide richtingen.

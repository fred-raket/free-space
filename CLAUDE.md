# Free Space - werkafspraken voor Claude Code

Free Space is een catalogus voor schijven, kaarten en projecten, gemaakt door Fred Raket.
Fred werkt bij een videoproductiebedrijf (Bruutsterdam) met veel HDD's, SSD's en camerakaarten (o.a. RED, Nikon Z, DJI).
Open source onder GPL-3.0, repository: https://github.com/fred-raket/free-space

## Hoe je met Fred werkt

- Antwoord in het Nederlands (Fred is Vlaming). Kort en concreet, geen lange uitleg tenzij hij erom vraagt.
- Geen emoji, niet in antwoorden en niet in wat je bouwt (UI, docs, meldingen).
- Bouw en test zelf (`bash mac/build.sh`) voor je zegt dat iets klaar is. Lees `mac/build.log` bij fouten.
- Moet Fred zelf iets doen, geef dan de exacte Terminal-regel om te kopiëren.
- Gratis en open tools, zo weinig mogelijk handwerk.
- Commit of push pas als Fred erom vraagt. Hij gebruikt ook GitHub Desktop.
- Geen `Co-Authored-By`-regel (of andere vermelding van Claude) onder commits of pull requests: Fred wil Claude niet als contributor op GitHub.

## Onderdelen

| Map | Wat |
|---|---|
| `mac/` | Mac-app in Swift/AppKit, zonder Xcode-project. `build.sh` compileert met `xcrun swiftc` (target macOS 12, arm64 + x86_64). `BUNDLE_PYTHON=1 bash build.sh` stopt een Python mee in de app (gebeurt altijd op GitHub Actions). |
| `free_space/` | Home Assistant-add-on (`config.yaml`, `Dockerfile`). In `app/`: `server.py` + `catalog.py` (alleen Python-standaardbibliotheek, SQLite) en `static/index.html` (de hele webpagina, vanilla JS, één bestand). |
| `windows/`, `standalone/`, `docker/` | Andere manieren om de server te draaien. |
| `README.md`, `HANDLEIDING.md`, `CHANGELOG.md` | In het Nederlands (README ook Engels). Bijwerken bij elke feature. |
| `.github/workflows/release.yml` | Bouwt `FreeSpace-mac.dmg` en `FreeSpace-windows.zip` bij een gepubliceerde release. |

De Mac-app toont dezelfde `index.html` in een WKWebView en praat ermee via `window.webkit.messageHandlers.app` (`appPost({cmd: ...})` in JS, `userContentController` in `MainWindow.swift`, de meeste commando's gaan naar `Offload.shared.handle`). Terug naar de pagina: `runJS(...)` / `evaluateJavaScript`.

Catalogus-soorten in de app (`Catalogs.swift`):
- alleen op deze Mac (`localOnly`): eigen server via de meegeleverde Python;
- op Home Assistant/server, met `keepLocal`: kopie op de Mac (`LocalServer`/`Sync.swift`), wijzigingen via een wachtrij (outbox);
- op Home Assistant/server zonder kopie: `ProxyServer` toont de pagina uit de app, `/api` gaat door naar Home Assistant.
Let op: bij keepLocal komt de pagina uit de app-bundel, niet van Home Assistant.

## Regels die vastliggen (niet zomaar veranderen)

- Kopiëren is altijd gecontroleerd: xxHash64 (`XXH64.swift`, eigen implementatie) tijdens het lezen, schrijven naar `.naam.kopie` met `F_NOCACHE`, `fsync`, teruglezen met `F_NOCACHE`, vergelijken, dan pas hernoemen. Geen MD5.
- Nooit overschrijven. Bij verplaatsen gaan originelen pas naar de prullenbak (`trashItem`, nooit echt wissen) als de kopie gecontroleerd is. Op dezelfde schijf: gewoon `moveItem`.
- Controlegetallen gaan naar de catalogus (`/api/hashes`, tabel `file_hashes`), geen `.mhl`-bestanden op de schijven. MHL 1.1 alleen op vraag (`/api/mhl`) of met de optie "MHL-bestand bij elke kopie".
- Een kaart wordt door Free Space nooit gewist of geformatteerd.
- Macs in een catalogus op Home Assistant: alleen als teaminstelling `share_macs` ("Macs inlezen en overal tonen") aan staat, standaard uit. Uit = de server weigert Mac-uploads (`uuid` begint met `mac:`), de app slaat het inlezen over, en je eigen Mac wordt live getoond (pseudo-schijf `LIVE_MAC`, id -1, via `liveList`). Macs van collega's nooit tonen. Een catalogus alleen op deze Mac leest de Mac altijd in.
- Meldingen over "Mac wordt niet ingelezen" alleen als de gebruiker zelf "Mac nu bijwerken" kiest (`fromMenu`), niet na elke kopie.
- Miniaturen van de Mac worden niet bewaard, maar live gemaakt (`fsthumb://`, `LiveThumb.swift`).
- Na een update mag het welkomstscherm nooit verschijnen als de catalogus al schijven heeft.
- Elk bronbestand begint met de GPL-kop:
  ```
  // Free Space - catalogus van schijven, kaarten en projecten
  // Copyright (C) 2026 Fred Raket
  // Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
  ```
  (in Python met `#`).

## Versies en release

Bij een nieuwe versie samen ophogen:
- `mac/Resources/Info.plist`: `CFBundleShortVersionString` en `CFBundleVersion` (buildnummer, nu 29);
- `free_space/config.yaml`: `version`;
- `free_space/app/server.py`: `VERSION`;
- `CHANGELOG.md`: nieuw blok bovenaan, met wat er veranderd is en waarom.

Laatste release: v1.4.1.
Release: tag `vX.Y.Z` op GitHub, publiceren, workflow hangt de downloads eraan. Eerst publiceren met `--latest=false` en pas `gh release edit vX.Y.Z --latest` als de downloads erbij staan: anders werkt "Get for Mac" op de site intussen niet (bij 1.4.0 duurde dat bijna een half uur). Lukt de macOS-runner niet, dan de dmg lokaal bouwen:
```
BUNDLE_PYTHON=1 bash mac/build.sh && bash mac/dmg.sh
```
`build.sh` test alleen de Python van de eigen architectuur (de Intel-Python starten op een M-Mac roept Rosetta op).

## Freds eigen opstelling

- Tot nu toe werd er gebouwd vanuit `~/Schijfcatalogus-app` (kopie zonder GPL-koppen, alleen arm64). Die map is niet meer nodig: bouw voortaan uit deze repository. Enige verschil: de standaardcatalogi bij de allereerste start in `Catalogs.swift` (daar stonden Freds IP-adressen; bestaande installaties houden hun eigen lijst).
- Het logboek van de app: menu Free Space > Logboek tonen (`app.log`, tot nu toe in `~/Schijfcatalogus-app/app.log`). Lees dat bij elke bugmelding eerst.
- Twee Home Assistants (thuis en op het werk, Pi 4B), add-on bereikbaar via `homeassistant.local:8099`. Catalogi: `Fred_raket_persoonlijk` (thuis, keepLocal) en de teamcatalogus op het werk (collega's o.a. Kasper en Tycho).
- Freds eigen add-on heet `schijfcatalogus` met nummering 1.0.x (laatste: 1.0.32) en wordt bijgewerkt met de share `addons` (Cmd+K `smb://homeassistant.local/addons`):
  ```
  rsync -a --delete <map>/schijfcatalogus/ /Volumes/addons/schijfcatalogus/
  ```
  daarna in Home Assistant "Controleren op updates" en "Bijwerken". De GitHub-add-on heet `free_space`.

## Nog te testen (laatste wijzigingen, niet gebouwd of niet bevestigd)

- Huisstijl/kleur (1.1.1): stap Huisstijl in welkomstscherm en instellingen. In de browser getest, niet in de app.
- Projectnummers (1.1.1): instellingen > "Toon een bestaande projectmap…" in de app (Finder als blad), Nieuw project met nummer, herkennen in de catalogus. In de browser getest met een testcatalogus, niet in de app.

- Slepen uit Finder naar een map/schijf in Free Space (`DropWebView` in `MainWindow.swift` vangt de drop op, `finderDropAt` in de pagina zoekt het doel via `S.finderTarget`, dan `Offload.finderDrop`). Met Cmd = verplaatsen; de app geeft Cmd door via `S.cmdDown`. Bij de eerste test vond de pagina het doel niet.
- Venster "Schijf niet aangesloten, sluit nu ... aan" bij slepen naar een schijf die niet aan de Mac hangt (`waitForDisks`).
- Sorteren in de kolommen (Naam, Datum, Grootte, Soort; `sortItems`, `S.colSort`). Kaarten blijven op opnametijd.
- Afsluiten = achtergrond (23 december 2026): `applicationShouldTerminate` weigert tenzij `reallyQuit` (updater, "Helemaal stoppen…") of uitloggen (`kAEQuitReason`). Dock-icoon alleen met open venster staat nu standaard aan. Bij inloggen (`SMAppService`) start de app zonder venster (`keyAELaunchedAsLogInItem`), nog te testen.
- Melding op de telefoon via Home Assistant: werkte niet (11 december 2026, add-on antwoordde "Geen verbinding met Home Assistant ingesteld", `/api/notify_services` gaf `available: false`). Vermoedelijke oorzaak: `SUPERVISOR_TOKEN` niet in de omgeving van de server (s6-init van het basisbeeld). Fix: `supervisor_token()` in `server.py` leest ook `/run/s6/container_environment/SUPERVISOR_TOKEN`; bij het starten logt de add-on "Meldingen via Home Assistant: ja/nee". In add-on 1.0.35, nog niet bevestigd.
- "Downloads toevoegen ging niet" (Fred): hersteld op 23 december 2026 (1.2.0, niet getest door Fred in de app). "Map toevoegen" en "Mac nu bijwerken" bij de Mac gingen in de app naar `indexPick` (schijf kiezen, weigert de Mac); nu `macFolder` > `macFolderPicked` en `macNow`. Alleen mappen rechtstreeks in de thuismap. `runMac` neemt de mappenlijst uit de werkkopie zolang er wijzigingen in de wachtrij staan.

## Meenemen bij de volgende bouw

- Eigen vast certificaat om het netwerk na een update toegelaten te houden: GEPROBEERD op 30 december 2026, helpt niet. Twee proefapps (vast certificaat en ad hoc) gedroegen zich bij elke update hetzelfde: eerst geblokkeerd, daarna weer toegelaten, na 2 seconden in een tijdelijke map en na 5 tot 25 seconden in Programma's. macOS kijkt naar het UUID van het programma, niet naar de handtekening (logboek van `nehelper`: "allowed by preference, but received prompt. Clearing cached UUIDs"). Niet inbouwen, `release.yml` blijft ad hoc. Bij Free Space zelf vroeg macOS het na de update opnieuw en volstond een klik op "Sta toe" (Fred, 30 december 2026), zonder naar de instellingen te gaan: dat vindt hij goed zo. Een Apple-ontwikkelaarsaccount is hiervoor niet getest.
- GEBOUWD 24 december 2026 (1.2.1, niet getest door Fred in de app): vastlopen bij "twee mappen vergelijken" hersteld (`LiveThumb.swift`: `OperationQueue` met 4 tegelijk; een semafoor in een gewone queue hield 64 threads vast, dan antwoordt ook `NSOpenPanel` niet meer. Nooit in een concurrent of globale queue op een semafoor wachten per item). Nagebootst met 300 beeldjes.
- GEBOUWD 24 december 2026 (1.2.1, idem): klaar-scherm (`finish(stay:)`, `countDown`), `CopyEta.swift` (tijd per bestand en per byte, volgorde van Wrangle = op pad), `Staging.placeFolder` (pakket in één keer op zijn plek), `Offload.relPath` zonder `standardizedFileURL` (traag op ExFAT). Getest met ExFAT-schijfkopieën: backup, zelfde naam, stoppen, verplaatsen, crash tijdens kopiëren en tijdens het plaatsen, hele kaart.
- Snel inlezen met `getattrlistbulk` gemeten (24 december 2026): Mac zelf 4 tot 6 keer sneller, T9 (ExFAT) geen winst. Niet ingebouwd.

- GEBOUWD (1.1.1, niet getest door Fred): "aangesloten" op volume-ID (`__scMountedIds` uit `pushMounted`, `diskOn(d)`/`mountName(d)` in de pagina); bij catalogus verwijderen `Prefs.forgetDisks(ofCatalog:)`. De server `PRESENCE` (andere Macs, op naam) is niet veranderd.
- GEBOUWD 23 december 2026 (1.2.0, niet getest door Fred in de app): Nieuw project met twee knoppen, locatie 1 en 2 (`pickPlace` > `npPlace`, `newProject(backupIn:)`, `backupPair` in `run`); de app onthoudt de gekozen mappen zelf, de pagina stuurt geen pad. Rondje met de voortgang bij de schijf en regel onderaan (`CopyProgressWindow.pageJS`, `__scCopies`, `copyState`, commando `showCopy`); kopieervenster sluiten = verbergen. Kaart verdween uit de lijst door een nieuwe kopie van Home Assistant: `Sync.swift` kijkt nu ook na het ophalen naar `pinned`.
- Hele kaart met Wrangle GETEST door Fred op 23 december 2026: EOS_DIGITAL, 719 bestanden, 30,8 GB naar T9 en Mac, byte per byte gelijk.
- GEBOUWD 23 december 2026 (1.2.0): echte vrije plaats (`freeOf`, `volOf`, `hiddenOf` in de pagina, `disks.free` uit het laatste inlezen) en projectdatum van de oudste opname in een map of kaart (`firstShot` > `/api/first_shot`).
- GEBOUWD (1.1.1): "Plaats kiezen" bij Nieuw project als blad (`Offload.newProject`, `reachableWithoutWaiting`).
- GEBOUWD 24 december 2026 (na 1.2.1, niet uitgebracht): Twee mappen vergelijken met namen in plaats van links/rechts (`fcNames` in de pagina; koppen in `head()` van `renderCompare`).

- GEBOUWD (niet getest door Fred): stoppen bij uitwerpen (`Eject.swift`, `EjectGuard`: DiskArbitration-goedkeuring bij elk uitwerpen, stopt inlezen/miniaturen/kaart op die schijf, wacht hoogstens 3 s). Getest met een schijfkopie en `diskutil unmount`.
- GEBOUWD 27 december 2026 (niet getest door Fred in de app): zoeken op toestel en filterbalk. `CameraID.dji` leest de naam uit de eerste 64 KB van `mdat` (lengte in de byte ervoor), anders `CameraID.of`. De app stuurt de ruwe naam (tabel `cams`), de server vertaalt (`cam_info`, `DJI_CODES`; FC8383 = O3 volgens Freds eigen mappen), dus een nieuw toestel vraagt geen nieuwe inlezing. `file_gps.v` = 2: ook het toestel gelezen. Filters in de pagina: `S.flt`, `filterBar`, `searchOptions`. Zoeken op lens wil Fred niet.
- GEBOUWD 27 december 2026: zichtbare status in het venster (`Jobs.pageState`/`say`, `ThumbJobs.placeStatus` > `__scJob`, `jobState` in de pagina, `#jobpill` en `#ftBack`).
- GEBOUWD 28 december 2026 (na 1.3.0, niet uitgebracht, niet getest door Fred in de app): "Bekijk op kaart", menu Kaart naast Catalogus. `MapWindow.swift` (MapKit, donkere laag boven de wegen), `/api/map_points` en `/api/map_files` in `server.py`, klik op een beeld = `reveal(id)`. Het samennemen van bollen doet `MapGroup.make` zelf: `clusteringIdentifier` van MapKit crashte met 1.500 punten tijdens het zoomen, niet terugzetten. Klik op een bol via `didSelect`, niet met een eigen klikherkenner.
- Bij het inladen van een kaart ook sorteren kunnen, bv. nieuwste bestanden eerst (Fred, 11 december 2026). Nu blijven kaarten altijd op opnametijd (oudste eerst), zonder keuze.
- Venster "nieuwe schijf" (`newDiskDialog`, `runModal` in `Jobs.runVolume`) blokkeert de hele rij: op een andere Mac wachtte het 16 uur, intussen werd niets ingelezen (11 december 2026). Venster altijd vooraan, andere schijven intussen laten inlezen, na "Nu niet" een tijd niet meer vragen. Ook: logtekst "inlezen gestart (via Home Assistant)" bij een catalogus alleen op de Mac klopt niet.

- GEBOUWD 27 december 2026 (na 1.2.1, niet uitgebracht, niet getest door Fred in de app): niets te selecteren op een kaart. In WKWebView lopen beeld en kliks uiteen als `#cols` in code verschoven wordt terwijl de trackpad nog veegt. `renderCols` schuift nu alleen bij een andere map (`dataset.here`), één keer, op een vers `#cols`-element; anders blijft `scrollLeft` staan. Nooit `scrollLeft` of `scrollIntoView` op `#cols` bij het verversen. Nagebootst in een testvenster met veegbewegingen.
- GEBOUWD 27 december 2026 (na 1.2.1, niet uitgebracht, niet getest door Fred in de app): zoeken op datum. `dateQuery` in de pagina leest de periode ("vestrock augustus", "gisteren", "mei tot juli"), `search_dated` in `server.py` zoekt (`/api/search?from=&to=&rest=`, antwoord `dated: true`; een oudere server negeert dat en de pagina zoekt dan op naam). Index `ix_mtime`. Volgende stap als Fred het vraagt: camera en lens.
- GEBOUWD 27 december 2026 (idem): installatievenster van de dmg (`mac/dmg.sh`, `mac/dmg/`: `achtergrond.swift`, `instellingen.py`, echte afdrukken van macOS 26 `melding.png` en `instelling.png`), via dmgbuild in een tijdelijke venv; ook in `release.yml`, daar nog niet gedraaid. Geen `pBBk`-bladwijzer schrijven (dan toont Finder op macOS 26 de achtergrond niet); namen onder de iconen zijn altijd zwart, daarom het lichte vlakje. Engelse regels in een eigen kleur.
- GEBOUWD 25 december 2026 (na 1.2.1, niet uitgebracht, niet getest door Fred in de app): controlebestand (MHL) kiezen. Vraag in het welkomstscherm (stap `personal`, `obMhl` > `Prefs.mhlAlways`) en een vinkje per kopie in Nieuw project, Toevoegen aan project en eigen bestemming (`mhlSelect`/`mhlVal`, `target.mhl`, `run(mhl:)`). Slepen, plakken en vergelijken volgen de standaardkeuze. Niet bij een hele kaart (Wrangle zet altijd `ascmhl`). Getest met echte kopieën in een testapp, zonder backup.

## Gevraagd door nieuwe gebruikers (december 2026, nog niet gebouwd)

- Projectnaam met projectnummer: GEBOUWD (in 1.1.1, nog niet getest door Fred). Teaminstellingen `proj_name` ("date"/"number"), `num_prefix`, `num_len`; `number_rx`/`project_dater`/`scan_projects` in `catalog.py`; in de pagina `learnName`, `exampleName(o)`, `isProject`, venster Nieuw project; "Toon een bestaande projectmap…" via `obPick` met kind `_project` (`Welcome.swift`, nu als blad). Een andere instelling scant alle schijven stil opnieuw.
- In de mediamap een submap per camera: GEBOUWD in 1.1.1 (niet getest door Fred). `CameraID.swift` leest de camera per bestand (foto: ImageIO TIFF Model + EXIF BodySerialNumber; video: AVFoundation alle metadataformaten, Canon `uiso/manu`/`modl` als data, Canon-serienummer uit de eerste 64 KB na `CNCV`; Sony `M01.XML`; RED cameraletter). `Sorter`: map = model, + laatste 4 cijfers serienummer als er van hetzelfde model meerdere zijn; onleesbaar = naam van de kaart. Instelling per soort: `templates[k].per_camera` (vakje bij "Bestanden van de kaart komen in"); de pagina stuurt `perCamera` (nieuw project) of `medias`/`camMedias` (bestaand project). Nog niet: eigen naam per camera geven, per dag/kaart. Getest op Canon R6 III CR3/JPG/MP4; Nikon, DJI, Sony niet getest.
- Huisstijl: zie hieronder, ook gevraagd.

## Binnenkort (Fred, 27 december 2026: "onthou", nog niet beginnen)

- App in het Engels: nu is alles Nederlands (`index.html`, Swift-vensters en menu's, welkomstscherm, meldingen, handleiding). Voorstel: taal van de Mac/browser volgen, met een keuze in de instellingen; ook Engelse datumwoorden in `dateQuery` ("yesterday", "last week"). Installatievenster en README zijn al tweetalig.
- Zoekbalk een beetje zoals Apple Foto's. Voorstel (nog met Fred te bekijken): suggesties tijdens het typen (projecten, schijven, periodes, soort bestand, later camera en lens), gekozen suggesties als blokje in de zoekbalk die je kan combineren en wegklikken, recente zoekopdrachten, resultaten in groepen met miniaturen. Bouwt voort op `dateQuery` en `search_dated`.
  - GEBOUWD 27 december 2026: de milde suggesties (`suggest` in de pagina, `SUGGEST_MIN` 5, `SUGGEST_MAX` 3; één regel boven de resultaten). De rest nog niet.
  - Suggesties heel mild (Fred, 27 december 2026: "geen spam"): niets bij een paar letters, pas als er een duidelijk woord staat (bv. "bureau"). Voorstel: pas vanaf ongeveer 5 letters (alleen het aantal letters telt, niet wachten op een pauze in het typen: beslist door Fred), hoogstens 3, alleen bij een sterke overeenkomst, nooit over de resultaten heen; niets passends = niets tonen.
- GEBOUWD 27 december 2026 (niet getest door Fred in de app): zoeken op plaats. `Places.swift` (`GPS`: foto via ImageIO, `.SRT` naast de video, QuickTime ISO6709; `PlaceList`: dichtstbijzijnde plaats, hoogstens 25 km; `ThumbJobs.readPlaces` na het inlezen van een schijf of de Mac, bestanden die alleen in de cloud staan worden niet geopend). Tabellen `file_gps` (naam + grootte, coördinaten, verwijzing; ook een rij zonder GPS = nagekeken) en `places` (elke plaats één keer, met gemeente en alle namen), `/api/gps_have`, `/api/gps`, `/api/search_media`, `/api/search_options`. Mappen met de plaatsnaam in het pad altijd eerst, de groep "Gemaakt in ..." eronder. Lijst: `mac/plaatsen/plaatsen.xz` (4 MB, GeoNames CC BY 4.0), maken met `maak.py`. Niets naar internet. Een keepLocal-catalogus heeft ook de nieuwe add-on op Home Assistant nodig.

## Sturen naar andere toestellen (begonnen 27 december 2026)

- "Stuur naar…" tussen Mac, Windows en telefoons, volgens het LocalSend-protocol v2. Motor: `free_space/app/send.py` (`Node`: `peers`, `find`, `send`, `ask`), alleen de standaardbibliotheek, eigen P-256-certificaat, altijd TLS.
- Updates van LocalSend niet volgen (Fred, 29 december 2026): `send.py` is eigen code volgens hun protocol. Alleen aanpassen bij een grote update die sturen veel beter maakt, of als sturen naar hun app niet meer werkt. Kleine updates overslaan, geen vaste test per release.
- Tussen twee Free Spaces: de ontvanger stuurt het SHA-256 van het teruggelezen bestand terug (`freeSpace: true` in het info-blok). Naar LocalSend: SHA-256 vooraf.
- Getest op de Mac: twee Free Spaces en LocalSend CLI 1.19.1 in beide richtingen. Nog niet: Windows, telefoon, echt netwerk tussen twee toestellen.
- Tak `windows` (28 december 2026): testprogramma `windows/stuurtest.py` en opdracht voor Claude Code op Freds Windows-laptop in `windows/WINDOWS.md`. Uitbrengen pas als het op Windows goed werkt. Plan: Python met een eigen venster rond dezelfde pagina, Wrangle heeft al een Windows-versie.
- GEBOUWD 28 december 2026 (niet getest door Fred): "Stuur naar…" in de Mac-app. `Share.swift` start `free_space/app/sharing.py` (gedeeld met Windows) als eigen proces, JSON per regel. Knop `#btnSend` komt via `sendReady()`, rechtermuisknop via `ctxSend`. `Share.inside` houdt elk pad binnen de schijf. Ontvangen: `MODES` in `sharing.py` ("always" = standaard; "open" = zolang het venster open is; "never"), op de Mac `Prefs.receive` en `Share.windowChanged`, op Windows `receive` in `app.json`. Elk verzoek blijft gevraagd. Geen "bekende toestellen" of 10 minuten: zelfde wifi vindt Fred voldoende. Alles behalve beeld krijgt `com.apple.quarantine`. Sleutel van het toestel in `Application Support/Schijfcatalogus/toestel`.
- GEBOUWD 28 december 2026 (niet getest door Fred): map kiezen bij ontvangst (`Share.pickPlace`, `Prefs.receiveFolder`) en rechtermuisknop zonder wachten (`S.inspTurn`, `ctxPick`): nooit eerst op de catalogus wachten voor het menu.
- GEBOUWD 29 december 2026 (niet getest door Fred): ontvangen staat standaard op "always" (beslist door Fred, op voorwaarde dat het geen batterij kost). `send.py` luistert met één `select` zonder klok: daar nooit een timeout of lus van een seconde in zetten. In rust geen `announce`, alleen `refresh` elke minuut. Op de Mac een melding met Aannemen en Weigeren (`Share.askForAttention` > `Notice.swift`). "Laatst gezien": `_remember`/`_away` in `sharing.py`, `toestel/gezien.json`, zonder adressen. Windows: zie `windows/WINDOWS.md`.
- GEBOUWD 29 december 2026 (niet getest door Fred): eigen meldingen (`Notice.swift`). `UNUserNotificationCenter` weigert een app zonder Apple-handtekening altijd (UNErrorDomain 1, zonder vraag aan de gebruiker): niet opnieuw proberen zolang de app ad-hoc getekend is. `NetAccess.swift` kijkt of macOS het lokale netwerk toelaat (`localNetworkDenied`), stap `net` in het welkomstscherm (alleen als de app `askNet` doorgeeft) en `#netbar` (20 seconden: Fred wil niet dat ze blijft staan). Sinds 30 december 2026 (beslist door Fred): niets op het netwerk doen voor `NetAccess.wanted`, dus pas na de eerste keer "Stuur naar…" (`Prefs.netAsked`) of met een netwerkcatalogus; de stap `net` staat alleen nog bij aansluiten bij een team, en `#netbar` komt alleen bij een netwerkcatalogus of `Prefs.sendCount` > 1, hoogstens één keer per week. Aanzetten kan een app niet zelf.
- GEBOUWD 29 december 2026 (niet getest door Fred): "Stuur met Free Space…" in Finder (`NSServices` in `Info.plist`, `sendFromFinder` in `AppDelegate.swift`, `Share.send(files:)`). Een echte deelknop vraagt een uitbreiding en wellicht een Apple-handtekening: niet gebouwd. Windows (Delen en Kopiëren naar): zie `windows/WINDOWS.md`.
- GEBOUWD 29 december 2026 (niet getest door Fred): sturen en ontvangen verkleinen vanzelf naar `#sendpill` zodra het loopt (`sendMoving` in `winSend`); klaar = kort in die melding, een vraag of een fout haalt het venster terug (`sendFine`).
- GEBOUWD 29 december 2026 (niet getest door Fred): voorstel om iets in een project te zetten bij ontvangst (`project_of`, `folder_in`, `_suggest` in `sharing.py`; `Share.findProjects`; veld `freeSpaceProject` in `prepare-upload`, alleen naar een andere Free Space). Fred: alleen als het echt duidelijk is, anders niets vragen. Dus precies één project met die naam en één map die past, nooit een extra vraag, Downloads blijft vooraf gekozen. De tekst van de verzender wordt nooit een pad: `folder_in` kiest uit mappen die er staan.
- GEBOUWD 29 december 2026 (niet getest door Fred): klik op een project opent de map (`projectOpen` in de pagina; volgorde beslist door Fred: eigen computer, aangesloten schijf, SSD, HDD, ook als de kopie daar kleiner is). Bewaren en tags daarom ook in het paneel van Mappen.
- GEBOUWD 29 december 2026: schijven opzoeken altijd via `Volumes.swift` (`getfsstat`, zonder de schijf aan te raken). Nooit `mountedVolumeURLs` of `fileExists` op een netwerkmap: antwoordt de server niet, dan hangt de hoofdthread (wit venster, 40 s door de share `addons`).
- Daarna: test met Freds Windows-laptop. Nog niet: verdergaan met een half bestand, lege mappen.

## Ideeën voor later (niet beginnen zonder dat Fred het vraagt)

- GEBOUWD in 1.1.1 (teaminstellingen `accent` en `accent_text` (letters op die kleur), keuze Free Space of eigen kleur via kleurcode of kleurvenster met pipet, geen afbeelding inladen, `applyAccent` in de pagina, stap `style` in het welkomstscherm): Huisstijl per catalogus (team of alleen): alleen een hoofdkleur, geen eigen logo (het Free Space-logo blijft), via de instellingen en als stap in het welkomstscherm (overslaan = standaard). Fred wil de voortgangsbalk van het kopieervenster blauw laten: geen tweede kleur, `CopyWindow.swift` houdt zijn blauwe verloop (#1636d8 > #2ecdd8). De pagina gebruikt al CSS-variabelen.
- Veiliger kopiëren zoals Wrangle (https://github.com/joennespreuwers/wrangle, van Freds vriend Joenne): `F_FULLFSYNC`, cache leegmaken met `msync` voor het teruglezen, hernoemen zonder overschrijven, naar twee schijven tegelijk, "veilig om te formatteren" pas bij twee kopieën op aparte fysieke schijven, namen vooraf controleren (exFAT/FAT32), hervatten na een crash, een test die een beschadigde kopie nabootst. Joenne vindt het goed dat Wrangle later als motor in Free Space komt (via `--json` of zijn daemon); eerst een tussenlaag voor het kopiëren voorzien.
  - GEBOUWD 19 december 2026 (niet getest door Fred in de app): `Wrangle.swift` (CLI: `wrangle offload --detach --json`, dan `wrangle watch --raw`, stop = `wrangle cancel`), `Offload.runWrangle` alleen voor een hele kaart (selectie = de schijf zelf), backup als tweede `--dest`, `--existing suffix`, `--report none`; controlegetallen uit het verslag naar `HashStore`. In de pagina: `cardInspector` heeft "Hele kaart" (selectie `path: '/'`). Menu "Kopiëren met Wrangle" (`Prefs.useWrangle`, standaard aan). Meegeleverd in `Resources/wrangle` (wrangle + wrangled + LICENSE + `wrangle-NOTICE.txt`), op GitHub de officiële universele 0.4.0 met vaste SHA256 in `release.yml` (bij een nieuwe versie allebei aanpassen); lokaal `WRANGLE_DIR="/Applications/Free Space.app/Contents/Resources/wrangle" bash build.sh` (moet 0.4.0 of nieuwer zijn; in `~/.cargo/bin` stond nog 0.3.3; zonder `WRANGLE_DIR` zit Wrangle niet in de app). Wrangle schrijft altijd `ascmhl` op de bestemming: Fred aanvaardt dat voorlopig (vragen aan Joenne: optie zonder MHL, en een lijst met losse bestanden). Getest met schijfkopieën: twee bestemmingen, stoppen, xxh64 gelijk aan `XXH64.swift`.
  - GEBOUWD 23 december 2026 (niet getest door Fred in de app): al de rest ook via Wrangle 0.4.0 (`Staging.swift`). `Staging.copy` laat Wrangle naar `<schijf>/.freespace-kopie/<UUID>/kopie` kopiëren (`--only`), daarna hernoemt `Offload.run` elk bestand naar zijn plek (`Staging.place`, `RENAME_EXCL`) en gaat de tijdelijke map weg. `plan.json` ernaast; `Staging.recover` (bij het starten en bij elke nieuwe schijf) maakt een onderbroken kopie af. Weigert Wrangle, dan kopieert `copyVerified` zelf. Eigen dienst met `WRANGLE_HOME` = `~/Library/Application Support/Schijfcatalogus/wrangle` (pad kort houden: socket hoogstens 103 tekens). Getest met de echte code in een testapp en schijfkopieën: backup, zelfde naam, RED, camera, stoppen, crash van app en dienst, kaart eruit, verplaatsen.
  - Daarna gepland (Fred akkoord met het idee, nog niet beginnen voor stap 1 goed loopt): festivalproject, vakje bij Nieuw project (standaard uit), `02_MEDIA/<persoon>/Drop N`.
- Lijst met controlegetallen per kaartmap die je met `shasum -c` kan nakijken.
- Festivals/meerdere cameramensen: Free Space herkent bij het inlezen van een kaart van welke camera ze komt en dus van wie, en zet de beelden in het project in de map van die persoon (bv. `Project/Kasper/...`). Herkennen via het serienummer van de camera in de metadata (Nikon EXIF `BodySerialNumber`, RED camera-ID/reel in de clipnaam zoals `A001`, DJI serienummer), met als terugval de kaart zelf (volume-UUID). Koppeling camera > persoon in de teaminstellingen, één keer instellen; onbekende camera: één keer vragen van wie ze is en onthouden. (idee van Fred, 10 december 2026, nog niet gebouwd)
- 360-preview voor de DJI Osmo 360 (.OSV = twee fisheye-HEVC-stromen) met ffmpeg `hstack` + `v360=dfisheye:e` (geparkeerd). Gyroflow (gratis, heeft een CLI) kan nog geen 360 stabiliseren (geparkeerd).
- 360 omzetten na import met OpenOSV (https://github.com/Kemerd/OpenOSV, Apache-2.0, past bij GPL-3): CLI `osvtool` (`probe`, `render --mode equirect|reframe --stab ... --color 709 ...`), stitching + gyro-stabilisatie voor .OSV. Wacht op een Mac-versie: in december 2026 alleen Windows-builds, Mac "preview" (Metal, Apple Silicon). Idee: optionele stap "360 omzetten" na het kopiëren als `osvtool` gevonden wordt, origineel .OSV blijft staan.
- Promotie: korte schermopname + pagina op fredraket.be; sterkste punt is de catalogus voor het hele team, niet alleen het kopiëren.

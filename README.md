<p align="center"><img src="docs/banner.png" alt="Free Space" width="100%"></p>

# Free Space

**Nederlands** · [English below](#english)

**[Bekijk Free Space op fredraket.be](https://fredraket.be/free-space.html)**

Free Space is een gratis catalogus van al je schijven, SD-kaarten en projecten. Je zoekt en bladert door alles wat je ooit hebt opgenomen, ook als de schijf in de kast ligt. Gemaakt door een videomaker, voor videomakers en fotografen. Je gebruikt het alleen, of je deelt één catalogus met je hele team.

## Wat het doet

- **Alles terugvinden.** Elke schijf, kaart en map in één catalogus, met kolommen om te bladeren zoals in de Finder.
- **Zoeken zoals je het onthoudt.** Op naam, op datum ("vestrock augustus", "vorige week"), op plaats ("hulst") en op toestel ("drone", "mavic 3", "iphone"), ook samen: "drone hulst". Verklein de resultaten met jaar, foto of video, toestel, plaats of schijf. Plaats en toestel leest de Mac-app uit de bestanden zelf, zonder internet.
- **SD- en CF-kaarten veilig binnenhalen, met [Wrangle](https://github.com/joennespreuwers/wrangle).** Steek een kaart in, kies "Nieuw project" of "Hele kaart", en elke kopie wordt teruggelezen en gecontroleerd. Met één keuze gaat er meteen een backup naar een tweede schijf. Je ziet per bestand of het al ergens anders staat.
- **Stuur naar…** Bestanden rechtstreeks van Mac naar Windows en terug, op hetzelfde netwerk, versleuteld en zonder cloud. Volgens de open standaard van [LocalSend](https://github.com/localsend/localsend), dus ook naar een toestel met die gratis app. Tussen twee Free Spaces wordt elk bestand teruggelezen en vergeleken.
- **Bekijk op kaart** (Mac-app): al je beelden met een plaats, op Apple Kaarten.
- **Slepen, kopiëren en plakken** tussen schijven en mappen, altijd gecontroleerd. Met Cmd verplaats je.
- **Twee mappen vergelijken** en wat ontbreekt overzetten, ook als een van de schijven in de kast ligt.
- **Melding op je telefoon** via Home Assistant als het kopiëren klaar is.
- **Sterren uit de camera.** Foto's die je in de camera een rating gaf (zoals Lightroom ze leest), kan je filteren bij het binnenhalen.
- **Miniaturen** in de lijst en groot rechts, ook van RAW-foto's en ProRes (via de Mac). Van je Mac en aangesloten schijven live van het bestand.
- **Dubbels vinden**, **waar past een project?**, **bijna volle schijven**, **bewaartermijn per project**, favorieten en tags.
- **Werkt offline.** De Mac-app houdt een kopie bij en geeft wijzigingen door zodra er weer verbinding is.

Alles wat Free Space kan en hoe je het gebruikt, staat in de **[Handleiding](HANDLEIDING.md)**. Wat er per versie veranderd is, staat in **[CHANGELOG.md](CHANGELOG.md)**.

## Kopiëren met Wrangle

De Mac-app kopieert met **[Wrangle](https://github.com/joennespreuwers/wrangle)** van Joenne Spreuwers, een open programma dat gemaakt is om camerakaarten veilig over te zetten. Het zit in de app, je hoeft niets apart te installeren.

- **Elke kopie wordt teruggelezen** van de schijf en vergeleken met het origineel. Pas daarna krijgt het bestand zijn plek.
- **Naar twee schijven tegelijk:** je project en je backup in één keer.
- **Er wordt nooit iets overschreven,** en Free Space wist of formatteert nooit een kaart.
- **Onderbroken?** Sluit de kaart en de schijf opnieuw aan en Free Space maakt de kopie af.
- **Hele kaart:** Wrangle leest de kaart een tweede keer en zet er een map `ascmhl` bij, het bewijs dat ook andere programma's kunnen lezen.

Free Space doet de rest: projectmappen aanmaken, sorteren per camera en onthouden waar alles staat.

## Waarom xxHash64 om te controleren

Kopiëren met de Finder leest de kopie achteraf niet terug. Gaat er onderweg iets mis (een haperende kaartlezer, een slechte kabel, een rot plekje op de schijf), dan merk je dat pas in de montage. Free Space leest daarom elke kopie opnieuw van de schijf en vergelijkt ze met het origineel aan de hand van een controlegetal. Pas als dat klopt, krijgt het bestand zijn echte naam.

Als controlegetal gebruiken we **xxHash64**, niet MD5:

- **Sneller bij grote bestanden.** MD5 haalt op een Mac grofweg een halve tot 1 GB per seconde. Bij grote bestanden van een snelle kaart, zoals RED-clips van een CFexpress-kaart, wordt de berekening dan de rem. xxHash64 is vele keren sneller, zodat de kaart en de schijf de snelheid bepalen.
- **Even betrouwbaar** om kopieerfouten te vinden. Dat MD5 "gekraakt" is, gaat over beveiliging, niet over het vinden van fouten bij het kopiëren.
- **De standaard op de set.** Silverstack, ShotPut Pro en OffShoot (Hedge) gebruiken het ook. Een MHL-rapport uit Free Space kunnen die programma's lezen.

De controlegetallen bewaart Free Space in de catalogus, net als de miniaturen. Er komen dus geen extra bestanden tussen je beelden, behalve als je een hele kaart kopieert (map `ascmhl`). Bij elk bestand zie je rechts wanneer het gecontroleerd is. Moet je beelden met een MHL-rapport bezorgen, bv. aan een klant of montagehuis, dan klik je rechts bij de map op **MHL-rapport maken**. Bij het kopiëren kan je ook meteen kiezen om er een .mhl-bestand bij te zetten.

Daarnaast leest en schrijft Free Space tegelijk: terwijl een stuk weggeschreven wordt, wordt het volgende al gelezen.

## Alleen of met je team

Free Space groeit mee met hoe je werkt:

- **Solo maker.** Installeer de Mac-app en je bent klaar. Je catalogus staat op je eigen Mac. Je hebt geen server, account of internet nodig.
- **Met een team.** Verbind de app met een **Home Assistant-server** of met een **eigen server** (Synology, QNAP, Unraid of Linux met Docker). Dan werkt iedereen in dezelfde catalogus:
  - wat een collega inleest, zie jij ook;
  - je ziet wie er online is;
  - collega's zonder Mac zoeken mee via de webpagina, ook op Windows of hun telefoon.
- **Onderweg.** Ben je niet op kantoor, dan werkt de Mac-app gewoon verder met een eigen kopie. Zodra je terug verbonden bent, worden je wijzigingen doorgestuurd.

Je kan klein beginnen en later een server toevoegen. Je hoeft niets opnieuw in te lezen.

**Bij een team aansluiten gaat in een halve minuut.** De eerste keer dat je Free Space opent, kies je "Aansluiten bij een team". De app zoekt zelf Home Assistant of de server op het netwerk, en neemt de instellingen van het team over: hoe projectmappen heten en welke mappen erin zitten. Een collega kan je ook uitnodigen met een link (menu Free Space › Collega uitnodigen).

## Downloaden

Ga naar **[Releases](https://github.com/fred-raket/free-space/releases/latest)** en download:

- **Mac:** `FreeSpace-mac.dmg`. Open het en sleep Free Space naar Apps.
  De eerste keer zegt macOS dat de app niet geopend kan worden, omdat ze niet bij Apple geregistreerd is. Ga dan naar Systeeminstellingen, Privacy en beveiliging, en klik onderaan op **Open toch**. Dat hoeft maar één keer.
- **Windows:** `FreeSpace-windows.zip`. Pak uit, zet de hele map op een vaste plek en dubbelklik op `FreeSpace.exe`. Free Space opent in een eigen venster en blijft klaarstaan bij de klok.
  Krijg je een blauwe melding van Windows, klik dan op **Meer informatie** en **Toch uitvoeren**.

## Kies hoe je het gebruikt

| Situatie | Wat je installeert |
|---|---|
| **Alleen een Mac** | De Mac-app. Bij de eerste start staat er meteen een catalogus "Mijn schijven" op je Mac. Geen server nodig. |
| **Home Assistant** (thuis of klein team) | De add-on op Home Assistant, plus de Mac-app op elke Mac. |
| **Server met Docker** (Synology, QNAP, Unraid, Linux) | De container, plus de Mac-app op elke Mac. Collega's zonder Mac gebruiken de webpagina. |
| **Windows** | Eigen programma (`FreeSpace.exe`), de losse versie (Python) of een server met Docker. Een schijf inlezen doe je in het venster zelf. |

### Mac-app zelf bouwen (voor ontwikkelaars)

Gewoon gebruiken? Download de app hierboven. Zelf bouwen kan ook. Nodig: macOS 12 of nieuwer en de Command Line Tools van Apple (`xcode-select --install`).

```bash
git clone https://github.com/fred-raket/free-space.git
cd free-space/mac
bash build.sh
open "build/Free Space.app"
```

De app staat in de menubalk en in het Dock. Sleep `build/Free Space.app` naar je map Apps als je wil.

### Home Assistant

1. Instellingen, Add-ons, Add-on Store, menu rechtsboven, **Repositories**.
2. Voeg toe: `https://github.com/fred-raket/free-space`
3. Installeer **Free Space** en start de add-on. Ze verschijnt in de zijbalk.
4. In de Mac-app: Catalogus, Catalogus toevoegen, "Op een server of Home Assistant", adres `http://<home-assistant>:8099`.

Nieuwe versies verschijnen gewoon als update in Home Assistant.

### Server met Docker

```bash
git clone https://github.com/fred-raket/free-space.git
cd free-space/docker
docker compose up -d
```

Daarna surf je naar `http://<adres-van-de-server>:8099`. Wil je mappen van de server zelf laten indexeren, koppel ze dan in `docker-compose.yml` onder `/media` (voorbeeld staat erin).

### Zonder app, met Python (voor ontwikkelaars)

Installeer [Python 3](https://www.python.org/downloads/) en dubbelklik in de map `standalone` op `start-windows.bat` (Windows) of `start-mac.command` (Mac). De catalogus opent in je browser op `http://localhost:8099`. Collega's in hetzelfde netwerk kunnen meekijken via de naam of het adres van jouw computer.

## Mappen in deze repository

| Map | Inhoud |
|---|---|
| `free_space/` | De catalogus-server en webpagina (Python, geen extra pakketten nodig). Is tegelijk de Home Assistant-add-on. |
| `mac/` | De Mac-app (Swift). |
| `docker/` | Container voor een server zonder Home Assistant. |
| `standalone/` | Startscripts voor Windows en Mac zonder app. |
| `windows/` | Het opstartprogramma voor FreeSpace.exe. |
| `.github/workflows/` | Bouwt bij elke nieuwe Release automatisch de Mac- en Windows-download. |

## Licentie

Free Space is vrije software onder de **GNU General Public License v3.0** (zie `LICENSE`). Je mag het gratis gebruiken, aanpassen en verder verspreiden. Wie een aangepaste versie verspreidt, moet die ook onder de GPL-3.0 en met de broncode beschikbaar stellen.

Gemaakt door [Fred Raket](https://fredraket.be).

Free Space kopieert met [Wrangle](https://github.com/joennespreuwers/wrangle) van Joenne Spreuwers (Mozilla Public License 2.0), dat ongewijzigd in de Mac-app zit. De broncode van Wrangle staat op GitHub en [crates.io](https://crates.io/crates/wrangle).

De plaatsnamen komen van [GeoNames](https://www.geonames.org) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)).

Het logo is gebaseerd op het icoon `harddisk` uit [Material Design Icons](https://pictogrammers.com/library/mdi/) (Apache-licentie 2.0).

---

<a name="english"></a>
# Free Space (English)

**[See Free Space on fredraket.be](https://fredraket.be/free-space-en.html)**

Free Space is a free catalogue of all your drives, SD cards and projects. Search and browse everything you ever shot, even when the drive is on the shelf. Made by a videographer, for videographers and photographers. Use it on your own, or share one catalogue with your whole team.

## Features

- **Find everything.** Every drive, card and folder in one catalogue, with Finder-style columns.
- **Search the way you remember.** By name, by date, by place ("hulst") and by device ("drone", "mavic 3", "iphone"), or combined: "drone hulst". Narrow the results by year, photo or video, device, place or drive. The Mac app reads place and device from the files themselves, without internet. Dates are understood in Dutch for now.
- **Safe card offload, powered by [Wrangle](https://github.com/joennespreuwers/wrangle).** Insert a card, choose "New project" or the whole card, and every copy is read back and verified. One choice adds a backup to a second drive. You see per file whether it already exists elsewhere.
- **Send to…** Files straight from Mac to Windows and back, on the same network, encrypted and without the cloud. It follows the open standard of [LocalSend](https://github.com/localsend/localsend), so it also works with devices running that free app. Between two copies of Free Space every file is read back and compared.
- **View on a map** (Mac app): all your footage with a location, on Apple Maps.
- **Drag, copy and paste** between drives and folders, always verified. Hold Cmd to move.
- **Compare two folders** and copy what is missing, even when one of the drives is on the shelf.
- **Notification on your phone** via Home Assistant when copying is done.
- **In-camera ratings.** Filter on the star ratings you gave in camera (as Lightroom reads them) while offloading.
- **Thumbnails** in the list and large on the right, including RAW photos and ProRes (via the Mac). Live from the file for your Mac and connected drives.
- **Find duplicates**, **where does a project fit?**, **nearly full drives**, **retention per project**, favourites and tags.
- **Works offline.** The Mac app keeps a copy and syncs changes when you are back online.

A full user guide (in Dutch) is in **[HANDLEIDING.md](HANDLEIDING.md)**. What changed per version is in **[CHANGELOG.md](CHANGELOG.md)** (Dutch).

## Copying with Wrangle

The Mac app copies with **[Wrangle](https://github.com/joennespreuwers/wrangle)** by Joenne Spreuwers, an open source tool built for offloading camera cards. It is bundled with the app, so there is nothing extra to install.

- **Every copy is read back** from the drive and compared with the original. Only then does the file get its place.
- **Two drives at once:** your project and your backup in one go.
- **Nothing is ever overwritten,** and Free Space never erases or formats a card.
- **Interrupted?** Reconnect the card and the drive, and Free Space finishes the copy.
- **Whole card:** Wrangle reads the card a second time and adds an `ascmhl` folder, proof that other tools can read too.

Free Space does the rest: creating project folders, sorting per camera and remembering where everything is.

## Why xxHash64

Copying in the Finder never reads the copy back. Free Space re-reads every copy from the drive and compares it with the original using a checksum; only then does the file get its real name. We use **xxHash64** instead of MD5: MD5 manages roughly 0.5 to 1 GB per second on a Mac, which becomes the bottleneck with large files from fast cards (RED clips on CFexpress, for example). xxHash64 is many times faster, just as reliable for catching copy errors, and the standard in Silverstack, ShotPut Pro and OffShoot (Hedge), which can read an MHL report from Free Space. Reading and writing also happen at the same time. Checksums are stored in the catalogue (like thumbnails), so no extra files end up next to your footage (except the `ascmhl` folder when you copy a whole card); click **MHL-rapport maken** on a folder when you need a report for a client.

## Solo or with your team

- **Solo creator.** Install the Mac app and you are done. Your catalogue lives on your own Mac. No server, account or internet needed.
- **Team.** Connect the app to a **Home Assistant server** or **your own server** (Synology, QNAP, Unraid or Linux with Docker). Everyone works in the same catalogue:
  - what a colleague indexes, you see too;
  - you see who is online;
  - colleagues without a Mac search via the web page, also on Windows or their phone.
- **On the road.** Away from the office, the Mac app keeps working on its own copy and sends your changes as soon as you are connected again.

Start small and add a server later. Nothing needs to be indexed again.

**Joining a team takes half a minute.** The first time you open Free Space, choose "Join a team". The app finds Home Assistant or the server on your network and takes over the team settings: how project folders are named and which folders go inside. A colleague can also invite you with a link (menu Free Space › Invite a colleague).

## Download

Go to **[Releases](https://github.com/fred-raket/free-space/releases/latest)**:

- **Mac:** `FreeSpace-mac.dmg`. Open it and drag Free Space to Applications. The first time, macOS blocks the app because it is not registered with Apple: go to System Settings, Privacy & Security, and click **Open Anyway** (only once).
- **Windows:** `FreeSpace-windows.zip`. Unzip, keep the whole folder together and double-click `FreeSpace.exe`; Free Space opens in its own window and stays ready next to the clock. If Windows SmartScreen warns you, click **More info** and **Run anyway**.

## Choose your setup

| Situation | What to install |
|---|---|
| **Just a Mac** | The Mac app. On first launch it creates a catalogue "Mijn schijven" on your Mac. No server needed. |
| **Home Assistant** | The add-on, plus the Mac app on every Mac. |
| **Server with Docker** (Synology, QNAP, Unraid, Linux) | The container, plus the Mac app on every Mac. Others use the web page. |
| **Windows** | Its own program (`FreeSpace.exe`), the standalone version (Python) or a Docker server. You index a disk in the window itself. |

Build the Mac app: `cd mac && bash build.sh` (needs macOS 12+ and `xcode-select --install`).
Home Assistant: add `https://github.com/fred-raket/free-space` as an add-on repository.
Docker: `cd docker && docker compose up -d`, then open `http://<server>:8099`.
Windows: install Python 3 and double-click `standalone/start-windows.bat`.

The interface is in Dutch for now. Translations are welcome.

## License

Free Space is free software under the **GNU General Public License v3.0** (see `LICENSE`). You may use, modify and share it for free. If you distribute a modified version, it must also be under GPL-3.0 with its source code available.

Made by [Fred Raket](https://fredraket.be).

Copying is done with [Wrangle](https://github.com/joennespreuwers/wrangle) by Joenne Spreuwers (Mozilla Public License 2.0), bundled unmodified in the Mac app. Its source code is on GitHub and [crates.io](https://crates.io/crates/wrangle).

Place names come from [GeoNames](https://www.geonames.org) ([CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)).

The logo is based on the `harddisk` icon from [Material Design Icons](https://pictogrammers.com/library/mdi/) (Apache License 2.0).

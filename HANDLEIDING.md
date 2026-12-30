# Handleiding Free Space

Free Space houdt bij wat er op al je schijven, SD-kaarten en projecten staat. Je zoekt en bladert erdoor, ook als de schijf in de kast ligt. Deze handleiding legt uit wat alles doet.

## Inhoud

1. [Hoe het in elkaar zit](#1-hoe-het-in-elkaar-zit)
2. [Het venster](#2-het-venster)
3. [Schijven inlezen](#3-schijven-inlezen)
4. [SD- en CF-kaarten binnenhalen](#4-sd--en-cf-kaarten-binnenhalen)
5. [Zoeken en bladeren](#5-zoeken-en-bladeren)
6. [Projecten](#6-projecten)
7. [Miniaturen](#7-miniaturen)
8. [Plaats en opruimen](#8-plaats-en-opruimen)
9. [Catalogi en werken zonder verbinding](#9-catalogi-en-werken-zonder-verbinding)
10. [Instellingen](#10-instellingen)
11. [Veelgestelde vragen](#11-veelgestelde-vragen)

---

## 1. Hoe het in elkaar zit

- **De catalogus** is een lijst van alle mappen en bestanden op je schijven: namen, groottes, datums, en bij video de lengte, resolutie en codec. Free Space kopieert geen bestanden naar de catalogus, alleen die gegevens. Een catalogus van tientallen schijven is daardoor maar enkele honderden MB groot.
- **Alleen of met een team.** De catalogus kan op drie plaatsen staan:
  - **Alleen op je Mac**, voor de solo maker. Je hebt geen server nodig.
  - **Op Home Assistant**, voor thuis of een klein team.
  - **Op een eigen server met Docker** (Synology, QNAP, Unraid of Linux), voor een team.

  Met Home Assistant of een server werkt iedereen in dezelfde catalogus. Wat een collega inleest, zie jij ook. Wie geen Mac heeft, zoekt mee via de webpagina. Je kan alleen beginnen en later een server toevoegen. Hoe je dat doet, staat in [deel 9](#9-catalogi-en-werken-zonder-verbinding).
- **De Mac-app** leest schijven en kaarten in, kopieert kaarten naar projecten, maakt miniaturen en toont de catalogus.
- **De webpagina** toont dezelfde catalogus in elke browser, ook op Windows of een telefoon.

## 2. Het venster

![De startpagina van Free Space](docs/startpagina.png)

- **Links (zijbalk):** al je schijven, in groepen:
  - **Aangesloten:** wat nu aan je Mac hangt, met een groen bolletje. Hier staan de knop voor miniaturen en de uitwerpknop.
  - **Kaarten:** SD- en CF-kaarten die nu in je Mac zitten.
  - **SSD**, **HDD** en **Intern · Mac**.
  Bij elke schijf zie je een balk die toont hoe vol ze is.
- **Midden:** kolommen zoals in de Finder. Klik op een map om erin te gaan.
- **Rechts:** details van wat je aanklikte: grootte, datum, videogegevens, en op welke andere schijven hetzelfde bestand nog staat.
- **Bovenaan:** de zoekbalk en de tabbladen **Mappen**, **Projecten** en **Dubbel**.
- **Startpagina ("Lost in space?"):** een grote zoekbalk, snelknoppen en onderaan de totalen van je catalogus.

![Een schijf geopend: links de schijven, in het midden de mappen, rechts de details](docs/schijf.png)

## 3. Schijven inlezen

**Automatisch.** Steek een schijf in. De eerste keer vraagt Free Space in welke catalogus ze moet, of het een SSD of HDD is, en of er miniaturen gemaakt moeten worden. Daarna wordt ze elke keer vanzelf ingelezen als je ze insteekt.

**Zelf starten.** Klik in de pagina op **Schijf indexeren** en kies de schijf, of gebruik het menu van Free Space in de menubalk.

**Per schijf instellen** (menubalk, Aangesloten schijven, de schijf):
- **Automatisch**, **Eerst vragen** of **Nooit** inlezen.
- **Miniaturen maken na het indexeren** aan of uit.

**Wijzigingen in de Finder volgen.** Kopieer, verwijder of hernoem je iets op een aangesloten schijf, dan leest Free Space ze opnieuw in zodra het anderhalve minuut stil is.

**Je Mac zelf.** In het menu, of rechts als je in de zijbalk op je Mac klikt: **Mac nu bijwerken**. Bij **Deze Mac** kies je de naam van je Mac en in welke catalogus ze bijgehouden wordt. Je kan ook kiezen om je Mac één keer per dag bij te werken, als hij aan de lader hangt.

**Uitwerpen.** Klik op het uitwerpteken naast de schijf in de zijbalk. Gebruikt een programma de schijf nog, dan zegt Free Space dat.

## 4. SD- en CF-kaarten binnenhalen

Steek een kaart in en Free Space toont ze meteen, in kolommen per map en met een lijn tussen elke opnamedag.

**Wat je ziet bij elk bestand**
- **Bolletje:** groen = staat al op een HDD, blauw = staat op een SSD of je Mac, rood = staat nog nergens anders.
- **Sterren** die je in de camera gaf, zoals Lightroom ze leest (Canon, Sony, Nikon). Een **slotje** als het bestand in de camera beveiligd is.
- **Hoe vol de kaart is**, in de zijbalk.

**Filteren** (bovenaan bij de kaart)
- **Nog niet gebackupt:** toont alleen bestanden die nog nergens anders staan.
- **Alles, ★1+, ★2+ … ★5, Beveiligd:** filter op de sterren uit de camera.

**Selecteren**
- Klik, **Shift**-klik voor een reeks, **Cmd**-klik voor losse bestanden.
- **Cmd+A** selecteert alle bestanden die het filter toont.
- **Spatiebalk:** grote voorvertoning zoals in de Finder. Blader met de pijltjes.

**Kopiëren** (knoppen rechts, rechtsklik, slepen, of Cmd+C en Cmd+V)
- **Nieuw project…:** maakt een projectmap met de datum van de opnames (bv. `260927_projectnaam`) of met een projectnummer dat je zelf invult (bv. `26123_projectnaam`, zie Projectmappen), en je eigen mapindeling, en kopieert de bestanden in de juiste map.
- **Toevoegen aan bestaand project…:** kies een project uit de catalogus.
- **Locatie 1 en locatie 2:** in het venster Nieuw project kies je met twee knoppen waar het project komt. Locatie 2 is de backup en mag leeg blijven. Allebei een map naar keuze, op een schijf of op je Mac, maar niet op dezelfde schijf. Je ziet meteen hoeveel plaats er vrij is.
- **Submap per camera:** zet bij de instellingen, stap Projectmappen, onder "Bestanden van de kaart komen in" het vakje **met een submap per camera** aan. Elk bestand komt dan in een map met de naam van de camera waarmee het gemaakt is, bv. `02_MEDIA/Canon EOS R6 Mark III`. Free Space leest de camera uit het bestand zelf (foto's, Canon-, Nikon-, DJI- en Sony-video, RED-clips per cameraletter), niet uit de kaart, want een kaart zit niet altijd in dezelfde camera. Twee camera's van hetzelfde model krijgen het einde van hun serienummer erbij. Is de camera niet te lezen, dan komt het bestand in een map met de naam van de kaart. Dit werkt bij Nieuw project en bij Toevoegen aan bestaand project.
- Eigen bestemmingen, zoals "Vakantiefoto's", met een submap per opnamedag.
- **Hele kaart:** klik in de zijbalk op de kaart zelf. Rechts staat dan **Hele kaart** met dezelfde knoppen. De kaart komt als één map met haar naam in het project, met de mappen zoals op de kaart. Dit gebeurt met [Wrangle](https://github.com/joennespreuwers/wrangle) van Joenne Spreuwers: naar de schijf en de backup tegelijk, elke kopie teruggelezen en de kaart een tweede keer gelezen. Het kopieervenster zegt "veilig om te formatteren" als er twee gecontroleerde kopieën op aparte schijven staan. Wrangle zet een map `ascmhl` bij de kaartmap. Uitzetten: menu **Kopiëren met Wrangle**.
- **Voortgang:** tijdens het kopiëren staat er een rondje bij de schijf in de zijbalk en een regel onderaan. Klik erop voor het kopieervenster. Is de kopie klaar, dan wordt het venster groen en sluit het na 15 seconden vanzelf; na een hele kaart of een fout blijft het staan. Het venster zelf sluiten verbergt het alleen; stoppen doe je met **Stoppen**.
- **Backup op een tweede schijf:** kies locatie 2 bij Nieuw project, of vink het aan bij Toevoegen aan project en kies de schijf. Eerst gaat alles naar het project, daarna in dezelfde mappen naar de backup-schijf, vanaf de eerste kopie. De kaart mag er dan al uit. De backup wordt ook gecontroleerd.

**Veilig kopiëren**
- Elk bestand wordt tijdens het kopiëren gehasht en daarna opnieuw van de schijf gelezen en vergeleken met een controlegetal (xxHash64, de standaard van Silverstack en ShotPut). Pas als dat klopt, krijgt het zijn echte naam. Waarom xxHash64 en niet MD5: dat is vele keren sneller bij grote bestanden, zoals RED-clips, en even betrouwbaar (zie de [README](README.md#waarom-xxhash64-om-te-controleren)).
- De **controlegetallen** gaan naar de catalogus, net als de miniaturen. Er komen dus geen extra bestanden tussen je beelden. Rechts bij een bestand zie je wanneer en door wie het gecontroleerd is.
- **MHL-rapport op vraag:** rechts bij een map, **MHL-rapport maken**. Dan komt er een .mhl-bestand in die map, bv. om mee te geven aan een klant of montagehuis. Of zet bij het kopiëren het vinkje **Zet een controlebestand (MHL) bij de beelden** aan. Wil je dat vinkje standaard aan, zet dan in het menu **MHL-bestand bij elke kopie** aan; dat geldt ook voor slepen en plakken.
- **Wrangle:** het kopiëren zelf gebeurt met [Wrangle](https://github.com/joennespreuwers/wrangle) van Joenne Spreuwers, dat in de app zit. Tijdens het kopiëren staat er een verborgen map `.freespace-kopie` op de schijf. Pas als alles gecontroleerd is, krijgen de bestanden hun plek en gaat die map weg.
- **Onderbroken?** Valt de Mac uit of gaat de kaart er te vroeg uit, sluit dan alles opnieuw aan: Free Space maakt de kopie vanzelf af en geeft een melding.
- Bestanden die er al staan, worden overgeslagen. Bij een andere versie met dezelfde naam komt er een extra map, zodat er nooit iets overschreven wordt.
- RED-mappen (`.RDC`) blijven heel.
- Een venster toont de voortgang: hoeveel er gekopieerd is, de snelheid, de resterende tijd en de laatste gecontroleerde bestanden. Meteen na het kopiëren krijgen de bestanden op de kaart hun bolletje, en de kopieën verschijnen met het label "nieuw".
- **Melding op je telefoon:** vink in het kopieervenster "Melding op mijn telefoon" aan. Home Assistant stuurt dan een melding als het klaar is, naar de persoon met dezelfde naam als de gebruiker in Free Space. Welke telefoon dat is, zie en kies je in het menu bij **Melding op je telefoon…**. Dit werkt alleen met een catalogus op Home Assistant.

**Na het uitwerpen** verdwijnt de kaart uit Free Space. Je ziet dus nooit bestanden van een kaart die er niet in zit. De sterren en miniaturen blijven bewaard bij de kopieën.

## 5. Zoeken en bladeren

- **Zoeken** in alle schijven tegelijk, op naam van bestand of map. Typ meerdere woorden om verder te verfijnen.
- **Zoeken op plaats:** typ "hulst" of "hulst mei 2026". Onder de resultaten op naam staat dan "Gemaakt in Hulst", met de mappen waar beelden van die plaats in zitten. Dat werkt voor bestanden met GPS (iPhone, DJI-foto's, dronevideo's met een .SRT ernaast), nadat de schijf één keer ingelezen is met de Mac-app.
- **Zoeken op toestel:** typ "drone", "mavic 3", "dji o4", "o3", "fpv", "osmo", "iphone" of "canon", ook samen met een plaats of datum ("drone hulst", "mavic mei 2026"). Geëxporteerde video's hebben die gegevens meestal niet meer.
- **Bekijk op kaart (Mac-app):** menu **Kaart**. Elke bol is een plek met beelden. Klik erop om in te zoomen; rechts zie je de beelden, en met een klik springt Free Space naar de map. Bovenaan kies je soort, jaar en satelliet.
- **Verkleinen:** met de keuzes boven de resultaten (jaar, foto of video, toestel, plaats, schijf). "Wissen" zet alles terug.
- **Suggesties:** vanaf 5 letters zie je boven de resultaten hoogstens drie projecten of schijven die je wellicht bedoelt. Past er niets, dan zie je niets.
- **Zoeken op datum:** typ gewoon "vestrock augustus", "16 aug 2025", "gisteren", "vorige week", "zomer 2025", "mei tot juli" of "video's van juni". Boven de resultaten zie je welke periode Free Space begrepen heeft; daar kies je ook een ander jaar of **Alleen op naam zoeken**.
- **Bladeren** in kolommen. Sleep de lijn tussen twee kolommen om ze breder te maken. Dubbelklik op de lijn om ze passend te maken.
- **Rechts** zie je bij een bestand op welke andere schijven het nog staat (zelfde naam en grootte).
- **Toon wat al gebackupt is** (bij een SSD of je Mac): toont met een bolletje of een bestand ook op een HDD staat.
- **Beeldjes en datum** staan in de lijst, zoals in de Finder. Van je Mac en van aangesloten schijven komen de beeldjes live van het bestand.
- **Rechtsklik** op een bestand of map: Toon in Finder, Kopiëren, Plakken, Naam wijzigen (alleen als de schijf aangesloten is).

**Slepen, kopiëren en plakken** (in de Mac-app)
- Sleep bestanden of mappen naar een map, naar de lege ruimte in een kolom (dan komen ze in de map van die kolom), of naar een schijf in de zijbalk.
- Gewoon slepen kopieert, gecontroleerd met xxHash64. Met **Cmd** verplaats je: op dezelfde schijf meteen, naar een andere schijf eerst kopiëren en controleren, daarna gaan de originelen naar de prullenbak.
- **Cmd+C** kopieert de selectie, **Cmd+V** plakt in de map die open staat. Je kan ook plakken wat je in de Finder kopieerde, en omgekeerd.
- Hangt een schijf niet aan de Mac, dan vraagt een venster om ze aan te sluiten. Daarna gaat het vanzelf verder.
- Er wordt nooit iets overschreven.

**Je eigen pc** (Windows)

Links onder Intern staat deze pc met je eigen mappen. Klik erop om te bladeren. Rechts kies je welke mappen meedoen. In een catalogus alleen op deze pc worden ze elke dag vanzelf ingelezen, zodat je ze ook vindt met zoeken. In een teamcatalogus zie alleen jij ze, tenzij "Computers inlezen en overal tonen" aan staat en je zelf op "Deze pc inlezen" klikt: dan ziet iedereen in de catalogus de namen van je mappen en bestanden.

**Stuur naar…** (Mac-app en Windows)
- Met de knop bovenaan, of met de rechtermuisknop op een bestand, map of selectie van een aangesloten schijf. Zo stuur je rechtstreeks naar een ander toestel op hetzelfde netwerk: een Mac, pc of telefoon.
- Op Windows ook vanuit Verkenner: rechtermuisknop, **Kopiëren naar**, **Free Space**. Uitzetten kan in het menu Free Space. Heel veel bestanden? Kies dan de map.
- Op het andere toestel moet Free Space of de gratis app LocalSend open staan.
- De eerste keer vraagt macOS of Free Space toestellen op je netwerk mag vinden: klik op **Sta toe**, anders werkt sturen en ontvangen niet. Ontvangen kan je vanaf dan ook. Wie Stuur naar… nooit opent en een catalogus alleen op de eigen Mac heeft, krijgt die vraag niet, en is ook niet zichtbaar voor anderen. Na een update kan macOS het opnieuw vragen: klik dan weer op **Sta toe**. Zie je geen vraag, zet Free Space dan uit en weer aan bij Systeeminstellingen, Privacy en beveiliging, Lokaal netwerk.
- Zodra het andere toestel aanneemt, verkleint het venster naar een melding onderaan met de voortgang. Je kan gewoon verder werken, ook met het venster van Free Space dicht. Alleen helemaal stoppen of de computer uitzetten breekt het sturen af. Klik op de melding om het venster terug te halen. Gaat er iets mis, dan komt het vanzelf terug.
- Komt het uit een project dat jij ook hebt, op een schijf die nu aangesloten is, dan kan je bij het aannemen meteen de juiste map in dat project kiezen, bv. muziek of Assets. Is het niet duidelijk, dan stelt Free Space niets voor.
- Vanuit Finder: selecteer bestanden of mappen, klik met de rechtermuisknop en kies "Stuur met Free Space…" (soms onder Voorzieningen).
- Zolang Free Space draait, ook met het venster dicht, zien toestellen op hetzelfde netwerk de naam van je computer. In het venster kan je ook kiezen voor alleen met een open venster of nooit; dat laatste is het best op een openbare wifi. Free Space vraagt altijd eerst of je iets aanneemt. Op de Mac komt die vraag als een melding met Aannemen en Weigeren als je met iets anders bezig bent. Slaapt de computer of is Free Space helemaal gestopt, dan kan niemand je iets sturen. Bij die vraag kies je ook waar het komt: Downloads of zelf een map kiezen. Het keuzevenster opent in de map van de vorige keer.

**Twee mappen vergelijken** (tabblad Dubbel)
- Klik op **Twee mappen vergelijken**, op **Vergelijk** bij een project, of op **Vergelijk met een andere map…** rechts bij een map. Kies de mappen in de Finder, of zoek op naam (ook voor schijven in de kast). Een map die je in de Finder kiest, wordt rechtstreeks van de schijf gelezen: ze hoeft niet in de catalogus te staan, bv. een map op je bureaublad of op een schijf die je nooit ingelezen hebt.
- De twee mappen staan naast elkaar: rood ontbreekt aan de andere kant, geel heeft dezelfde naam maar een andere grootte.
- Wat ontbreekt, staat aangevinkt. Vink uit wat niet mee moet en klik op **… naar rechts** of **… naar links**. Daarvoor moeten beide schijven aangesloten zijn.

## 6. Projecten

Free Space herkent projectmappen aan de datum vooraan: `260927_projectnaam`, `20260927_projectnaam` en `2026-09-27 projectnaam` werken allemaal.

Werken jullie met projectnummers (bv. `26123_projectnaam` of `P0042 projectnaam`)? Kies dan bij de instellingen "Een projectmap begint met: Een projectnummer", of klik op **Toon een bestaande projectmap…** en kies er een in Finder. Free Space leest dan zelf hoe de naam opgebouwd is (nummer of datum, en het teken ertussen) en neemt de mappen erin over. Je ziet wat het begrepen heeft en kan het nog aanpassen. Daarna:
- vul je bij **Nieuw project** het projectnummer zelf in, met de naam in een apart veld;
- herkent de catalogus alle mappen die zo beginnen als project. Als datum telt dan de datum van de map. Mappen met een datum vooraan blijven ook projecten.

- **Tabblad Projecten:** alle projecten, gesorteerd op projectdatum (nieuwste bovenaan), laatst gewijzigd, grootte of naam. Klik op een project en je zit in de map ervan, eerst op je eigen computer, anders op een aangesloten schijf, dan een SSD en dan een HDD.
- **Rechts bij een project:**
  - **Project staat op:** alle schijven met dit project. Met **Openen** ga je naar de map op die schijf.
  - **Tijdlijn:** wanneer het project op welke schijf verscheen, verhuisde of verdween.
  - **Bewaren:** onbeperkt, of 3 maanden tot 5 jaar.
  - **Favoriet** (ster) en **tags**, zoals "klant" of "familie". Filter op tags bovenaan de lijst.
- **Verwijderd:** projecten die van al je schijven verdwenen zijn, met de datum. Na een jaar worden ze vergeten.
- **Mapindeling** voor nieuwe projecten stel je in via het menu **Mapstructuren voor projecten…** of **Teaminstellingen**: apart voor video en foto. Je kan Video of Foto uitzetten, en eigen soorten toevoegen (bv. Audio of Drone) met hun eigen mappen.
- **Hernoem je een projectmap** via rechtsklik in Free Space, dan gaan de bewaartermijn, favoriet en tags mee.

## 7. Miniaturen

- Free Space maakt op je Mac een kleine afbeelding van elke foto en video.
- Het werkt voor alles wat de Finder kan tonen: JPG, HEIC, RAW (CR2, CR3, ARW, NEF, DNG …), MP4, MOV, ProRes, H.265, MXF, PSD. Voor BRAW en R3D maakt Free Space nog geen miniaturen.
- Bij video neemt Free Space een beeld op 10 procent van de clip, zodat je geen zwarte beelden krijgt.
- **Starten:** het groene knopje naast een aangesloten schijf, of **Miniaturen maken** rechts. Het knopje toont hoe ver het is. Een grijs vinkje betekent dat alles klaar is.
- Alleen bestanden zonder miniatuur worden gemaakt, dus een tweede keer gaat snel.
- Miniaturen zijn klein (ongeveer 15 KB) en gaan naar de catalogus, zodat collega's ze ook zien.
- Bij een kaart verschijnen de eerste beeldjes al na een paar seconden.
- Van je Mac worden geen miniaturen bewaard: die toont de Mac-app live van het bestand, net als bij een schijf die aangesloten is maar nog geen miniatuur heeft.

## 8. Plaats en opruimen

Op de startpagina:
- **Waar past een project?** Al je SSD's, met de meeste vrije plaats bovenaan.
- **Bijna vol:** schijven die voor meer dan 90 procent vol zijn.
- **Wat staat er dubbel?** Bestanden die op meerdere schijven staan, per schijf te bekijken.
- **Lang niet gezien:** schijven die al meer dan 3 maanden niet ingelezen zijn.
- **Mag weg:** projecten waarvan de bewaartermijn voorbij is, met hun grootte en de schijven waar ze op staan. Free Space wist zelf nooit iets.

## 9. Catalogi en werken zonder verbinding

**De eerste keer: het welkomstscherm.** Bij de eerste start vraagt Free Space in een paar stappen hoe je werkt:
- **Nieuw beginnen:** je naam en die van je Mac, alleen op deze Mac of met een team, hoe je projectmappen heten (bv. `261202_projectnaam`) en welke mappen erin komen. De mappen kan je ook laten overnemen uit een bestaand project. Op het einde kies je of schijven en kaarten vanzelf ingelezen worden, en of er bij elke kopie een controlebestand (MHL) bij je beelden komt.
- **Aansluiten bij een team:** de app zoekt Home Assistant of de server op het netwerk. Je kan ook het adres invullen of de uitnodigingslink van een collega gebruiken. Je neemt dan de instellingen van het team over.

Later aanpassen: menu **Free Space › Teaminstellingen** (Cmd + ,; bij een catalogus die alleen op je Mac staat heet het **Projectinstellingen**), of onderaan de webpagina op **Instellingen**. Opnieuw beginnen kan via **Free Space › Welkomstscherm opnieuw tonen**.

**Huisstijl.** Bij de instellingen (en in het welkomstscherm) kies je de kleur van je catalogus: knoppen, selectie en balken krijgen die kleur. Kies "Kleur van Free Space" of "Eigen kleur". Een eigen kleur typ je als kleurcode (bv. `#FF6A00`), of klik op het kleurvakje: in het kleurvenster neem je met het pipet een kleur van je scherm, bv. uit je logo of website die je even openzet. Daaronder kies je de kleur van de letters op die kleur, bv. op de knoppen: automatisch, wit, zwart of een eigen kleur. Bij **Achtergrond** kies je "Donker van Free Space" of een eigen kleur, op dezelfde manier. Bij een lichte achtergrond worden de letters vanzelf donker, en in de Mac-app krijgt de balk bovenaan dezelfde kleur. Het logo en de voortgangsbalk van het kopieervenster veranderen niet.

**Teaminstellingen** staan in de catalogus zelf, dus op Home Assistant of de server. Verandert iemand de mapstructuur, dan krijgt iedereen die automatisch.

**Macs in de catalogus.** Bij Teaminstellingen staat **Macs inlezen en overal tonen**, standaard uit. Zo ziet in een team niemand de Mac van een collega. Je eigen Mac zie je wel, live in de app onder "Intern · eigen Mac": bladeren, beeldjes, slepen en plakken werken gewoon, maar hij telt niet mee bij zoeken. Werk je alleen en wil je je Mac ook op je telefoon of in Home Assistant doorzoeken, zet het dan aan. Een catalogus die alleen op je Mac staat, leest je Mac altijd in.

**Een collega uitnodigen:** menu **Free Space › Collega uitnodigen**. Er staat dan een bericht met een link en het adres op je klembord, klaar om te plakken in een mail of bericht.

**Home Assistant kreeg een ander adres?** Op het scherm "niet bereikbaar" staat de knop **Automatisch zoeken**, en hetzelfde vind je in het menu **Catalogus › … zoeken op het netwerk**. Free Space zoekt dan in je hele netwerk en toont wat het vindt, met de namen van de schijven erbij, zodat je ziet welke de juiste is. Gebruik liefst `homeassistant.local` als adres: dat blijft werken als het IP-adres verandert.

**Catalogus toevoegen** (menu Catalogus):
- **Op deze Mac:** alleen voor jou, geen server nodig.
- **Op een server of Home Assistant:** vul het adres in, bv. `http://homeassistant.local:8099`.

Je kan meerdere catalogi hebben, bv. Thuis en Werk, en bovenaan in het venster wisselen.

**Op deze Mac werken, ook zonder verbinding** (Catalogus, Huidige catalogus bewerken):
- Free Space houdt een kopie van de catalogus op je Mac bij en werkt daarmee, ook onderweg.
- Wat je wijzigt (inlezen, tags, bewaartermijn …), gaat in een wachtrij. Zodra de server of Home Assistant weer bereikbaar is, geeft Free Space het door en haalt het de wijzigingen van collega's op.
- De statusregel toont hoeveel wijzigingen er nog wachten.

**Aan welke Mac hangt een schijf?** In de browser zie je bij een schijf een groen bolletje met "aan MacBook Jan" als ze nu aan een Mac met Free Space hangt.

## 10. Instellingen

**Free Space blijft werken op de achtergrond.** Sluit je het venster of druk je op Cmd+Q, dan verdwijnt Free Space uit het Dock maar blijft het schijven en kaarten inlezen. Openen doe je met het icoontje in de menubalk. Helemaal stoppen kan ook daar, met **Helemaal stoppen…**. Zet **Openen bij inloggen** aan, dan start het vanzelf mee.

In het menu van Free Space (menubalk):
- **Kaarten automatisch inlezen** en **Schijven automatisch inlezen** aan of uit.
- **Deze Mac:** naam en catalogus.
- **Mapstructuren voor projecten.** In een team geldt dit voor iedereen.
- **Eigen bestemmingen** voor het kopiëren van kaarten.
- Per aangesloten schijf: automatisch inlezen, miniaturen en bij welke catalogus ze hoort.
- **Melding op je telefoon:** naar welke telefoon Home Assistant de melding stuurt.
- **Logboek tonen** (menu Free Space): handig als er iets niet lukt.

**Bijwerken:** Free Space kijkt bij het openen en elke dag of er een nieuwe versie op GitHub staat. Is die er, dan zie je een melding aan het venster (niet tijdens een kopie of indexering). Kies je **Later**, dan komt ze pas na 3 dagen terug, daarna om de 7 dagen. **Deze versie overslaan** laat ze helemaal weg. In het menu staat intussen **Free Space › Bijwerken naar …**, daar kan je altijd bijwerken. Zelf kijken kan via **Free Space › Zoeken naar updates**. Je catalogi en instellingen blijven staan. De Home Assistant-add-on werk je bij via Home Assistant zelf (Instellingen › Add-ons).

## 11. Veelgestelde vragen

**Wijzigt Free Space iets op mijn schijven?**
Nee. Inlezen en miniaturen maken lezen alleen. Free Space schrijft alleen als jij kopieert, plakt, sleept, een map hernoemt of een projectmap laat maken. Verplaatsen naar een andere schijf zet de originelen pas in de prullenbak als de kopie gecontroleerd is.

**Hoe lang duurt inlezen?**
Een SSD of HDD met 100.000 bestanden: meestal een paar minuten. Videogegevens lezen kost het meeste tijd.

**Waar staat mijn catalogus?**
- Alleen op je Mac: in `~/Library/Application Support/Schijfcatalogus/`.
- Home Assistant: in de datamap van de add-on, met een reservekopie in de map share na elke indexering.
- Docker: in de map `data` naast `docker-compose.yml`.

**Werkt het op Windows?**
Ja. `FreeSpace.exe` heeft een eigen venster; schijven lees je in met de knop Schijf indexeren. Sluit je het venster, dan blijft Free Space klaarstaan bij de klok: met een rechtse klik op het icoon stop je helemaal, start je mee met Windows of maak je de catalogus bereikbaar voor andere toestellen in je netwerk. Bovenaan, naast het logo, staat de naam van je catalogus: klik erop voor een andere, een nieuwe catalogus of om aan te sluiten bij een team. Dat kan ook via het menu Catalogus bovenaan. Hangt er een schijf aan die je op de Mac al inlas, kies dan **Schijf indexeren** en duid aan welke schijf uit de catalogus het is: Free Space vraagt dat één keer. Miniaturen worden daarna op de achtergrond gemaakt; het procent staat bij de schijf, klik erop om te stoppen. Met **Stuur naar…** bovenaan, of met de rechtermuisknop op een bestand, map of selectie van een aangesloten schijf, stuur je naar een ander toestel op je netwerk. Op dat toestel moet Free Space of de gratis app LocalSend open staan. Free Space vraagt altijd eerst of je iets aanneemt. Kaarten binnenhalen met controlegetallen en miniaturen van RAW-bestanden kunnen voorlopig alleen met de Mac-app.

**Wat zijn die .mhl-bestanden, en mogen ze weg?**
Dat is het verslag van een gecontroleerde kopie, met per bestand het controlegetal. Je mag ze weggooien: de controle gebeurde al tijdens het kopiëren, en Free Space bewaart de controlegetallen ook in de catalogus. Standaard maakt Free Space ze alleen nog als je erom vraagt.

**Is het gratis?**
Ja. Free Space is vrije software onder de GPL-3.0.

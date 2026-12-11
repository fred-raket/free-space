# Wat er veranderd is

## 1.1.2

- **Vrije plaats van een kaart of schijf wordt meteen bijgewerkt** na kopiëren, verplaatsen of verwijderen, zolang het venster open is.
  - **Waarom:** de vrije plaats werd alleen bijgewerkt bij het aansluiten of uitwerpen.
  - Staan er verwijderde bestanden in de prullenbak op een kaart, dan zie je hoeveel plaats die nog innemen. Leeg de prullenbak om die vrij te maken; Free Space wist zelf nooit iets.
- **Uitwerpen lukt altijd, ook als Free Space met een schijf bezig is.** Wil je een schijf of kaart uitwerpen (Finder, Schijfhulpprogramma of Terminal), dan stopt Free Space meteen met inlezen en miniaturen maken op die schijf, zodat ze los is. De miniaturen gaan de volgende keer verder waar ze gestopt zijn.
  - **Waarom:** bij een collega was Free Space lang bezig met miniaturen (meer dan 20.000). De schijf kon dan niet uitgeworpen worden ("in gebruik"), werd er toch uitgetrokken, en daarna moest macOS ze eerst nakijken voor ze weer in de Finder verscheen.
  - Kopiëren stopt niet vanzelf: dat venster zie je, en daar kan je zelf stoppen.
- **Meldingen op je telefoon via Home Assistant:** de add-on vindt de verbinding met Home Assistant nu ook als die alleen in een bestand staat, en zegt bij het starten in haar logboek of meldingen werken.
  - De juiste telefoon wordt ook gevonden als je naam in Free Space verkort is ("Fred" en "Frederik" in Home Assistant), of als er geen telefoon aan je persoon in Home Assistant hangt: dan op de naam van de telefoon (bv. "iPhone van Fred").

## 1.1.1

- **Twee schijven met dezelfde naam worden uit elkaar gehouden.** De Mac-app herkent een schijf nu aan haar eigen ID (de volume-UUID), niet meer aan haar naam.
  - **Waarom:** twee schijven met dezelfde naam (bv. twee keer "Untitled" of twee identieke werkschijven) werden als dezelfde schijf gezien, en de ene overschreef de andere in de catalogus.
  - Schijven die al in de catalogus staan, krijgen hun ID vanzelf de eerste keer dat ze aangesloten worden.
  - Staat er al een andere schijf met dezelfde naam in de catalogus, dan voegt de app ze vanzelf apart toe als "Naam (2)", zonder iets te vragen. Een melding geeft de tip om elke schijf een eigen naam en een label te geven.
- De naam "Naam (2)" blijft nu staan bij elke nieuwe indexering, in plaats van te verspringen naar "(3)" en terug.
- **Projectnummers in plaats van een datum.** Bij de instellingen kies je of een projectmap begint met een datum of met een projectnummer (bv. `26123_Klant` of `P0042 Klant`). Bij Nieuw project vul je dan het nummer zelf in, met de naam in een apart veld.
  - **Waarom:** niet iedereen zet een datum vooraan. Projecten met een nummer werden niet herkend in de catalogus (alleen mappen die met 6 cijfers of een datum begonnen).
  - **Toon een bestaande projectmap…** (Finder in de app, de mapkiezer in Chrome of Edge): Free Space leest de opbouw van de naam en de mappen erin, en toont wat het begrepen heeft voor je bewaart.
  - De catalogus herkent daarna alle mappen met zo'n nummer als project, op elke schijf. Mappen met een datum vooraan blijven ook projecten.
- **Eigen kleur (huisstijl).** Nieuwe stap Huisstijl in het welkomstscherm en bij de instellingen: de kleur van Free Space of een eigen kleur voor knoppen, selectie en balken. Een eigen kleur typ je als kleurcode (bv. #FF6A00) of neem je met het pipet in het kleurvenster van je scherm, bv. uit je logo. Je ziet ze meteen; Sluiten zonder bewaren zet de oude terug. De kleur staat in de catalogus, dus in een team ziet iedereen dezelfde. Het Free Space-logo en de voortgangsbalk van het kopieervenster blijven zoals ze zijn.
  - De letters op die kleur (bv. op de knoppen) kies je ook: automatisch wit of zwart, wit, zwart of een eigen kleur.
  - Een te donkere kleur wordt lichter gemaakt, zodat tekst en randen leesbaar blijven.
- **Submap per camera.** Bij de instellingen, stap Projectmappen, zet je per soort project "met een submap per camera" aan. Bij het kopiëren naar een project komt elk bestand dan in een map met de naam van zijn camera, bv. `02_MEDIA/Canon EOS R6 Mark III`.
  - **Waarom:** gevraagd door een nieuwe gebruiker: met meerdere camera's op een opname wil je de beelden per camera.
  - De camera komt uit het bestand zelf (model en serienummer), niet uit de kaart, want een kaart zit niet altijd in dezelfde camera. Foto's en video van dezelfde camera komen in dezelfde map.
  - Twee camera's van hetzelfde model krijgen het einde van hun serienummer erbij (bv. `Sony ILME-FX3 4821`). Onleesbaar: de naam van de kaart.
- **"Plaats kiezen" bij Nieuw project liep soms vast** (draaiend bolletje, Stop forceren nodig). Het Finder-venster opent nu als blad aan het venster, en begint alleen in de vorige map als die schijf aangesloten is.
- **"Aangesloten" gaat nu op de ID van de schijf, niet op de naam.** Een andere schijf met dezelfde naam (bv. "Untitled") of een schijf uit een andere catalogus leek aangesloten. Ook uitwerpen, miniaturen en de backup-schijf gebruiken nu de juiste schijf.
- **Een catalogus verwijderen vergeet ook de instellingen van haar schijven.** Zo'n schijf wordt bij het volgende aansluiten opnieuw gevraagd, in plaats van in een andere catalogus op te duiken.
- **Twee mappen vergelijken kan nu ook met mappen die niet in de catalogus staan.** Een map die je in de Finder kiest, wordt rechtstreeks van de schijf gelezen, bv. een map op je bureaublad of op een schijf die je nooit ingelezen hebt. Ontbrekende bestanden overzetten werkt ook zo.
  - **Waarom:** je kreeg "Map niet in de catalogus" en moest eerst de hele schijf inlezen.
- **Rustigere melding van een nieuwe versie.** Bij het openen verschijnt ze als blad aan het venster, niet meer als venster vóór alles en niet tijdens een kopie of indexering. Na "Later" komt ze pas na 3 dagen terug, daarna om de 7 dagen. In het menu staat intussen "Bijwerken naar …".
  - **Waarom:** de melding kwam bij elke start en elke dag terug, en dat werd opdringerig.
- Bij een catalogus die alleen op je Mac staat, heet het menu "Projectinstellingen" in plaats van "Teaminstellingen".
- Het Finder-venster om mappen over te nemen uit een bestaand project opent nu als blad aan het venster, zodat de app niet kan vastlopen.

## 1.1.0

Een grote update rond kopiëren: sneller, met een backup naar een tweede schijf, slepen en plakken, en een melding op je telefoon. Daarnaast twee mappen vergelijken, eigen soorten projecten en beeldjes in de lijst.

### Kopiëren en controleren

- **xxHash64 in plaats van MD5.** Elk bestand wordt nog altijd na het kopiëren opnieuw van de schijf gelezen en vergeleken, maar het controlegetal is nu xxHash64.
  - **Waarom:** MD5 haalt op een Mac grofweg een halve tot 1 GB per seconde. Bij grote bestanden van een snelle kaart, zoals RED-clips van een CFexpress-kaart, werd de berekening de rem in plaats van de schijf. xxHash64 is vele keren sneller en even betrouwbaar om kopieerfouten te vinden.
  - Het is ook de standaard in Silverstack, ShotPut Pro en OffShoot (Hedge). Het MHL-rapport vermeldt het op dezelfde manier, zodat die programma's het kunnen lezen.
- **Geen .mhl-bestanden meer tussen je beelden.** De controlegetallen gaan naar de catalogus, net als de miniaturen. Rechts bij een bestand zie je wanneer en door wie het gecontroleerd is. Een MHL-rapport maak je op vraag, rechts bij een map (bv. voor een klant). Wie het toch bij elke kopie wil, zet "MHL-bestand bij elke kopie" aan in het menu.
- **Lezen en schrijven tegelijk.** Terwijl een stuk weggeschreven wordt, leest de app al het volgende. Het controlegetal van het origineel wordt onderweg berekend.
- **Nieuw kopieervenster:**
  - één totaalbalk met percentage;
  - gekopieerd, aantal bestanden, snelheid (uitgemiddeld, zodat ze niet springt) en resterende tijd;
  - van waar naar waar;
  - het bestand dat bezig is;
  - de laatste drie gecontroleerde bestanden met hun controlegetal.
- **Backup naar een tweede schijf** (vinkje bij Nieuw project en Toevoegen aan project). Eerst gaat alles naar het project, daarna in dezelfde mappen naar de backup-schijf, vanaf de eerste kopie. De kaart mag er dan al uit. De backup wordt ook gecontroleerd en krijgt een eigen MHL-rapport.
- **Melding op je telefoon** via Home Assistant als het klaar is. Dit is een vinkje in het kopieervenster, standaard uit. De melding gaat naar de persoon in Home Assistant met dezelfde naam als de gebruiker in Free Space.

### Slepen, kopiëren en plakken

- **Slepen** naar een map, naar de lege ruimte in een kolom, of naar een schijf in de zijbalk.
  - Gewoon slepen kopieert, gecontroleerd.
  - Met **Cmd** verplaats je. Op dezelfde schijf gaat dat meteen. Naar een andere schijf wordt eerst alles gekopieerd en gecontroleerd, en daarna gaan de originelen naar de prullenbak.
- **Cmd+C en Cmd+V** in Free Space, ook met bestanden die in Finder gekopieerd zijn.
- **Schijf niet aangesloten?** Een venster vraagt om ze aan te sluiten, en gaat dan vanzelf verder.

### Twee mappen vergelijken (tabblad Dubbel)

- Kies twee mappen in Finder of zoek ze op naam. Dat werkt ook voor schijven in de kast.
- De twee mappen staan als bomen naast elkaar: rood ontbreekt aan de andere kant, geel heeft een andere grootte.
- Wat ontbreekt, staat standaard aangevinkt. Vink uit wat niet mee moet, en zet de rest over naar links of rechts.

### Bladeren

- **Beeldjes in de lijst**, zoals in Finder, en de **datum** naast elk bestand.
- **Live beeldjes** van de Mac zelf en van aangesloten schijven, rechtstreeks van het bestand. Ze worden niet bewaard.
- **Net gekopieerde bestanden** verschijnen meteen, met het label "nieuw", tot de schijf opnieuw ingelezen is.
- Bij een kaart verschijnen de beeldjes al terwijl de rest nog gemaakt wordt.

### Projecten en team

- **Eigen soorten projecten**: Video en Foto kan je uitzetten, en je kan eigen soorten toevoegen (bv. Audio of Drone) met hun eigen mappen.
- Het welkomstscherm heeft een **sluitknop** (ook Esc).
- De **naam van de catalogus** gaat mee naar Home Assistant: collega's zien bij aansluiten de echte naam.
- In het menu zie je bij elke aangesloten schijf **bij welke catalogus ze hoort**, en kan je dat aanpassen.
- **Logboek tonen** in het menu Free Space, op elke Mac.
- **Macs in een team:** nieuwe teaminstelling **Macs inlezen en overal tonen**, standaard uit.
  - Uit: er wordt geen enkele Mac in de catalogus op Home Assistant ingelezen. Je eigen Mac zie je wel live in de app onder "Intern · eigen Mac", om te bladeren, te slepen en te plakken. De Mac van een collega zie je nergens.
  - Aan: handig als je alleen werkt. Je Mac wordt ingelezen en je ziet hem ook in Home Assistant en op andere toestellen.
  - Werkte je al alleen met Home Assistant en wil je je Mac daar blijven zien? Zet de instelling dan één keer aan via Teaminstellingen.
  - In het menu bij Deze Mac kan je ook kiezen voor **Niet inlezen (alleen live tonen)**.

### Opgelost

- Vrije plaats op externe schijven en kaarten werd soms als 0 getoond ("vol" of "te weinig plaats").
- Shift-klik onderaan een lange lijst sprong terug naar boven.
- Na opnieuw inlezen toonden open kolommen soms de oude inhoud.
- Een catalogus die al schijven heeft, toonde na een update het welkomstscherm.
- Schijven die de catalogus al kent, worden automatisch ingelezen, ook als ze al aan de Mac hingen bij het opstarten.
- De app wacht langer op een trage Home Assistant voor ze "offline" zegt.

### Home Assistant-add-on

- De add-on krijgt toegang tot Home Assistant (`homeassistant_api`) om meldingen te sturen. Home Assistant kan bij de update vragen om dat goed te keuren.

## 1.0.2

- Eerste versie op GitHub met welkomstscherm, aansluiten bij een team, automatisch zoeken van Home Assistant en de updateknop.

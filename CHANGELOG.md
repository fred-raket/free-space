# Wat er veranderd is

## Volgende versie

- **De vraag over je netwerk komt pas als je ze nodig hebt** (Mac): de eerste keer dat je Stuur naar opent, met uitleg erbij, of als je een catalogus van een team opent. Niet meer bij de installatie. Vanaf dan kan je ook ontvangen.
  - Blokkeert macOS het netwerk na een update, dan zie je dat in Stuur naar. De balk bovenaan komt alleen nog bij wie al meer dan één keer iets stuurde of ontving, of een catalogus op het netwerk heeft, en hoogstens één keer per week.
  - **Waarom:** gevraagd door Fred. Wie nooit iets stuurt, hoeft daar niets over te zien.
- **Een toestel staat maar één keer bij "Laatst gezien"** in Stuur naar.
  - **Waarom:** gemeld door Fred. Een toestel waarop Free Space opnieuw geïnstalleerd was, telde telkens als een nieuw toestel.

## 1.4.1

- **Klik op een project opent eerst wat je nu bij de hand hebt.** Eerst je eigen computer, dan een aangesloten schijf, dan een SSD en pas daarna een HDD. De andere plaatsen staan rechts, met Openen.
  - **Waarom:** gevraagd door Fred. Het project opende op een schijf die niet aangesloten was, terwijl het ook op de Mac stond.

## 1.4.0

- **Free Space is op Windows nu een echt programma.** Een eigen venster en een icoon bij de klok, zonder zwart venster en zonder browser. Sluiten is verbergen, helemaal stoppen doe je met een rechtse klik op het icoon.
  - De catalogus is standaard alleen op die pc bereikbaar. Collega's laten meekijken zet je aan bij het icoon: "Bereikbaar voor andere toestellen".
  - **Waarom:** gevraagd door Fred. En `FreeSpace.exe` startte niet: er ontbraken onderdelen van Python in het pakket.

- **Meerdere catalogi en teams op Windows.** Bovenaan staat welke catalogus open is. Klik erop om te wisselen, een nieuwe catalogus te maken, of aan te sluiten bij een team op Home Assistant of een server. Het welkomstscherm vraagt dit nu ook, zoals op de Mac.
  - Een catalogus weghalen haalt ze alleen uit de lijst. De gegevens blijven staan.
  - Nog niet op Windows: een teamcatalogus gebruiken zonder verbinding.
  - **Waarom:** gevraagd door Fred, op Windows kon je niet kiezen.

- **Schijven van de Mac herkennen op Windows.** "Schijf indexeren" toont welke schijven aan de pc hangen en leest ze zelf in, met hun echte naam. Lijkt een schijf op een schijf uit de catalogus (naam, grootte, mappen bovenaan), dan vraagt Free Space één keer of het dezelfde is en onthoudt dat. De naam en de ID van de Mac blijven staan, dus ze komt er niet dubbel in. Aangesloten schijven staan bovenaan in de zijbalk.
  - Nog niet: vanzelf inlezen bij het aansluiten.
  - Een schijf in APFS of Mac OS Uitgebreid kan Windows niet lezen.
  - **Waarom:** de Mac en Windows geven een schijf elk een andere ID (gevraagd door Fred).

- **Je eigen pc op Windows.** Links onder Intern staat deze pc met je Bureaublad, Documenten, Downloads, Afbeeldingen en Video's. Bladeren werkt meteen, en met de rechtermuisknop kan je alles versturen. Mappen toevoegen of weghalen doe je rechts.
  - Een catalogus alleen op deze pc leest die mappen elke dag vanzelf in, zodat je er ook in kan zoeken. In een teamcatalogus kan het alleen als "Computers inlezen en overal tonen" aan staat, en pas als je op "Deze pc inlezen" klikt.
  - Windows, programma's en verborgen bestanden worden overgeslagen. Wat alleen in OneDrive staat, zie je wel, maar wordt nooit gedownload, ook niet bij het versturen.
  - Nog niet: miniaturen van bestanden op de pc zelf.
  - **Waarom:** gevraagd door Fred, op de Mac kon dit al.

- **Uitwerpen op Windows.** De knop bij een aangesloten schijf, zoals op de Mac. Lopende miniaturen op die schijf stoppen eerst. Staat er nog iets open op de schijf, dan weigert Windows en blijft ze aangesloten.
  - **Waarom:** gevraagd door Fred, op Windows moest dat via het icoon bij de klok.

- **Steun Free Space via Buy Me a Coffee.** De knop Doneren gaat niet meer naar GitHub Sponsors.
  - **Waarom:** gevraagd door Fred, bij GitHub moest je eerst een account hebben.

- **Klik op een project en het opent.** In het tabblad Projecten zie je meteen de mappen, op de schijf waar het project het volledigst staat. De andere schijven staan rechts, met Openen. Bewaren en tags staan nu ook rechts als je in Mappen een project kiest.
  - **Waarom:** gevraagd door Fred, een klik toonde alleen de gegevens.

- **Geselecteerde rij beter leesbaar.** Grootte, datum en icoon zijn nu licht op de gekleurde rij. Bij een lichte achtergrond is de naam nu donker in plaats van wit.
  - **Waarom:** gevraagd door Fred, ze bleven donkergrijs.

- **Duidelijker bij het doorgeven aan Home Assistant.** Na 100% staat er nu dat alles verstuurd is en dat Home Assistant het nog verwerkt.
  - **Waarom:** de melding bleef op 100% staan en leek vast te zitten.

- **Hersteld: wit venster bij het starten.** De app wacht niet meer op netwerkmappen, zoals de share van Home Assistant.
  - **Waarom:** antwoordde die server niet, dan bleef het venster wit, gemeten tot 40 seconden.

- **Hersteld: rechtermuisknop bij een trage catalogus** (Mac en Windows). Het menu komt meteen en toont bovenaan de naam van het bestand of de map.
  - **Waarom:** het menu wachtte op de catalogus. Klikte je intussen iets anders aan, dan kon het nog bij het vorige bestand horen, ook bij kopiëren naar een project.

- **Stuur naar… op Windows en in de Mac-app.** Bestanden en mappen rechtstreeks naar een ander toestel op hetzelfde netwerk sturen: een andere Free Space, of een Mac, pc of telefoon met de gratis app LocalSend. Versleuteld, niet via internet. Tussen twee Free Spaces wordt elk bestand bij de ontvanger teruggelezen en vergeleken.
  - Ook met de rechtermuisknop op een bestand, map of selectie in de catalogus, en in de zoekresultaten. De schijf moet aangesloten zijn.
  - Bij elke ontvangst kies je waar het komt: Downloads (staat altijd klaar) of zelf een map kiezen. Het keuzevenster opent in de map van de vorige keer.
  - Op het andere toestel volstaat het dat Free Space draait, ook zonder venster. Je kan ook kiezen voor alleen met een open venster, of nooit. Luisteren kost geen merkbare batterij: het slaapt tot er iets binnenkomt.
  - Op de Mac krijg je een melding met Aannemen en Weigeren, het venster springt niet meer op.
  - Sturen vanuit Finder: rechtermuisknop op bestanden of mappen, "Stuur met Free Space…" (soms onder Voorzieningen).
  - Je hoeft niet te wachten: zodra het andere toestel aanneemt, verkleint het venster naar een melding onderaan met de voortgang. Alleen als er iets misgaat, komt het terug.
  - Stuurt iemand iets uit een project dat jij ook hebt op een aangesloten schijf, dan staat bij de vraag een extra knop met de juiste map (muziek bij de muziek, een logo bij Assets). Downloads blijft vooraf gekozen, en bij twijfel zie je niets extra.
  - Eigen meldingen op de Mac, rechtsboven. Vroeger zag je er geen: macOS toont meldingen alleen voor apps met een handtekening van Apple.
  - Nieuwe stap in het welkomstscherm: toegang tot je netwerk, met uitleg voor macOS het vraagt.
  - Blokkeert macOS het netwerk (kan na een update), dan zegt Free Space dat, met een knop naar de juiste instelling. Even, en hoogstens één keer per week; in "Stuur naar…" staat het zolang het nodig is.
  - In de lijst staat ook wie je de laatste 30 dagen zag en nu niet bereikbaar is, met wanneer.
  - Free Space vraagt bij elk verzoek of je het aanneemt. Er wordt nooit iets overschreven.
  - Tijdens het sturen of ontvangen kan je het venster minimaliseren: een rondje toont de voortgang bij de schijf en onderaan, zoals bij gewoon kopiëren. Je krijgt een melding als het klaar is.
  - Het voorstel om iets in het juiste project te zetten werkt ook op Windows.
  - Op Windows komt een verzoek nu als melding rechtsonder, met Aannemen en Weigeren. Er springt geen venster meer op en wat je aan het typen bent, loopt gewoon door. Zo ben je ook bereikbaar als het venster dicht is.
  - In Verkenner: rechtermuisknop, Kopiëren naar, Free Space. De bestanden staan dan klaar in Stuur naar. Uitzetten kan in het menu Free Space.
  - Kleine bestanden gaan met acht tegelijk, dat scheelt veel op wifi.
  - Op de Mac met de knop bovenaan, of in het menu van de rechtermuisknop.
  - Nog niet: verdergaan met een half bestand.
  - **Waarom:** gevraagd door Fred, een AirDrop tussen Windows en Mac.

- **Miniaturen maken op Windows**, na het inlezen of met de knop bij een aangesloten schijf. Ze passen in dezelfde catalogus als die van de Mac: wat er al is, wordt niet opnieuw gemaakt.
  - Foto's, RAW, H.264 en wat Verkenner verder kan tonen. Voor H.265 (HEVC) moet de HEVC-extensie van Microsoft op de pc staan, tenzij de camera zelf een beeldje meegeeft. R3D, BRAW en MXF lukken meestal alleen op de Mac.

- **Menubalk op Windows**, zoals op de Mac: Free Space, Wijzig en Catalogus, met Ctrl+1 tot Ctrl+9 om van catalogus te wisselen.

- **Hersteld op Windows:** er wordt nu een reservekopie van de catalogus gemaakt, de catalogus doorgeven aan de Mac-app crasht niet meer, en teksten spreken over je pc en de Verkenner in plaats van over je Mac en Finder.

- **Een catalogus alleen op dit toestel weigert je eigen computer niet meer.** De server hield het inlezen tegen als "Macs inlezen en overal tonen" uit stond, ook als niemand anders meekeek.

- **Bekijk op kaart (Mac-app).** Menu **Kaart**: al je beelden met een plaats op een kaart (Apple Kaarten), met keuze voor soort en jaar, en kaart of satelliet.
  - Klik op een bol om in te zoomen. Rechts staan dan de beelden van die plek, met de datum, het toestel, de map en de schijf. Klik op een beeld en Free Space springt naar die map.
  - Een timelapse is één regel, geen honderden dezelfde foto's.
  - Alleen het stukje kaart dat je bekijkt wordt bij Apple opgehaald. Je bestanden en namen gaan nergens heen.
  - Een catalogus op Home Assistant zonder kopie op de Mac heeft hiervoor ook de nieuwe add-on nodig.
  - **Waarom:** gevraagd door Fred, om dronebeelden terug te vinden op de plaats waar je ze maakte.

## 1.3.0

- **Selecteren lukt weer altijd in de Mac-app.** Soms leek er niets te selecteren op een kaart, of koos je een andere map dan je aanklikte.
  - **Waarom:** ververste de lijst (kaart inlezen, beeldjes, sterren) terwijl je zijwaarts veegde, dan toonde macOS de kolommen op een andere plaats dan waar je kliks landden. Nu blijft de lijst bij het verversen staan waar je was.

- **Sterren verdwijnen niet meer als je de kaart te vroeg uittrekt.** Haalde je een kaart eruit terwijl Free Space de sterren las, dan stonden alle foto's daarna zonder ster en als beveiligd in de catalogus.
  - **Waarom:** een foto die niet meer te lezen was, telde als "geen ster, beveiligd". Nu wordt er dan niets aangepast.
  - Haal je in de camera een ster of beveiliging weg, dan verdwijnt die nu ook in de catalogus als je de kaart opnieuw inleest.

- **Zoeken op datum, in gewone taal.** Typ bv. "vestrock augustus", "16 aug 2025", "gisteren", "vorige week", "zomer 2025", "mei tot juli" of "video's van juni" in het zoekveld. Je krijgt eerst de projecten uit die periode, daarna de bestanden, nieuwste eerst.
  - Boven de resultaten staat welke periode Free Space begrepen heeft. Zonder jaar is dat de laatste keer; met één klik zie je de twee jaren ervoor, of zoek je alleen op naam.
  - De andere woorden mogen nu ook in de map staan: "vestrock augustus" vindt dus ook de beelden in het project. Een map die zelf "augustus" heet, vind je nog altijd.
  - Het gaat om de datum van het bestand. Er moet niets opnieuw ingelezen worden.
  - **Waarom:** gevraagd door Fred. Je weet vaker nog wanneer je iets filmde dan hoe het bestand heet.

- **Zoeken op plaats.** Typ "hulst" en je vindt ook de foto's en video's die daar gemaakt zijn, volgens de GPS in het bestand of in de .SRT naast een dronevideo. Mappen en projecten met die naam staan altijd eerst. Een dorp vind je ook onder zijn gemeente (Clinge onder Hulst). De plaatsenlijst zit in de app, er gaat niets naar internet. De plaatsen worden gelezen als een schijf ingelezen wordt met de Mac-app, dus elke schijf moet één keer opnieuw aangesloten worden. Staat je catalogus op Home Assistant, werk dan ook de add-on bij.

- **Je ziet wat Free Space doet.** Bij "Mac nu bijwerken" en bij het inlezen van een schijf staat onderaan in het venster hoe ver het is, en wanneer het klaar is. Voordien stond dat enkel in het menu bovenaan je scherm.

- **Zoeken op drone of camera.** Free Space leest bij het inlezen met welk toestel iets gemaakt is. Typ "drone", "mavic", "dji o4", "fpv", "iphone" of "drone hulst", en onder de resultaten op naam zie je de beelden van dat toestel. In het detailvenster staan toestel en plaats.

- **Resultaten verkleinen.** Boven de zoekresultaten kies je een jaar, foto's of video's, een toestel, een plaats of een schijf.

- **Rustige suggesties bij het zoeken.** Vanaf 5 letters toont Free Space boven de resultaten hoogstens drie projecten of schijven die je wellicht bedoelt. Past er niets, dan zie je niets, en er klapt nooit een lijst open.

- **Duidelijker installeren op de Mac.** Het venster van de download toont met een pijl waar je Free Space naartoe sleept, en met echte schermafdrukken hoe je macOS de app de eerste keer laat openen.
  - **Waarom:** gevraagd door Fred. Die melding van macOS lijkt alsof er iets mis is, en de knop om door te gaan staat ver weg.

- **Twee mappen vergelijken: je ziet waar je naartoe kopieert.** Op de knoppen staat de naam van de schijf ("35 bestanden naar T7") in plaats van "links" en "rechts". Staan beide mappen op dezelfde schijf, dan staat de naam van de map er.
  - Boven elke kant staat groot de map en eronder de schijf; het volledige pad zie je als je de muis erop houdt.
  - **Waarom:** gevraagd door Fred. Met "links" en "rechts" wist je niet wat je ging doen.

- **Voorbeeld van een projectmap** in het welkomstscherm en de instellingen is nu "261225_projectnaam" in plaats van "261225_klant_project": je vult enkel een naam in.

- **Nieuwe vraag in het welkomstscherm: controlebestand bij elke kopie?** Bij de stap "Op deze Mac" kies je of er bij elke kopie een MHL-bestand tussen je beelden komt. Standaard uit: de controlegetallen staan in de catalogus en je maakt het bestand op vraag. Later wijzigen kan in het menu met "MHL-bestand bij elke kopie".
  - **Waarom:** gevraagd door Fred. De keuze zat enkel in het menu, waar bijna niemand ze vindt.

- **Per kopie kiezen of er een controlebestand bij komt.** In de vensters Nieuw project, Toevoegen aan project en bij een eigen bestemming staat het vinkje "Zet een controlebestand (MHL) bij de beelden". Het begint op je standaardkeuze. Bij een hele kaart staat het er niet: daar zet Wrangle altijd zijn eigen map `ascmhl`.
  - **Waarom:** gevraagd door Fred. Voor de ene klant wil je een bewijs op de schijf, voor de andere niet.

- **Steun Free Space:** onderaan in de balk staat een klein linkje om iets te doneren, via GitHub Sponsors. Er verschijnt nooit vanzelf een venster, en alles blijft gratis.

- **Juiste tekst onderaan:** "Inlezen verandert niets op je schijven" in plaats van "Alleen-lezen catalogus · schijven worden nooit gewijzigd". Dat klopte niet meer: je kan kopiëren, verplaatsen en de catalogus aanpassen.

## 1.2.1

- **Free Space loopt niet meer vast bij mappen met veel foto's of video's.** Dat gebeurde vooral bij het kiezen van een map (twee mappen vergelijken, een plaats kiezen) terwijl er nog veel miniaturen gemaakt werden.
  - **Waarom:** elke miniatuur die op haar beurt wachtte, hield een werkplek van de app bezet. Vanaf 64 was er geen enkele meer vrij, ook niet voor het venster van macOS.
- **Duidelijk klaar.** Het kopieervenster wordt groen met een vinkje, en toont hoeveel er gekopieerd is en hoelang het duurde. Is alles gelukt, dan sluit het na 15 seconden vanzelf (niet zolang je muis erop staat).
  - Bij een hele kaart, bij een fout en bij bestanden met dezelfde naam blijft het venster staan, zodat je het zeker ziet. Lukt niet alles, dan is het oranje.
- **Sneller klaar bij veel kleine bestanden.** Na het kopiëren kreeg elk bestand apart zijn plek. Een pakket dat al klaarstaat (bv. de voorbeelden van Lightroom of een RED-clip) gaat nu in één keer.
  - **Waarom:** bij 1325 bestanden op een ExFAT-schijf duurde alleen dat al ongeveer een minuut.
- **De resterende tijd klopt beter.** Free Space rekent nu apart met de tijd per bestand en per MB. Bij een Lightroom-catalogus met veel kleine bestanden vooraan stond er "1 u 39 min" voor een kopie van 3,5 minuut.
- Het kopieervenster toont het aantal echte bestanden (een pakket telde als één), en welke map of kaart je kopieert.

## 1.2.0

- **Kopiëren met Wrangle.** Alles wat Free Space kopieert (hele kaart, losse bestanden, mappen, submap per camera, slepen en verplaatsen naar een andere schijf) gaat nu via [Wrangle](https://github.com/joennespreuwers/wrangle) van Joenne Spreuwers, dat in de app zit.
  - **Waarom:** nog veiliger kopiëren. Wrangle leest de kaart één keer en schrijft naar de schijf en de backup tegelijk, schrijft door tot op de schijf (`F_FULLFSYNC`), leest elke kopie terug zonder cache, leest de kaart een tweede keer, en zegt pas "veilig om te formatteren" bij twee gecontroleerde kopieën op aparte schijven.
  - Losse bestanden en mappen komen precies waar ze altijd kwamen, zonder extra mappen. Wrangle kopieert en controleert eerst naar een tijdelijke, verborgen map (`.freespace-kopie`) op dezelfde schijf, daarna krijgt elk bestand zijn plek door het te hernoemen. Er wordt nooit iets overschreven.
  - **Onderbroken kopie gaat vanzelf verder:** valt de app of de Mac uit, of gaat de kaart er te vroeg uit, dan maakt Free Space de kopie af zodra alles weer aangesloten is.
  - **Hele kaart:** bij een kaart staat rechts nu **Hele kaart**, met de gewone knoppen. De kaart komt als één map met de naam van de kaart in de mediamap, met de mappen zoals op de kaart. Een tweede kaart met dezelfde naam komt ernaast (bv. `EOS_DIGITAL_2`), nooit door elkaar.
  - Alleen bij een hele kaart zet Wrangle een map `ascmhl` bij de kaartmap. De controlegetallen (xxHash64, dezelfde als die van Free Space) gaan ook naar de catalogus.
  - Kan Wrangle iets niet kopiëren, dan doet Free Space het zelf zoals voorheen, ook gecontroleerd. Uitzetten kan in het menu: **Kopiëren met Wrangle**.
- **Een RED-clip die er al staat, wordt herkend en overgeslagen.**
  - **Waarom:** de map van de clip kreeg de datum van het kopiëren, zodat dezelfde clip een tweede keer in een submap terechtkwam.
- **Free Space werkt door als je het sluit.** Cmd+Q, Stop in het Dock of het venster sluiten: het venster en het Dock-icoon gaan weg, Free Space blijft werken via het icoontje in de menubalk. Helemaal stoppen kan alleen nog daar, met **Helemaal stoppen…**.
  - **Waarom:** wie de app afsloot, had geen indexering meer: schijven en kaarten werden niet ingelezen.
  - De eerste keer legt een venster dit uit en kan je Free Space ook laten starten bij het inloggen. Het start dan op de achtergrond, zonder venster. Uitloggen, herstarten en bijwerken blijven gewoon werken.
  - "Dock-icoon alleen met open venster" staat nu standaard aan.
- **Eigen achtergrondkleur.** Bij de huisstijl (instellingen en welkomstscherm) kies je naast de hoofdkleur ook de achtergrond: donker van Free Space of een eigen kleur (kleurcode of kleurvenster met pipet).
  - **Waarom:** gevraagd door Fred: niet alleen de knoppen, ook de achtergrond in de kleuren van het bedrijf.
  - Panelen en randen volgen de achtergrond. Bij een lichte achtergrond worden de letters vanzelf donker, en de hoofdkleur wordt zo nodig donkerder zodat ze leesbaar blijft.
  - In de Mac-app krijgt de balk bovenaan dezelfde kleur. Iedereen in de catalogus ziet dezelfde achtergrond.
- **Nieuw project: twee knoppen, locatie 1 en locatie 2 (backup).** Voor allebei kies je zelf de map. Je ziet de schijf, de map en de vrije plaats voor je op Kopiëren klikt.
  - **Waarom:** de backup was een vinkje met een keuzelijst en de eerste plaats een knop, en bij de backup kon je alleen een schijf kiezen, geen map. Een backup op de Mac kwam zo in de thuismap.
- **De voortgang van een kopie zie je ook in het hoofdvenster:** een rondje bij de schijf waar de kopie naartoe gaat, en een regel onderaan. Klik erop en het kopieervenster komt terug naar voren.
  - Het kopieervenster sluiten verbergt het alleen, de kopie loopt door. Stoppen kan met de knop **Stoppen**.
  - **Waarom:** gevraagd door Fred. Stond het kopieervenster achter andere vensters, dan zag je niet hoever de kopie was. En sluiten stopte de kopie.
- **De vrije plaats van een schijf klopt.** Je ziet wat er echt vrij is: van de schijf zelf als ze aangesloten is, anders van het laatste inlezen. Neemt er iets plaats in dat niet ingelezen wordt, dan staat dat eronder ("+ 174 GB niet in de catalogus"). Ook "Bijna vol" en "Waar past een project?" rekenen hiermee.
  - **Waarom:** de app telde de ingelezen bestanden op en trok die af van de grootte. Een volle prullenbak van Windows leek zo vrije plaats: 176 GB in plaats van 2,3 GB.
  - Alleen bij schijven die in de browser ingelezen zijn, blijft het een schatting ("ca.").
- **Nieuw project stelt bij een map of hele kaart de datum van de oudste opname voor.**
  - **Waarom:** het was de datum van de map op de kaart, en die kan weken later zijn.
- **Mac nu bijwerken** staat nu ook rechts als je op je eigen Mac klikt, en doet hetzelfde als in het menu.
  - **Waarom:** daar stond "Mac opnieuw indexeren", en die knop vroeg in de app om een schijf te kiezen en weigerde dan je Mac.
- **Map toevoegen bij je Mac werkt nu ook in de app.** Je kiest een map uit je thuismap, bv. Downloads, in een gewoon Finder-venster.
  - **Waarom:** de app vroeg om een schijf te kiezen en weigerde dan je Mac.
- **Een kaart verdwijnt niet meer uit de lijst terwijl ze nog in de Mac zit.**
  - **Waarom:** bij het starten haalt de app een nieuwe kopie van de catalogus op. Werd er intussen een kaart ingelezen, dan kwam die kopie eroverheen en was de kaart weg uit de lijst.
- Het venster "nieuwe versie" toont de nieuwigheden als gewone tekst: alleen de koppen, zonder sterretjes of andere opmaaktekens.
  - **Waarom:** de releasetekst van GitHub verscheen met `**` en `-` in het venster.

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

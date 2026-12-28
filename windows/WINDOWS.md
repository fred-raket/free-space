# Free Space op Windows - stand van zaken en opdracht

Voor Claude Code op Freds Windows-laptop. Lees ook `CLAUDE.md` (afspraken: Nederlands, kort, geen emoji, commit of push pas als Fred het vraagt, geen vermelding van Claude in commits). Werk op de tak `windows`, niet op `main`.

## Wat er al is

- `windows/launcher.py`: start de server en opent de catalogus in de browser (`FreeSpace.exe`, gebouwd met PyInstaller in `.github/workflows/release.yml`).
- `free_space/app/`: server, catalogus en pagina. Alleen de Python-standaardbibliotheek. Werkt op Windows.
- `free_space/app/send.py`: bestanden sturen en ontvangen volgens het LocalSend-protocol v2. Getest op de Mac (Python 3.9 en 3.12, ook met LocalSend CLI 1.19.1). **Nog nooit op Windows gedraaid.** Nog niet gekoppeld aan de server of de pagina.
- Alles in `mac/` is Swift en werkt alleen op de Mac. Niet aanpassen vanaf Windows.
- Wrangle (kopiëren en controleren) heeft een officiële Windows-versie 0.4.0. Nog niet geprobeerd.

## Stap 1, nu: sturen testen

1. `python windows/stuurtest.py zelftest` moet eindigen met `ALLES OK`. Zoek en herstel fouten in `send.py`; ze mogen de Mac niet stukmaken.
2. Mac naar Windows: op de laptop `python windows/stuurtest.py ontvang --ja`. Windows vraagt toestemming voor het netwerk: Fred klikt zelf op Toestaan, voor privénetwerken. Zet de firewall nooit uit.
3. Windows naar Mac: Fred start op de Mac hetzelfde `ontvang --ja`, op de laptop `python windows/stuurtest.py proef <naam of adres van de Mac>`.
4. Noteer: vinden ze elkaar vanzelf, wat vraagt de firewall, hoeveel MB/s, wat ging mis.

Let op bij Windows: lange paden (meer dan 260 tekens), verboden namen (`safe_parts`), een open bestand kan niet weg, `disk_hash` leest op Windows misschien uit het geheugen in plaats van van de schijf (`_no_cache` doet daar nog niets; mogelijk met `FILE_FLAG_NO_BUFFERING` via `ctypes`).

## Daarna, pas als Fred het vraagt

2. Eigen venster (WebView2) en een icoon in de taakbalk, in plaats van de browser.
3. Schijven herkennen en inlezen.
4. Kaarten kopiëren met Wrangle. Dezelfde regels als op de Mac: nooit overschrijven, altijd controleren, een kaart nooit wissen.
5. Miniaturen, toestel en plaats, updates.

Nieuwe dingen die op Mac en Windows hetzelfde moeten doen, komen in Python in `free_space/app/`.

Nog geen schijven of kaarten van Fred gebruiken. Formatteer of herstel nooit een schijf.

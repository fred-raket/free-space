# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Free Space voor Windows: eigen venster (WebView2) en een icoon bij de klok, rond dezelfde server en pagina.
Meerdere catalogi: elke catalogus op deze pc heeft een eigen server, een team op Home Assistant of een server gaat via een doorgeefluik.

Sluiten = verbergen, stoppen doe je bij het icoon. Zonder pywebview of WebView2 opent de catalogus in de browser.
FreeSpace.exe maken: python windows/build.py
"""
import ctypes
import json
import os
import socket
import subprocess
import sys
import threading
import time
import webbrowser

import catalogs
import disks
import eject
import notice
import pc
import sendto
import thumbs

BUNDLED = hasattr(sys, "_MEIPASS")
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = sys._MEIPASS if BUNDLED else os.path.join(HERE, "..", "free_space")
DATA = os.path.join(os.environ.get("APPDATA") or os.path.expanduser("~"), "FreeSpace")
if not BUNDLED:
    sys.path.insert(0, os.path.join(ROOT, "app"))
import sharing  # noqa: E402  (gebruikt send.py uit free_space/app)

LOG = os.path.join(DATA, "app.log")
SETTINGS = os.path.join(DATA, "app.json")
RUN_KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"
PORT_BUSY = 77
# aparte testkopie naast de gewone: FREESPACE_INSTANCE=test
INSTANCE = "FreeSpace" + os.environ.get("FREESPACE_INSTANCE", "")


# ---------------------------------------------------------------- logboek en instellingen
def log_to_file():
    sys.stdout = sys.stderr = open(LOG, "a", encoding="utf-8", errors="replace", buffering=1)


def open_log():
    if os.path.exists(LOG) and os.path.getsize(LOG) > 2 << 20:
        os.replace(LOG, LOG + ".oud")
    log_to_file()
    print(time.strftime("\n--- %d/%m/%Y %H:%M:%S gestart"))


def load_settings():
    try:
        with open(SETTINGS, encoding="utf-8") as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def save_settings(**new):
    prefs.update(new)
    tmp = SETTINGS + ".nieuw"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(prefs, f, indent=1)
    os.replace(tmp, SETTINGS)


prefs = {}


# ---------------------------------------------------------------- één keer tegelijk
def first_instance(show):
    """False als Free Space al draait; dan komt dat venster naar voren."""
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.CreateEventW.restype = k.CreateMutexW.restype = ctypes.c_void_p
    k.SetEvent.argtypes = [ctypes.c_void_p]
    k.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    event = k.CreateEventW(None, False, False, "Local\\" + INSTANCE + "Toon")
    k.CreateMutexW(None, False, "Local\\" + INSTANCE + "Draait")        # blijft van ons tot het programma stopt
    if ctypes.get_last_error() == 183:                                  # ERROR_ALREADY_EXISTS
        ctypes.windll.user32.AllowSetForegroundWindow(-1)
        k.SetEvent(event)
        return False

    def wait():
        while k.WaitForSingleObject(event, 0xFFFFFFFF) == 0:
            show()
    threading.Thread(target=wait, daemon=True).start()
    return True


# ---------------------------------------------------------------- de server: één per catalogus, in een eigen proces
def serve_child():
    """FreeSpace.exe --server: de server van één catalogus. Stopt vanzelf als het programma zelf stopt."""
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.OpenProcess.restype = ctypes.c_void_p
    k.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    parent = k.OpenProcess(0x100000, False, int(os.environ["FREESPACE_PARENT"]))       # SYNCHRONIZE
    if not parent:
        return

    def watch():
        k.WaitForSingleObject(parent, 0xFFFFFFFF)
        os._exit(0)
    threading.Thread(target=watch, daemon=True).start()
    sys.argv = sys.argv[:1] + ["--no-local-index"]
    import server
    try:
        srv = server.ThreadingHTTPServer((os.environ["FREESPACE_HOST"], int(os.environ["PORT"])), server.Handler)
    except OSError as e:
        print(f"Poort {os.environ['PORT']} is bezet: {e}")
        sys.stdout.flush()
        os._exit(PORT_BUSY)
    srv.daemon_threads = True
    open(os.environ["FREESPACE_READY"], "w").close()    # vanaf nu komen verzoeken bij ons terecht
    print(f"Free Space {server.VERSION} op poort {os.environ['PORT']}")
    srv.serve_forever()


def folder(c):
    """De eerste catalogus staat in de map van het programma zelf, de andere in catalogi/<id>."""
    return DATA if c["id"] == "eigen" else os.path.join(DATA, "catalogi", c["id"])


class Server:
    def __init__(self):
        self.proc, self.port = None, None

    def start(self, c):
        self.stop()
        d = folder(c)
        os.makedirs(os.path.join(d, "share"), exist_ok=True)
        share = prefs.get("share") and not c["url"]
        env = {k: v for k, v in os.environ.items() if not k.startswith("CATALOG_")}
        env.update(FREESPACE_PARENT=str(os.getpid()), FREESPACE_HOST="0.0.0.0" if share else "127.0.0.1", CATALOG_SHARE=os.path.join(d, "share"),
                   CATALOG_DB=os.path.join(d, "leeg.db" if c["url"] else "catalog.db"))
        if c["url"]:                                    # de pagina komt uit dit programma, /api gaat door naar het team
            env.update(CATALOG_PROXY=c["url"], CATALOG_READONLY="1")
        else:
            env.update(CATALOG_BACKUP="1", CATALOG_BIND="local")
        # in een venv is python.exe zelf maar een doorverwijzer: de echte nemen, anders blijft de server na stop() draaien
        cmd = ([sys.executable] if BUNDLED else [getattr(sys, "_base_executable", sys.executable), os.path.abspath(__file__)]) + ["--server"]
        for p in range(c["port"], c["port"] + 10):
            ready = os.path.join(d, "server.klaar")
            if os.path.exists(ready):
                os.remove(ready)
            env.update(PORT=str(p), FREESPACE_READY=ready)
            self.proc, self.port = subprocess.Popen(cmd, env=env, creationflags=0x08000000), p     # CREATE_NO_WINDOW
            end = time.time() + 60
            while time.time() < end and self.proc.poll() is None:
                if os.path.exists(ready):               # onze eigen server heeft de poort, niet een ander programma
                    print(f"Catalogus {c['name']} open" + (" (team)" if c["url"] else ", ook voor andere toestellen" if share else ", alleen op deze pc"))
                    return
                time.sleep(.05)
            busy = self.proc.poll() == PORT_BUSY
            self.stop()
            if not busy:
                raise OSError(f"De catalogus {c['name']} start niet.")
        raise OSError("Geen vrije poort gevonden voor de catalogus.")

    def stop(self):
        if self.proc:
            self.proc.kill()                            # SQLite kan daartegen: een halve wijziging telt niet
            self.proc.wait()
            self.proc = None

    @property
    def url(self):
        return f"http://localhost:{self.port}/"

    @property
    def direct(self):
        """Voor vragen van het programma zelf: localhost gaat in Python eerst langs IPv6 en kost op Windows 2 seconden per keer."""
        return f"http://127.0.0.1:{self.port}/"


# ---------------------------------------------------------------- starten bij het aanmelden
def autostart_command():
    if BUNDLED:
        return f'"{sys.executable}" --achtergrond'
    pyw = os.path.join(os.path.dirname(sys.executable), "pythonw.exe")
    return f'"{pyw}" "{os.path.abspath(__file__)}" --achtergrond'


def autostart(on=None):
    import winreg
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as k:
        if on:
            winreg.SetValueEx(k, INSTANCE, 0, winreg.REG_SZ, autostart_command())
        elif on is False:
            try:
                winreg.DeleteValue(k, INSTANCE)
            except FileNotFoundError:
                pass
        try:
            return winreg.QueryValueEx(k, INSTANCE)[0] == autostart_command()
        except FileNotFoundError:
            return False


def sendto_command():
    """Kopiëren naar in Verkenner: programma, argumenten en icoon van de snelkoppeling."""
    if BUNDLED:
        return sys.executable, "--stuur", sys.executable
    pyw = os.path.join(os.path.dirname(sys.executable), "pythonw.exe")
    return pyw, f'"{os.path.abspath(__file__)}" --stuur', pyw


def explorer_link(on=None):
    """Aan- of uitzetten, of kijken. on wordt onthouden: wie het uitzet, krijgt het niet terug."""
    name = "Free Space" + INSTANCE[len("FreeSpace"):]
    try:
        if on is not None:
            sendto.switch(name, on, sendto_command())
            save_settings(sendto=bool(on))
        return sendto.switch(name)
    except OSError as e:
        print("Kopiëren naar:", e)
        return False


# ---------------------------------------------------------------- venster en icoon
def webview2_version():
    """Versie van WebView2 op deze pc, of "" als het er niet is."""
    import winreg
    guid = r"Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
    for root, path in ((winreg.HKEY_LOCAL_MACHINE, "SOFTWARE\\WOW6432Node\\" + guid), (winreg.HKEY_LOCAL_MACHINE, "SOFTWARE\\" + guid),
                       (winreg.HKEY_CURRENT_USER, "Software\\" + guid)):
        try:
            with winreg.OpenKey(root, path) as k:
                v = winreg.QueryValueEx(k, "pv")[0]
                if v not in ("", "0.0.0.0"):
                    return v
        except OSError:
            pass
    return ""


class Bridge:
    """Wat de pagina aan het programma vraagt (zelfde berichten als in de Mac-app)."""
    def __init__(self, app):
        self._app = app

    def app(self, msg):
        """Antwoordt meteen: de pagina kan intussen vervangen worden, en dan heeft pywebview niemand meer om op te antwoorden."""
        if isinstance(msg, dict):
            t = threading.Timer(.05, self._app.command, (str(msg.get("cmd")), msg))
            t.daemon = True                             # inlezen of sturen mag "Helemaal stoppen" niet ophouden
            t.start()


class App:
    def __init__(self, server, webview=None):
        self.server, self.webview = server, webview
        self.busy = threading.Lock()
        self.warned = None
        self.volumes = []                               # aangesloten schijven
        self.scan_stop = threading.Event()
        self.scanning = threading.Lock()
        self.pc_alias = {}
        self.quiet, self.pc_tried = False, 0            # bezig met de pc vanzelf in te lezen; laatste poging
        self.thumb_state = {}                           # naam in de catalogus > {"state", "pct"}
        self.thumb_stop = {}                            # naam > Event, zolang er miniaturen gemaakt worden of wachten
        self.thumb_turn = threading.Lock()              # één schijf tegelijk
        self.notice, self.asked, self.accepted = notice.Notice(), None, None      # melding bij een verzoek; id van de vraag
        self.sharing = None                             # sturen naar en ontvangen van andere toestellen
        self.seeing = threading.Lock()
        self.window = self.tray = None
        self.quitting = False
        self.ready = threading.Event()
        self.done = threading.Event()

    def show(self, *_):
        if not self.webview:
            webbrowser.open(self.server.url)
            return
        if not self.ready.wait(30) or self.quitting:
            return
        self.window.show()
        self.seen()
        hwnd = self.window.native.Handle.ToInt64()
        u = ctypes.windll.user32
        if u.IsIconic(ctypes.c_void_p(hwnd)):
            u.ShowWindow(ctypes.c_void_p(hwnd), 9)      # SW_RESTORE
        u.SetForegroundWindow(ctypes.c_void_p(hwnd))

    def closing(self):
        """Kruisje: verbergen. Alleen echt sluiten bij "Helemaal stoppen" of als Windows afsluit."""
        if self.quitting or ctypes.windll.user32.GetSystemMetrics(0x2000):       # SM_SHUTTINGDOWN
            return True
        threading.Thread(target=self._hide, daemon=True).start()
        return False

    def _hide(self):
        self.window.hide()
        self.seen()
        if not prefs.get("told_hidden"):
            save_settings(told_hidden=True)
            self.tray.notify("Free Space blijft klaarstaan bij de klok. Helemaal stoppen kan met een rechtse klik op het icoon.", "Free Space")

    def seen(self):
        """Ontvangen hangt af van het venster. Kijkt naar het venster zelf: sluiten en meteen weer openen gebeurt in twee draden door elkaar."""
        if self.sharing:
            with self.seeing:
                self.sharing.window(bool(self.window.native.Visible))

    def resized(self, width, height):
        self.size = (width, height)

    def remember(self):
        w, h = getattr(self, "size", (0, 0))
        if w >= 800 and h >= 500:
            save_settings(width=int(w), height=int(h))

    def quit(self, *_):
        self.quitting = True
        self.remember()
        if self.sharing:
            self.sharing.close()
        self.tray.stop()
        self.done.set()
        if self.window:
            self.window.destroy()

    def toggle_share(self, *_):
        if self.scanning.locked():
            return
        save_settings(share=not prefs.get("share"))
        self.open(self.selected)
        if prefs.get("share"):
            self.tray.notify(f"Je eigen catalogus openen op een ander toestel in hetzelfde netwerk: http://{socket.gethostname()}:{self.server.port}", "Free Space")

    # -------------------------------------------------------- catalogi
    @property
    def selected(self):
        return next((c for c in prefs["catalogs"] if c["id"] == prefs.get("selected")), prefs["catalogs"][0])

    def open(self, c):
        """Een catalogus openen: haar server starten en de pagina tonen."""
        for stop in list(self.thumb_stop.values()):     # miniaturen horen bij de catalogus die nu dichtgaat
            stop.set()
        with self.busy:
            save_settings(selected=c["id"])
            self.warned = None
            try:
                self.server.start(c)
            except OSError as e:
                print(e)
                message(f"{e}\n\nLogboek: {LOG}")
                return
            if self.window:
                self.window.set_title("Free Space - " + c["name"])
                self.window.load_url(f"{self.server.url}?{time.time():.0f}")     # hetzelfde adres opnieuw openen doet WebView2 niet

    def js(self, name, value=None):
        """Een functie in de pagina oproepen, als ze bestaat."""
        arg = json.dumps(value).replace("<", "\\u003c")
        self.window.evaluate_js(f"window.{name} && void {name}({arg})")

    def push(self):
        """De pagina weet nu wie je bent en welke catalogi er zijn."""
        c, wait = self.selected, prefs.get("pendingTeam") or {}
        p = {"first": self.first_time(), "user": prefs.get("user", ""), "mac": prefs.get("mac") or socket.gethostname(),
             "autostart": autostart(), "sendto": explorer_link(), "share": bool(prefs.get("share")),
             "catalogs": [{"id": x["id"], "name": x["name"], "url": x["url"]} for x in prefs["catalogs"]], "selected": c["id"]}
        if wait.get("id") == c["id"]:
            p["pendingTeam"] = wait["team"]
        self.js("winPrefs", p)
        self.sharing.push()
        self.push_pc()
        self.push_disks()
        if c["url"] and self.warned != c["id"] and not catalogs.check(c["url"]):
            self.warned = c["id"]
            print(f"{c['name']} ({c['url']}) antwoordt niet")
            self.js("winTeamDown", {"name": c["name"], "url": c["url"]})

    # -------------------------------------------------------- schijven
    def links(self, c):
        """Welke schijf van deze pc welke schijf in deze catalogus is."""
        return (prefs.get("disks") or {}).get(c["id"]) or {}

    def link(self, c, v, disk):
        every = dict(prefs.get("disks") or {})
        every[c["id"]] = dict(self.links(c), **{v["id"]: {"uuid": disk["uuid"], "id": disk["id"]}})
        save_settings(disks=every)

    def catalog_disks(self):
        return catalogs.api(self.server.direct, "api/disks", 20)

    def push_disks(self):
        """De pagina toont welke schijven uit de catalogus nu aan deze pc hangen."""
        try:
            here, links = self.catalog_disks() if self.volumes else [], self.links(self.selected)
        except (OSError, ValueError):
            return
        on = [(d, v) for v in self.volumes for d in [disks.remembered(links, v, here)] if d]
        done = prefs.get("thumbsDone") or []
        self.thumb_state = {**{d["name"]: {"state": "done"} for d, v in on if [self.selected["id"], v["id"]] in done},
                            **{n: s for n, s in self.thumb_state.items() if n in self.thumb_stop}}
        self.push_thumbs()
        self.js("winMounted", [{"uuid": d["uuid"], "name": d["name"], "letter": v["letter"], "total": v["capacity"], "free": v["free"], "eject": eject.external(v["letter"])} for d, v in on])

    # -------------------------------------------------------- deze pc zelf
    def pc_name(self):
        """Eens ingelezen houdt de pc haar naam in die catalogus, anders staat ze er na een andere naam twee keer in."""
        c = self.selected["id"]
        return (prefs.get("pcNames") or {}).get(c) or self.pc_alias.get(c) or prefs.get("mac") or socket.gethostname()

    def free_name(self):
        """Heet een ander toestel in deze catalogus al zo, dan krijgt deze pc een andere naam: ze mag dat toestel niet vervangen."""
        c = self.selected["id"]
        if c in (prefs.get("pcNames") or {}):
            return
        here = self.catalog_disks()
        used = {d["name"].casefold() for d in here} | {str(d["uuid"])[4:].casefold() for d in here if str(d["uuid"]).startswith("mac:")}
        base = name = prefs.get("mac") or socket.gethostname()
        i = 1
        while name.casefold() in used:
            name, i = f"{base} (pc{'' if i == 1 else ' ' + str(i)})", i + 1
        self.pc_alias[c] = name

    @staticmethod
    def pc_folders():
        return pc.folders(prefs.get("pcFolders") or {})

    def push_pc(self):
        try:
            self.free_name()
        except (OSError, ValueError):
            pass                                        # catalogus antwoordt niet: dan valt er ook niets te vervangen
        self.js("winPc", {"name": self.pc_name(), "folders": [{"name": f["name"], "label": f["name"]} for f in self.pc_folders()]})

    def pc_folder(self, name=None):
        """Een map weghalen (name), of een nieuwe laten kiezen. De pagina krijgt het pad niet."""
        own = prefs.get("pcFolders") or {}
        if name:
            own = pc.remove(own, name)
        else:
            got = self.dialog(self.webview.FileDialog.FOLDER, directory=os.path.expanduser("~"))
            if not got:
                return
            try:
                own = pc.add(own, got[0], eject.external)
            except OSError as e:
                return self.js("winPcError", str(e))
        save_settings(pcFolders=own, pcRead={})         # een catalogus op deze pc volgt meteen, zie pc_due
        self.pc_tried = 0
        self.push_pc()

    def live_list(self, m):
        try:
            items = pc.listing(self.pc_folders(), m.get("path") or "/")
        except OSError as e:
            print("Map op deze pc:", e)
            items = []
        self.js("winLiveList", {"req": m.get("req"), "items": items})

    def pc_due(self):
        """Een catalogus op deze pc zelf leest de pc elke dag vanzelf in. Naar een team gaat er nooit iets zonder klik."""
        c = self.selected
        return (self.ready.is_set() and not c["url"] and prefs.get("welcomed") and prefs.get("user") and not self.scanning.locked()
                and time.time() - ((prefs.get("pcRead") or {}).get(c["id"]) or 0) > 20 * 3600 and time.time() - self.pc_tried > 3600)

    def make_room(self):
        """Wat je zelf vraagt gaat voor: het vanzelf inlezen stopt en begint later opnieuw."""
        if self.quiet:
            self.quiet = False                          # ook als de draad nog moet beginnen
            self.scan_stop.set()
            if self.scanning.acquire(timeout=30):
                self.scanning.release()
            self.pc_tried = time.time() - 3540          # over een minuut opnieuw

    def pc_index(self, user, quiet=False):
        c = self.selected
        if not self.scanning.acquire(timeout=1):
            return
        if quiet and not self.quiet:                    # intussen vroeg je zelf iets
            self.scanning.release()
            return
        tell = (lambda *a: None) if quiet else self.js
        try:
            self.scan_stop.clear()
            if quiet and not self.quiet:
                raise disks.Cancelled
            self.free_name()
            t0, name, fl, stop = time.time(), self.pc_name(), self.pc_folders(), self.scan_stop.is_set
            # de server weigert dit ook zelf, maar dan pas na het inlezen
            if c["url"] and not catalogs.api(self.server.direct, "api/team", 20).get("share_macs"):
                raise OSError("In deze catalogus worden computers niet ingelezen. Je ziet deze pc wel live.")
            if not fl:
                raise OSError("Er staat geen enkele map op de lijst.")
            print(f"Deze pc ({name}): inlezen gestart, {', '.join(f['name'] for f in fl)}")
            say = lambda main, sub="", pct=None: tell("winScan", {"main": main, "sub": sub, "pct": pct})
            rows, unread = pc.scan(fl, lambda n, size, where: say(f"{n:,} bestanden, {size / 1e9:.1f} GB".replace(",", "."), where), stop)
            info = {"uuid": "mac:" + name, "name": name, "fs": None, "capacity": None, "free": None, "kind": "intern", "is_mount": True,
                    "folders": [{"name": f["name"], "label": f["name"]} for f in fl]}
            r = disks.upload(self.server.direct, info, user, "new", rows, lambda n, total: say("Opslaan in de catalogus…", "", n / total * 95), stop)
            save_settings(pcNames=dict(prefs.get("pcNames") or {}, **{c["id"]: name}), pcRead=dict(prefs.get("pcRead") or {}, **{c["id"]: time.time()}))
            print(f"Deze pc: klaar, {r['files']} bestanden")
            tell("winScanDone", {"result": r, "secs": time.time() - t0, "unread": unread[:20], "unreadCount": len(unread), "pc": True})
            if quiet:
                self.push_pc()                          # de pagina haalt de lijst opnieuw op
        except disks.Cancelled:
            print("Inlezen gestopt")
            tell("winScanDone", {"cancelled": True})
        except (OSError, ValueError, KeyError) as e:
            print("Deze pc inlezen mislukt:", e)
            tell("winScanDone", {"error": str(e)})
        finally:
            self.quiet = False
            self.scanning.release()

    def dialog(self, *a, **k):
        """Een bestand of map kiezen. Windows maakt die map tot werkmap van het programma, en dan kan de schijf niet meer uit."""
        try:
            return self.window.create_file_dialog(*a, **k)
        finally:
            os.chdir(DATA)

    def eject(self, name):
        here, links = self.catalog_disks(), self.links(self.selected)
        v = next((v for v in disks.mounted() if (disks.remembered(links, v, here) or {}).get("name") == name), None)
        error, s = "", self.sharing
        inside = lambda p: os.path.splitdrive(p)[0].upper() == v["letter"].upper()
        try:
            if not v:
                raise OSError("Ze hangt niet meer aan deze pc.")
            if self.scanning.locked():
                raise OSError("Er wordt nog een schijf ingelezen. Wacht tot dat klaar is.")
            if s.job and any(inside(p) for p in s.paths) or s.incoming and inside(s.last_dest):
                raise OSError("Er worden nog bestanden verstuurd of ontvangen.")
            os.chdir(DATA)
            # het beeldje dat bezig is houdt een bestand open. Ook van een andere partitie op dezelfde schijf: die gaat mee uit
            disk, stops = eject.number("\\\\.\\" + v["letter"]), []
            for o in disks.mounted():
                d = disks.remembered(links, o, here)
                if d and d["name"] in self.thumb_stop and eject.number("\\\\.\\" + o["letter"]) == disk:
                    stops.append(d["name"])
                    self.thumb_stop[d["name"]].set()
            end = time.time() + 8
            while any(n in self.thumb_stop for n in stops) and time.time() < end:
                time.sleep(.1)
            eject.eject(v["letter"])
            print(f"Schijf {name} ({v['letter']}) uitgeworpen")
        except OSError as e:
            error = str(e)
            print(f"Schijf {name} uitwerpen: {error}")
        self.volumes = disks.mounted()
        self.push_disks()                               # zet ook de knop terug als het niet lukte
        self.js("winEjected", {"name": name, "error": error})

    def watch_disks(self):
        while not self.done.wait(3):
            if self.pc_due():
                self.quiet, self.pc_tried = True, time.time()
                threading.Thread(target=self.pc_index, args=(prefs["user"], True), daemon=True).start()
            now = disks.mounted()
            if [v["id"] for v in now] != [v["id"] for v in self.volumes]:
                self.volumes = now
                if self.ready.is_set():
                    self.push_disks()

    def disk_list(self):
        """Voor het venster Schijf indexeren: wat hangt eraan, en welke schijf uit de catalogus is dat."""
        self.volumes = disks.mounted()
        try:
            here, links = self.catalog_disks(), self.links(self.selected)
            known = {v["id"]: disks.remembered(links, v, here) for v in self.volumes}
            taken = [d["id"] for d in known.values() if d]
            out = [dict(v, card=disks.is_card(v), known=known[v["id"]] and known[v["id"]]["name"],
                        maybe=[] if known[v["id"]] else disks.candidates(self.server.direct, v, here, taken)) for v in self.volumes]
            self.js("winDisks", {"disks": out})
        except (OSError, ValueError) as e:
            print("Schijven opvragen:", e)
            self.js("winDisks", {"error": "De catalogus antwoordt niet."})

    def disk_index(self, m, text):
        c = self.selected
        if not self.scanning.acquire(timeout=1):
            return
        try:
            self.scan_stop.clear()
            v = next((v for v in disks.mounted() if v["id"] == text("disk")), None)
            if not v:
                raise OSError("De schijf hangt niet meer aan deze pc.")
            here, stop, t0 = self.catalog_disks(), self.scan_stop.is_set, time.time()
            d = disks.remembered(self.links(c), v, here) or next((d for d in here if d["uuid"] == text("same")), None)
            if text("same") and not d:
                raise OSError("Die schijf staat niet meer in de catalogus.")
            name = d["name"] if d else (v["name"] or text("name"))
            if not name:
                raise OSError("Geef de schijf een naam.")
            info = {"uuid": d["uuid"] if d else disks.new_uuid(name, v, here), "name": name, "fs": v["fs"], "capacity": v["capacity"],
                    "free": v["free"], "kind": None if d else text("kind") or None, "is_mount": True}
            print(f"Schijf {name} ({v['letter']}): inlezen gestart")
            say = lambda main, sub="", pct=None: self.js("winScan", {"main": main, "sub": sub, "pct": pct})
            rows, unread = disks.scan(v["root"], lambda n, size, where: say(f"{n:,} bestanden, {size / 1e9:.1f} GB".replace(",", "."), where), stop)
            if len(rows) == 1:
                raise OSError("Deze schijf is leeg. Er is niets gewijzigd in de catalogus.")
            if unread:
                print(f"Schijf {name}: niet te lezen: {', '.join(unread[:20])}")
            r = disks.upload(self.server.direct, info, text("user"), "same" if d else "new", rows,
                             lambda n, total: say("Opslaan in de catalogus…", "", n / total * 95), stop)
            new = next((x for x in self.catalog_disks() if x["id"] == r["disk_id"]), None)
            if new:
                self.link(c, v, new)
            print(f"Schijf {name}: klaar, {r['files']} bestanden")
            self.thumb_done(c, v, False)                # er kunnen nieuwe bestanden bij zijn
            self.push_disks()
            self.js("winScanDone", {"result": r, "secs": time.time() - t0, "unread": unread[:20], "unreadCount": len(unread), "thumbs": bool(m.get("thumbs"))})
            if m.get("thumbs") and new and new["name"] not in self.thumb_stop:
                threading.Thread(target=self.thumbs, args=(new["name"],), daemon=True).start()
        except disks.Cancelled:
            print("Inlezen gestopt")
            self.js("winScanDone", {"cancelled": True})
        except (OSError, ValueError, KeyError) as e:
            print("Inlezen mislukt:", e)
            self.js("winScanDone", {"error": str(e)})
        finally:
            self.scanning.release()

    # -------------------------------------------------------- miniaturen
    def push_thumbs(self):
        self.js("winThumbs", self.thumb_state)

    def thumb_done(self, c, v, yes):
        rest = [x for x in prefs.get("thumbsDone") or [] if x != [c["id"], v["id"]]]
        save_settings(thumbsDone=rest + [[c["id"], v["id"]]] * yes)

    def thumbs(self, name):
        """Miniaturen maken voor een aangesloten schijf, of stoppen als dat al bezig is."""
        if name in self.thumb_stop:
            self.thumb_stop[name].set()
            return
        c, base = self.selected, self.server.direct
        here, links = self.catalog_disks(), self.links(c)
        v = next((v for v in disks.mounted() for d in [disks.remembered(links, v, here)] if d and d["name"] == name), None)
        if not v:
            return
        stop = self.thumb_stop[name] = threading.Event()
        self.thumb_state[name] = {"state": "wait", "pct": 0}
        self.push_thumbs()
        ended = False
        try:
            with self.thumb_turn:
                ended = not stop.is_set() and self.make_thumbs(c, base, v, name, stop)
        except disks.Cancelled:
            print(f"Miniaturen {name}: gestopt")
        except (OSError, ValueError, KeyError) as e:
            print(f"Miniaturen {name}: gestopt, {e}")
        finally:
            del self.thumb_stop[name]
            self.thumb_state.pop(name, None)
            if ended:
                self.thumb_done(c, v, True)
                self.thumb_state[name] = {"state": "done"}
            self.push_thumbs()

    def make_thumbs(self, c, base, v, name, stop):
        """True als de hele schijf nagekeken is. Wat er al is (ook van de Mac), wordt niet opnieuw gemaakt."""
        def state(pct):
            self.thumb_state[name] = {"state": "run", "pct": pct}
            self.push_thumbs()
        state(0)
        rows, _ = disks.scan(v["root"], cancelled=stop.is_set)
        items, have = thumbs.media(rows), set()
        for i in range(0, len(items), 500):
            have.update(disks.post(base, "api/thumbs_have", {"keys": [k for k, _ in items[i:i + 500]]})["have"])
        bad = set(prefs.get("thumbBad") or [])
        todo = [(k, rel) for k, rel in items if k not in have and k not in bad]
        print(f"Miniaturen {name}: {len(items)} foto's en clips, {len(todo)} te maken")
        maker, batch, made, failed, stuck, last = thumbs.Maker(thumbs.command(BUNDLED, os.path.abspath(__file__))), [], 0, {}, 0, time.time()
        try:
            for n, (k, rel) in enumerate(todo):
                if stop.is_set():
                    break
                data = maker.ask(v["root"].rstrip("\\") + rel.replace("/", "\\"))
                if data:
                    batch.append({"k": k, "d": data})
                    made, stuck = made + 1, 0
                else:
                    if not os.path.isdir(v["root"]):
                        raise OSError("de schijf is losgekoppeld")
                    ext = disks.ext_of(rel)
                    failed[ext] = failed.get(ext, 0) + 1
                    stuck = stuck + 1 if data is None else 0
                    if data is None:
                        bad.add(k)
                        save_settings(thumbBad=sorted(bad))
                        print(f"Miniaturen {name}: {rel} reageert niet, overgeslagen")
                    if stuck == 3:
                        self.tray.notify(f"Drie bestanden na elkaar op {name} reageerden niet. Miniaturen maken is gestopt.", "Free Space")
                        raise OSError("drie bestanden na elkaar reageerden niet")
                if len(batch) >= 40:
                    disks.post(base, "api/thumb_upload", {"items": batch})
                    batch = []
                if time.time() - last > 1:
                    last = time.time()
                    state(int((len(items) - len(todo) + n + 1) / len(items) * 100))
        finally:
            maker.close()
            if batch:
                disks.post(base, "api/thumb_upload", {"items": batch})
        print(f"Miniaturen {name}: {'gestopt' if stop.is_set() else 'klaar'}, {made} gemaakt" + (f", niet gelukt: {failed}" if failed else ""))
        return not stop.is_set()

    # -------------------------------------------------------- sturen en ontvangen
    @staticmethod
    def receive_mode():
        m = prefs.get("receive")
        return m if m in sharing.MODES else "always"

    def make_sharing(self, window):
        def push(state):
            self.ask_changed(state["ask"])
            if self.ready.is_set() and not self.quitting:
                self.js("winSend", state)

        def notify(text):
            if not self.looking():                      # ook als het venster achter een ander programma staat
                self.tray.notify(text, "Free Space")
        self.sharing = sharing.Sharing(os.path.join(DATA, "toestel"), prefs.get("mac") or socket.gethostname(), push, self.attention, notify,
                                       mode=self.receive_mode(), window=window, custom=prefs.get("recvFolder"), pick=True, projects=self.find_projects)

    def looking(self):
        """Staat Free Space vooraan?"""
        u = ctypes.windll.user32
        u.GetForegroundWindow.restype = ctypes.c_void_p
        if not self.ready.is_set() or not self.window.native.Visible:
            return False
        h = self.window.native.Handle.ToInt64()         # klein in de taakbalk kan Windows het nog altijd als voorste venster opgeven
        return u.GetForegroundWindow() == h and not u.IsIconic(ctypes.c_void_p(h))

    def attention(self):
        """Iemand wil iets sturen. Kijk je naar Free Space, dan staat de vraag daar al. Anders een melding, en geen venster dat opspringt."""
        s, a = self.sharing, self.sharing.asking
        if not a or self.looking():
            return
        n, size = a["count"], a["total"]
        size = f"{size / 1e9:.1f} GB" if size >= 1e9 else f"{size / 1e6:.1f} MB" if size >= 1e6 else f"{max(1, round(size / 1e3))} KB" if size else "0 KB"

        def done(yes):
            self.asked = None
            if yes is None:
                return self.show()
            self.accepted = a["id"] if yes else None
            s.answer(a["id"], yes)
        self.asked = a["id"]
        where = f"Hoort bij {a['project']['name']}: klik hier voor die map. Aannemen = Downloads." if a["project"] else "Komt in Downloads."
        what = "een bestand" if n == 1 else f"{n:,} bestanden".replace(",", ".")
        if not self.notice.ask(f"{a['who']} wil je {what} sturen", f"{', '.join(a['names'][:2])}{'…' if n > 2 else ''} ({size.replace('.', ',')}). {where}", done):
            self.asked = None
            self.show()
        elif s.asking is not a:                         # al voorbij terwijl de melding kwam
            self.ask_changed(None)

    def ask_changed(self, a):
        if self.sharing:                                # de stand kan van net voor de vraag zijn: dan zou een verse melding meteen dichtgaan
            a = self.sharing.asking
        if self.asked and (a or {}).get("id") != self.asked:                       # beantwoord of te laat: de melding weg
            self.asked = None
            self.notice.close()
        if a and a["id"] == self.accepted and a["note"]:                            # aannemen ging niet: de keuze voor een andere map staat in het venster
            self.accepted = None
            threading.Thread(target=self.show, daemon=True).start()

    # -------------------------------------------------------- uit Verkenner
    def signal(self):
        """Free Space werd nog eens gestart: het venster tonen, en sturen wat Verkenner meegaf."""
        self.show()
        paths = sendto.collect(os.path.join(DATA, "stuur"))
        if paths and self.sharing and self.ready.is_set():
            print(f"Uit Verkenner: {len(paths)} gekozen")
            self.sharing.alias = prefs.get("mac") or socket.gethostname()
            self.sharing.open(True)
            for _ in range(60):                         # net gestart: de pagina moet er eerst staan
                if self.window.evaluate_js("!!(window.sendShow && window.__scPrefs)"):
                    break
                time.sleep(.5)
            self.js("sendShow")
            if not self.sharing.job:
                self.offer([p for p in paths if os.path.exists(p)], len(paths))

    def offer(self, found, wanted):
        """Klaarzetten om te sturen. Wat alleen in OneDrive staat blijft daar: lezen zou het downloaden."""
        s, away = self.sharing, {p: pc.cloud_only(p) for p in found}
        s.take([p for p in found if not away[p]], wanted - sum(1 for p in found if away[p]))
        if any(away.values()):
            n = sum(away.values())
            s.result = {"error": ("Eén bestand staat" if n == 1 else f"{n} bestanden staan") + " alleen in OneDrive en niet op deze pc. Free Space downloadt ze niet vanzelf. "
                                 "Klik er in Verkenner met rechts op, kies Altijd behouden op dit apparaat en probeer opnieuw."}
            s.push()

    def set_receive(self, mode):
        if mode in sharing.MODES:
            save_settings(receive=mode)
            self.sharing.set_mode(mode)

    def send_items(self, s, m, uuid):
        """Rechtermuisknop in de catalogus: bestanden en mappen van een schijf die aan deze pc hangt."""
        s.alias = prefs.get("mac") or socket.gethostname()
        s.open(True)
        if s.job:                                       # eerst afwerken wat bezig is, het venster toont dat
            return
        wanted = [str(p) for p in m.get("paths") or []]
        if uuid == "@pc":
            fl = self.pc_folders()
            found = [p for p in (pc.resolve(fl, w) for w in wanted) if p]
            return self.offer(found, len(wanted))
        try:
            here, links = self.catalog_disks(), self.links(self.selected)
            v = next((v for v in disks.mounted() if (disks.remembered(links, v, here) or {}).get("uuid") == uuid), None)
        except (OSError, ValueError):
            v = None
        found = [p for p in (disks.inside(v, w) for w in wanted) if p] if v else []
        s.add(found, fresh=True)
        if len(found) < len(wanted):
            s.result = {"error": f"{len(wanted) - len(found)} van {len(wanted)} niet gevonden op de schijf. Lees ze opnieuw in als er iets verplaatst is."
                        if v else "De schijf hangt niet meer aan deze pc."}
            s.push()

    def find_projects(self, names):
        """Projecten met zo'n naam op een schijf die nu aan deze pc hangt: uit de catalogus, en nagekeken op de schijf.
        De catalogus noemt alleen de naam van de schijf. Dragen er twee dezelfde naam, dan is het niet duidelijk welke, dus geen van beide."""
        want = {sharing._same(n) for n in names}
        rows = [p for p in catalogs.api(self.server.direct, "api/project_places", 2) if sharing._same(p["name"]) in want]
        if not rows:
            return []
        here, links, me = self.catalog_disks(), self.links(self.selected), "mac:" + self.pc_name()
        on = {d["uuid"]: v for v in disks.mounted() for d in [disks.remembered(links, v, here)] if d}
        out = []
        for p in rows:
            same = [d for d in here if d["name"] == p["disk"]]
            if len(same) != 1:
                continue
            u = same[0]["uuid"]
            full = pc.resolve(self.pc_folders(), p["path"]) if u == me else disks.inside(on[u], p["path"]) if u in on else None
            if full and os.path.isdir(full):
                out.append({"name": p["name"], "path": full, "disk": p["disk"]})
        return out

    def share_command(self, cmd, m, text):
        s = self.sharing
        if cmd == "sendOpen":
            s.alias = prefs.get("mac") or socket.gethostname()
            s.open(True)
        elif cmd == "sendClose":
            s.open(False)
        elif cmd == "sendItems":
            self.send_items(s, m, text("disk"))
        elif cmd == "sendPick":
            kind = self.webview.FileDialog
            got = self.dialog(kind.FOLDER) if m.get("folder") else self.dialog(kind.OPEN, allow_multiple=True)
            if got:
                s.add(got)
        elif cmd == "sendClear":
            s.clear()
        elif cmd == "sendFind":
            s.find(text("address"))
        elif cmd == "sendGo":
            s.go(text("id"))
        elif cmd == "sendStop":
            s.stop()
        elif cmd == "recvSet":
            self.set_receive(text("mode"))
        elif cmd == "recvPlace":
            s.choose(m.get("custom") is True, project=m.get("project") is True)      # nooit een pad van de pagina
        elif cmd == "recvPick":
            got = self.dialog(self.webview.FileDialog.FOLDER, directory=s.custom if os.path.isdir(s.custom) else "")
            if got:
                save_settings(recvFolder=os.path.abspath(got[0]))
                s.choose(True, os.path.abspath(got[0]))
        elif cmd == "recvAnswer":
            s.answer(text("id"), m.get("yes") is True)
        elif cmd == "recvStop":
            s.stop_incoming()
        elif cmd == "recvFolder":
            if os.path.isdir(s.last_dest):
                os.startfile(s.last_dest)

    def keys(self, key):
        """Knip, kopieer, plak... uit het menu: dezelfde toets als op het toetsenbord, alleen in ons eigen venster."""
        u = ctypes.windll.user32
        u.GetForegroundWindow.restype = ctypes.c_void_p
        if key in list("ZYXCVA") and u.GetForegroundWindow() == self.window.native.Handle.ToInt64():
            for code, up in ((0x11, 0), (ord(key), 0), (ord(key), 2), (0x11, 2)):
                u.keybd_event(code, 0, up, 0)

    def first_time(self):
        """Welkomstscherm: nooit als er al schijven in de catalogus staan."""
        return not prefs.get("welcomed") and len(prefs["catalogs"]) == 1 and catalogs.disk_count(os.path.join(folder(self.selected), "catalog.db")) == 0

    def command(self, cmd, m):
        text = lambda k: str(m.get(k) or "").strip()
        cats = prefs["catalogs"]
        known = next((c for c in cats if c["id"] == text("id")), None)
        if cmd in ("diskIndex", "pcIndex", "eject", "share", "catSelect", "catNew", "catRename", "catRemove"):
            self.make_room()
        if cmd == "obProbe":
            self.js("obProbeResult", dict(catalogs.probe(text("url"), cats), input=text("url")))
        elif cmd == "obFind":
            self.js("obFindResult", catalogs.search(cats))
        elif cmd == "obPick":
            d = self.dialog(self.webview.FileDialog.FOLDER)
            if d:
                self.js("obPickResult", {"kind": text("kind"), "name": os.path.basename(d[0].rstrip("\\/")), "folders": catalogs.project_folders(d[0])})
        elif cmd == "obTeamSaved":
            save_settings(pendingTeam=None)
        elif cmd == "obDone":
            self.welcome_done(m, text)
        elif cmd == "diskList":
            self.disk_list()
        elif cmd == "diskIndex":
            self.disk_index(m, text)
        elif cmd == "thumbs":
            self.thumbs(text("name"))
        elif cmd.startswith("send") or cmd.startswith("recv"):
            self.share_command(cmd, m, text)
        elif cmd == "liveList":
            self.live_list(m)
        elif cmd == "pcIndex":
            self.pc_index(text("user"))
        elif cmd == "pcFolder":
            self.pc_folder(text("name") or None)
        elif cmd == "eject":
            self.eject(text("name"))
        elif cmd == "diskStop":
            self.scan_stop.set()
        elif cmd == "key":
            self.keys(text("key"))
        elif cmd == "hide":
            self._hide()
        elif cmd == "quit":
            self.quit()
        elif cmd == "log":
            subprocess.Popen(["notepad.exe", LOG])
        elif cmd == "autostart":
            autostart(not autostart())
            self.push()
        elif cmd == "explorer":
            explorer_link(not explorer_link())
            self.push()
        elif cmd == "share" and not self.scanning.locked():
            self.toggle_share()
        elif self.scanning.locked():
            pass                                        # eerst het inlezen afwerken, dan pas van catalogus wisselen
        elif cmd == "catSelect" and known:
            self.open(known)
        elif cmd == "catNew" and text("name"):
            c = catalogs.make(cats, text("name"))
            save_settings(catalogs=cats + [c], welcomed=True)
            print(f"Catalogus {c['name']} gemaakt")
            self.open(c)
        elif cmd == "catRename" and known and text("name"):
            save_settings(catalogs=[dict(c, name=text("name")[:60]) if c is known else c for c in cats])
            self.window.set_title("Free Space - " + self.selected["name"])
            self.push()
        elif cmd == "catRemove" and known and len(cats) > 1:
            self.remove(known)

    def remove(self, c):
        """Alleen uit de lijst: de gegevens blijven staan, bij het team of in de map op deze pc."""
        was = self.selected is c
        save_settings(catalogs=[x for x in prefs["catalogs"] if x is not c])
        print(f"Catalogus {c['name']} uit de lijst gehaald" + ("" if c["url"] else f", de gegevens blijven in {folder(c)}"))
        if was:
            self.open(prefs["catalogs"][0])
        else:
            self.push()

    def welcome_done(self, m, text):
        save_settings(welcomed=True, **{k: text(k) for k in ("user", "mac") if text(k)})
        if m.get("skipped"):
            return self.push()
        cats, name = prefs["catalogs"], text("catalogName") or "Mijn schijven"
        if m.get("mode") == "team" and text("url"):
            url = text("url").rstrip("/")
            c = next((x for x in cats if x["url"] == url), None)
            if not c:
                c = catalogs.make(cats, name, url)
                # wie bij een team aansluit, heeft de lege "Mijn schijven" van een nieuwe installatie niet nodig
                empty = lambda x: x["id"] == "eigen" and catalogs.disk_count(os.path.join(DATA, "catalog.db")) == 0
                save_settings(catalogs=[x for x in cats if not empty(x)] + [c])
                print(f"Catalogus {name} toegevoegd: {url}")
        else:
            c = self.selected if not self.selected["url"] else next((x for x in cats if not x["url"]), None)
            if not c:
                c = catalogs.make(cats, name)
                save_settings(catalogs=cats + [c])
        if isinstance(m.get("team"), dict):
            save_settings(pendingTeam={"id": c["id"], "team": m["team"]})
        if c["id"] == self.selected["id"] and prefs.get("selected") == c["id"]:
            self.push()                                 # zelfde catalogus: de pagina bewaart de teaminstellingen meteen
        else:
            self.open(c)

    def make_tray(self):
        import pystray
        from PIL import Image
        item, sep = pystray.MenuItem, pystray.Menu.SEPARATOR
        image = Image.open(os.path.join(ROOT, "icon.png"))
        self.tray = pystray.Icon(INSTANCE, image, "Free Space", pystray.Menu(
            item("Free Space openen", self.show, default=True),
            item("Openen in de browser", lambda: webbrowser.open(self.server.url)),
            sep,
            item("Tonen in Kopiëren naar van Verkenner", lambda: explorer_link(not explorer_link()), checked=lambda _: explorer_link()),
            item("Starten bij het aanmelden", lambda: autostart(not autostart()), checked=lambda _: autostart()),
            item("Bereikbaar voor andere toestellen", self.toggle_share, checked=lambda _: bool(prefs.get("share"))),
            item("Altijd bestanden ontvangen, ook zonder venster", lambda: self.set_receive("open" if self.receive_mode() == "always" else "always"), checked=lambda _: self.receive_mode() == "always", visible=bool(self.webview)),
            sep,
            item("Catalogusmap tonen", lambda: os.startfile(DATA)),
            item("Logboek tonen", lambda: subprocess.Popen(["notepad.exe", LOG])),
            sep,
            item("Helemaal stoppen", self.quit)))
        self.tray.run_detached()

    def run(self, hidden):
        self.make_tray()
        if self.webview:
            threading.Thread(target=self.watch_disks, daemon=True).start()
        if not self.webview:
            if not hidden:
                self.show()
            self.done.wait()
            return
        w = self.webview
        w.settings["ALLOW_DOWNLOADS"] = True
        self.window = w.create_window("Free Space - " + self.selected["name"], self.server.url, js_api=Bridge(self), width=prefs.get("width", 1360), height=prefs.get("height", 860),
                                      min_size=(900, 560), hidden=hidden, background_color="#161618", text_select=True)
        self.make_sharing(window=not hidden)
        self.window.events.closing += self.closing
        self.window.events.resized += self.resized
        self.window.events.loaded += lambda: threading.Thread(target=self.push, daemon=True).start()
        store = os.path.join(os.environ.get("LOCALAPPDATA") or DATA, INSTANCE, "venster")
        edge = f"{webview2_version().split('.')[0]}.0.0.0"
        agent = f"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/{edge} Safari/537.36 Edg/{edge} FreeSpace-Windows"
        w.start(self.ready.set, gui="edgechromium", private_mode=False, storage_path=store, user_agent=agent)


def message(text):
    ctypes.windll.user32.MessageBoxW(None, text, "Free Space", 0x10)


def main():
    global prefs
    os.makedirs(DATA, exist_ok=True)
    if "--miniaturen" in sys.argv[:2]:
        return thumbs.worker()
    if "--server" in sys.argv[:2]:
        log_to_file()
        return serve_child()
    if "--stuur" in sys.argv[:2]:                       # uit Verkenner: klaarleggen, en dan het gewone starten
        sendto.leave(os.path.join(DATA, "stuur"), sys.argv[2:])
    hidden = "--achtergrond" in sys.argv[:2]
    app, started = None, threading.Event()

    def show():
        if started.wait(60) and app:
            app.signal()
    if not first_instance(show):
        return
    open_log()
    prefs = load_settings()
    cats = [c for c in prefs.get("catalogs") or [] if catalogs.valid(c)]
    save_settings(catalogs=cats or catalogs.first_list())
    save_settings(selected=App.selected.fget(None)["id"])
    try:
        server = Server()
        server.start(App.selected.fget(None))
        webview = None
        try:
            import webview
            if not webview2_version():
                print("WebView2 ontbreekt: de catalogus opent in de browser.")
                webview = None
        except ImportError as e:
            print("Geen eigen venster:", e)
        app = App(server, webview)
        started.set()
        if prefs.get("sendto") is None and BUNDLED and INSTANCE == "FreeSpace" or prefs.get("sendto"):
            explorer_link(True)                         # standaard aan, en juist als het programma verhuisd is
        if not hidden and os.path.isdir(os.path.join(DATA, "stuur")):
            threading.Thread(target=app.signal, daemon=True).start()
        app.run(hidden)
        server.stop()
        print("Gestopt.")
    except Exception as e:
        import traceback
        traceback.print_exc()
        message(f"Free Space kan niet starten.\n\n{e}\n\nLogboek: {LOG}")
        sys.exit(1)


if __name__ == "__main__":
    main()

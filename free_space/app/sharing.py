# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Sturen naar en ontvangen van andere toestellen in de Mac- en de Windows-app, rond send.py.

Op het netwerk zijn we standaard altijd zolang Free Space draait (MODES: ook alleen met een open venster, of nooit), en zolang er iets
loopt. Elk binnenkomend verzoek wordt gevraagd; geen antwoord is weigeren. De pagina kiest nooit zelf een pad:
het programma opent het venster om te kiezen, of zoekt iets uit de catalogus op de aangesloten schijf (Windows: disks.inside, Mac: Share.inside).

Windows gebruikt de klasse Sharing rechtstreeks (launcher.py). De Mac-app start dit bestand als eigen proces, zie main()."""
import ctypes
import http.client
import json
import os
import shutil
import sys
import threading
import time
import unicodedata
import uuid

import catalog
import send

MODES = ("open", "always", "never")   # ontvangen: zolang het venster open staat, ook zonder venster (standaard), of nooit
ANSWER = 150                    # seconden om een verzoek aan te nemen; de verzender wacht er 180
# Windows waarschuwt voor deze soorten als ze van een ander toestel komen
PROGRAMS = {"exe", "msi", "msix", "appx", "bat", "cmd", "com", "ps1", "vbs", "vbe", "js", "jse", "wsf", "hta", "scr", "cpl", "lnk", "url", "reg",
            "jar", "dll", "iso", "img", "vhd", "vhdx", "docm", "xlsm", "pptm", "application", "msc", "inf", "chm", "zip", "7z", "rar"}


def downloads():
    """De map Downloads, op Windows ook als die verplaatst is."""
    if sys.platform != "win32":
        return os.path.join(os.path.expanduser("~"), "Downloads")
    out = ctypes.c_wchar_p()
    guid = (ctypes.c_byte * 16)()
    try:
        ctypes.OleDLL("ole32").CLSIDFromString(ctypes.c_wchar_p("{374DE290-123F-4565-9164-39C4925E467B}"), guid)
        ctypes.OleDLL("shell32").SHGetKnownFolderPath(guid, 0, None, ctypes.byref(out))
        return out.value
    except OSError:
        return os.path.join(os.path.expanduser("~"), "Downloads")


def mark(paths):
    """Als "van een ander toestel" aanduiden, zoals een browser doet: het systeem vraagt dan eerst of je zeker bent voor er iets start.
    Windows: programma's en archieven. Mac: alles behalve beeld, want daar kan een programma eender hoe heten."""
    if sys.platform == "darwin":
        return _quarantine([p for p in paths if p.rsplit(".", 1)[-1].lower() not in catalog.VIDEO_EXT | catalog.IMAGE_EXT])
    if sys.platform != "win32":
        return
    for p in paths:
        if p.rsplit(".", 1)[-1].lower() in PROGRAMS:
            try:
                with open(send.long_path(p) + ":Zone.Identifier", "w", encoding="ascii") as f:
                    f.write("[ZoneTransfer]\nZoneId=3\n")
            except OSError:
                pass                                    # ExFAT kent dit niet


def _quarantine(paths):
    libc = ctypes.CDLL(None, use_errno=True)
    libc.setxattr.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_uint32, ctypes.c_int]
    value = b"0081;%08x;Free Space;" % int(time.time())
    for p in paths:
        if libc.setxattr(os.fsencode(p), b"com.apple.quarantine", value, len(value), 0, 0):
            print("Sturen: niet aangeduid als gedownload:", os.path.basename(p), os.strerror(ctypes.get_errno()))


def _volume(path):
    """Schijf van een pad, voor het rondje in de pagina: "E:" op Windows, "T7" voor /Volumes/T7, leeg = de computer zelf."""
    if sys.platform == "win32":
        d = os.path.splitdrive(path)[0].upper()
        return "" if d == os.environ.get("SystemDrive", "C:").upper() else d
    p = os.path.abspath(path).split("/")
    return p[2] if len(p) > 2 and p[1] == "Volumes" else ""


# ---------------------------------------------------------------- bij welk project hoort het
MUSIC = ("music", "muziek", "audio", "sound", "geluid", "sfx")


def _same(name):
    return unicodedata.normalize("NFC", name).casefold()     # Mac en Windows schrijven een accent niet altijd gelijk


def project_of(paths, known):
    """Uit welk project komt alles wat je stuurt? {name, folder}, of None als dat niet duidelijk is.
    known(namen) = de projecten in de catalogus met zo'n naam. Staat het er nog niet in: een map die met een echte datum begint."""
    up = []
    for p in paths:
        d, chain = os.path.dirname(os.path.abspath(p)), []
        while os.path.basename(d):
            chain.insert(0, d)
            d = os.path.dirname(d)
        up.append(chain)
    if not up:
        return None
    names = {_same(p["name"]) for p in known(sorted({os.path.basename(d) for c in up for d in c}))}
    found = set()
    for c in up:
        # de buitenste map telt, zoals in de catalogus
        top = next((d for d in c if _same(os.path.basename(d)) in names or catalog.project_date(os.path.basename(d))), None)
        if not top:
            return None
        found.add((top, os.path.relpath(c[-1], top).replace(os.sep, "/")))
    if len({t for t, _ in found}) != 1:
        return None
    folders = {f for _, f in found}
    folder = folders.pop() if len(folders) == 1 else ""
    return {"name": os.path.basename(top), "folder": "" if folder == "." else folder}


def _folders(path):
    """Echte mappen, geen koppelingen: we blijven zo altijd binnen het project."""
    try:
        with os.scandir(path) as it:
            return [e.name for e in it if e.is_dir(follow_symlinks=False) and not e.name.startswith(".")]
    except OSError:
        return []


def folder_in(project, folder, files):
    """De map in dit project waar het hoort: dezelfde als bij de verzender, anders volgens de soort. None = niet duidelijk.
    We kiezen alleen uit mappen die er staan; de tekst van de verzender wordt nooit een pad."""
    at = []
    for part in [p for p in folder.split("/") if p]:
        same = [n for n in _folders(os.path.join(project, *at)) if _same(n) == _same(part)]
        if len(same) != 1:
            break
        at += same
    if at:
        return "/".join(at)
    kinds = {os.path.splitext(f)[1][1:].lower() for f in files}
    if not kinds or kinds & catalog.VIDEO_EXT:          # beeld van een camera: alleen als het bij de verzender in dezelfde map stond
        return None
    words = MUSIC if kinds <= catalog.AUDIO_EXT else ("asset",)
    fit = [n for n in _folders(project) if any(w in _same(n) for w in words)]
    # stuurt iemand de map Assets zelf, dan zou ze in Assets terechtkomen: niets voorstellen
    return fit[0] if len(fit) == 1 and not any(_same(f.split("/")[0]) == _same(fit[0]) for f in files if "/" in f) else None


class Sharing:
    """push(stand) gaat naar de pagina, front() vraagt aandacht voor een verzoek (state()["ask"]), notify(tekst) is een melding van het systeem."""
    def __init__(self, folder, alias, push, front, notify, mode="always", window=False, dest=None, multicast_port=send.PORT, custom=None, pick=False, projects=None):
        # projects(namen) = [{name, path, disk}]: projecten met die naam op een schijf die nu aan dit toestel hangt. None = niet mogelijk
        self.projects, self.use_project = projects, False
        self.folder, self.alias, self._push, self.front, self.notify = folder, alias, push, front, notify
        self.mode, self.shown, self.dest, self.multicast_port = mode if mode in MODES else "always", window, dest or downloads(), multicast_port
        # waar het komt: elke keer eerst Downloads, of de eigen map (de laatst gekozen). pick = het programma kan een map laten kiezen
        self.custom, self.pick, self.use_custom, self.last_dest = custom or "", pick, False, self.dest
        self.node, self.opened, self.counting = None, False, False
        self.opened_at, self.known, self.saved = 0, self._read_known(), 0     # toestellen die we al zagen: id > {alias, model, freeSpace, at}
        self.paths, self.items = [], []                 # gekozen om te sturen
        self.job = self.incoming = self.asking = self.result = None
        self.refused = {}
        self.lock = threading.RLock()
        self.wake = threading.Event()
        threading.Thread(target=self._loop, daemon=True).start()
        self._need()

    @property
    def receive(self):
        """Mag er nu iets binnenkomen?"""
        return self.mode == "always" or self.mode == "open" and self.shown

    # -------------------------------------------------------- op het netwerk of niet
    def _need(self):
        """Het toestel aan- of afmelden, naargelang het nodig is."""
        with self.lock:
            want = self.receive or self.opened or bool(self.job) or bool(self.incoming)      # wat loopt, werken we af
            if want and not self.node:
                shutil.rmtree(os.path.join(self.dest, send.TMP), ignore_errors=True)       # halve bestanden van een vorige keer (stroom weg)
                self._sweep(self.custom)
                self.node = send.Node(self.folder, self.alias, ask=self._ask, port=self.multicast_port, multicast_port=self.multicast_port, on_done=self._received).start()
                print(f"Sturen: op het netwerk als {self.alias}, poort {self.node.port}")
            elif not want and self.node:
                node, self.node = self.node, None
                threading.Thread(target=self._down, args=(node,), daemon=True).start()
        self.wake.set()

    @staticmethod
    def _sweep(folder):
        """Idem in de eigen map. Die kan gedeeld zijn met een andere computer, dus alleen wat ouder is dan een dag."""
        tmp = os.path.join(folder, send.TMP)
        try:
            for n in os.listdir(tmp) if folder else ():
                if time.time() - os.path.getmtime(os.path.join(tmp, n)) > 86400:
                    shutil.rmtree(os.path.join(tmp, n), ignore_errors=True)
            if folder:
                os.rmdir(tmp)
        except OSError:
            pass

    @staticmethod
    def _down(node):
        s = node._session
        if s:
            s.end()
            until = time.time() + 5
            while s.active and time.time() < until:     # een open bestand kan op Windows nog niet weg
                time.sleep(.05)
            s.clean()
        node.stop()

    def close(self):
        with self.lock:
            node, self.node = self.node, None
            if self.job:
                self.job["stop"].set()
        if node:
            self._down(node)

    def _loop(self):
        """Zoeken en voortgang: elke seconde zolang er iets te zien is, anders af en toe (het netwerk kan veranderd zijn)."""
        n = 0
        while True:
            busy = self.opened or self.incoming
            self.wake.wait(1 if busy else 60)
            self.wake.clear()
            node, n = self.node, n + 1
            if not node:
                continue
            try:
                if not busy:
                    node.refresh()
                elif not self.incoming and n % 3 == 1:
                    node.announce()
                self._remember(node)
                self._watch(node)
                if busy:
                    self.push()
                    time.sleep(.3)
            except OSError as e:
                print("Sturen:", e)

    # -------------------------------------------------------- wie zagen we al
    def _read_known(self):
        try:
            with open(os.path.join(self.folder, "gezien.json"), encoding="utf-8") as f:
                return {k: {"alias": str(v["alias"]), "model": str(v["model"]), "freeSpace": v["freeSpace"] is True, "at": float(v["at"])} for k, v in json.load(f).items()}
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            return {}

    def _remember(self, node):
        """Blijft op dit toestel. Alleen namen en wanneer, geen adressen: die veranderen."""
        fresh = False
        for p in node.peers(120):
            fresh = fresh or p["id"] not in self.known
            self.known[p["id"]] = {"alias": p["alias"], "model": p["model"], "freeSpace": p["freeSpace"], "at": p["seen"]}
        if not self.known or not fresh and time.time() - self.saved < 300:
            return
        keep = sorted(((k, v) for k, v in self.known.items() if time.time() - v["at"] < 30 * 86400), key=lambda x: -x[1]["at"])[:30]
        self.known, self.saved = dict(keep), time.time()
        path = os.path.join(self.folder, "gezien.json")
        try:
            with open(path + ".nieuw", "w", encoding="utf-8") as f:
                json.dump(self.known, f)
            os.replace(path + ".nieuw", path)
        except OSError:
            pass                                        # niet erg: dan onthouden we het alleen nu

    def _away(self, here):
        """Toestellen van de laatste 30 dagen die nu niet antwoorden. Eerst even zoeken voor we dat zeggen."""
        if time.time() - self.opened_at < 5:
            return []
        ids, names = {p["id"] for p in here}, {(p["alias"], p["model"]) for p in here}
        gone = {}                                       # opnieuw geïnstalleerd = een nieuwe sleutel: elke naam maar één keer, de laatste
        for v in sorted((v for k, v in self.known.items() if k not in ids and (v["alias"], v["model"]) not in names), key=lambda v: -v["at"]):
            gone.setdefault((v["alias"], v["model"]), v)
        return list(gone.values())[:5]

    def _watch(self, node):
        s, i = node._session, self.incoming
        if s and i and not s.over():
            files = list(s.files.values())
            try:
                half = sum(os.path.getsize(os.path.join(s.tmp, n)) for n in os.listdir(s.tmp))     # wat nog binnenkomt
            except OSError:
                half = 0
            i.update(done=min(i["total"], sum(f["size"] for f in files if f["state"] == "klaar") + half), count=sum(f["state"] == "klaar" for f in files))

        elif i and self.incoming is i and time.time() - i["at"] > 5:       # aangenomen, maar er is nooit iets begonnen
            self.incoming, self.result = None, {"error": f"Er kwam niets binnen van {i['who']}. Is er genoeg plaats vrij op deze computer?"}
            self._need()
            self.push()

    # -------------------------------------------------------- stand voor de pagina
    def state(self):
        node, job = self.node, self.job
        here = node.peers(20) if node and self.opened else []
        return {"open": self.opened, "receive": self.mode, "name": self.alias, "dest": self.dest, "items": self.items, "counting": self.counting,
                "address": ", ".join(node.addresses()) if node and self.opened else "",
                "peers": [{k: p[k] for k in ("id", "alias", "model", "ip", "freeSpace")} for p in here],
                "away": self._away(here) if node and self.opened else [],
                "job": {k: v for k, v in job.items() if k != "stop"} if job else None,
                "incoming": self.incoming, "result": self.result, "pick": self.pick, "custom": self.custom, "useCustom": self.use_custom, "useProject": self.use_project,
                "ask": {k: v for k, v in self.asking.items() if k not in ("event", "yes")} if self.asking else None}

    def push(self):
        self._push(self.state())

    def open(self, yes):
        if yes and not self.opened:
            self.opened_at = time.time()
        self.opened = yes
        if yes:
            self.result = None
        self._need()
        self.push()

    def set_mode(self, mode):
        if mode in MODES:
            self.mode = mode
            self._changed()

    def window(self, yes):
        """Het venster van Free Space gaat open of dicht (klein in het Dock of de taakbalk is nog altijd open)."""
        if yes != self.shown:
            self.shown = yes
            self.opened = self.opened and yes
            self._changed()

    def _changed(self):
        a = self.asking
        if a and not self.receive:                      # niemand kan nog antwoorden
            a["event"].set()
        self._need()
        self.push()

    # -------------------------------------------------------- sturen
    def add(self, paths, fresh=False):
        """fresh = in plaats van wat er al gekozen was."""
        if self.job:
            return
        if fresh:
            self.paths, self.items = [], []
        paths_, items = self.paths, self.items          # wordt intussen iets anders gekozen, dan tellen we voor niets
        self.result, self.counting = None, True
        self.push()
        try:
            for p in paths:
                p = os.path.abspath(p)
                if p in paths_:
                    continue
                found = send.collect([p])
                paths_.append(p)
                items.append({"name": os.path.basename(p) or p, "count": len(found), "size": sum(f[2] for f in found), "folder": os.path.isdir(p)})
        except OSError as e:
            self.result = {"error": f"Niet te lezen: {e}"}
        finally:
            if items is self.items:
                self.counting = False
        self.push()

    def take(self, paths, wanted, there=True):
        """Uit de catalogus gekozen. wanted = hoeveel er gevraagd waren, there = de schijf is aangesloten."""
        self.open(True)
        if self.job:                                    # eerst afwerken wat bezig is, het venster toont dat
            return
        self.add(paths, fresh=True)
        if len(paths) < wanted:
            self.result = {"error": f"{wanted - len(paths)} van {wanted} niet gevonden op de schijf. Lees ze opnieuw in als er iets verplaatst is."
                           if there else "De schijf is niet meer aangesloten."}
            self.push()

    def clear(self):
        self.paths, self.items, self.counting = [], [], False
        self.push()

    def find(self, address):
        """Zoeken op adres, als het netwerk toestellen niet vanzelf toont."""
        host, _, port = address.strip().partition(":")
        try:
            p = self.node.find(host, int(port or send.PORT)) if self.node and host else None
        except (OSError, ValueError, http.client.HTTPException):
            p = None
        self.result = None if p else {"error": f"Geen toestel gevonden op {address}. Staat Free Space of LocalSend daar open, en zit je op hetzelfde netwerk?"}
        self.push()

    def go(self, peer_id):
        with self.lock:
            peer = next((p for p in self.node.peers() if p["id"] == peer_id), None) if self.node else None
            if not peer or not self.paths or self.job or self.counting:
                return
            job = self.job = {"who": peer["alias"], "done": 0, "total": 0, "name": "", "waiting": True, "vol": _volume(self.paths[0]), "stop": threading.Event()}
            node, paths, self.result = self.node, list(self.paths), None
        self.push()
        last, t0 = [0], [None]

        def progress(done, total, name):
            t0[0] = t0[0] or time.time()
            if time.time() - last[0] > .3 and self.job is job:
                last[0] = time.time()
                job.update(done=done, total=total, name=name, waiting=False)
                self.push()
        try:
            r = node.send(peer, paths, progress, job["stop"].is_set, project=self._quick(lambda: project_of(paths, self._known_projects)) if peer["freeSpace"] else None)
            result = {"who": peer["alias"], "sent": r["sent"], "checked": r["checked"], "failed": [list(x) for x in r["failed"][:20]], "failedCount": len(r["failed"]),
                      "secs": time.time() - (t0[0] or time.time())}
        except (OSError, send.SendError, http.client.HTTPException, ValueError) as e:
            result = {"who": peer["alias"], "error": str(e) or type(e).__name__}
        if self.job is not job:                         # gestopt terwijl het andere toestel nog moest kiezen
            return
        print(f"Sturen naar {peer['alias']} ({', '.join(os.path.basename(p) for p in paths[:3])}{'…' if len(paths) > 3 else ''}): " + (result.get("error") or f"{result['sent']} aangekomen, {result['failedCount']} mislukt"))
        self.job, self.result = None, result
        if not result.get("error") and not result["failedCount"]:
            self.paths, self.items = [], []
        self._need()
        self.push()
        if not job["stop"].is_set():                    # zelf gestopt: dat weet je al
            n = result.get("sent", 0)
            self.notify(f"Sturen naar {peer['alias']} is niet gelukt: {result['error']}" if result.get("error") else
                        f"{n} {'bestand' if n == 1 else 'bestanden'} aangekomen bij {peer['alias']}" + (f", {result['failedCount']} niet gelukt" if result["failedCount"] else ""))

    def stop(self):
        job = self.job
        if job:
            job["stop"].set()
            if job["waiting"]:                          # het antwoord kan minuten uitblijven, daar wacht het venster niet op
                self.job, self.result = None, {"who": job["who"], "error": "Gestopt"}
                self._need()
                self.push()

    # -------------------------------------------------------- ontvangen
    def _known_projects(self, names):
        return self.projects(names) if self.projects and names else []

    @staticmethod
    def _quick(work, seconds=2):
        """Een schijf die slaapt of een catalogus die niet antwoordt, mag het sturen niet ophouden: dan maar geen voorstel."""
        got = []

        def run():
            try:
                got.append(work())
            except Exception as e:
                print(f"Sturen: project niet opgezocht: {type(e).__name__}: {e}")
        t = threading.Thread(target=run, daemon=True)
        t.start()
        t.join(seconds)
        return got[0] if got else None

    def _suggest(self, r):
        """Waar het in het project hoort, alleen als er geen twijfel is: één project met die naam, en één map die past."""
        hint = r.get("project")
        if not hint:
            return None
        there = [p for p in self._known_projects([hint["name"]]) if _same(p["name"]) == _same(hint["name"]) and os.path.isdir(p["path"])]
        if len(there) != 1:
            return None
        p = there[0]
        sub = folder_in(p["path"], hint["folder"], [f["name"] for f in r["files"]])
        return {"name": p["name"], "folder": sub, "disk": p["disk"], "path": os.path.join(p["path"], *sub.split("/"))} if sub else None

    def _ask(self, r):
        """Loopt in de draad van het verzoek. Geeft de map terug, of None om te weigeren."""
        if not self.receive or time.time() - self.refused.get(r["ip"], 0) < 30:
            return None
        fits = self._quick(lambda: self._suggest(r))
        a = self.asking = {"id": uuid.uuid4().hex, "who": r["alias"], "model": r["model"], "ip": r["ip"], "count": len(r["files"]), "total": r["total"],
                           "names": [f["name"] for f in r["files"][:5]], "note": "", "project": fits, "event": threading.Event(), "yes": False}
        self.result, self.use_custom, self.use_project = None, False, False
        self.push()
        self.front()
        answered = a["event"].wait(ANSWER)
        yes = a["yes"] and self.receive
        dest = self.last_dest = self.place()
        self.asking = None
        print(f"Ontvangen: {r['alias']} ({r['ip']}), {len(r['files'])} bestanden, {'aangenomen' if yes else 'geweigerd'}")
        if yes:
            if self.use_project:
                self._sweep(dest)
            self.incoming = {"who": r["alias"], "done": 0, "total": r["total"], "count": 0, "of": len(r["files"]), "vol": _volume(dest), "at": time.time()}
            self.wake.set()
        else:
            self.refused[r["ip"]] = time.time()
        self.push()
        if not answered:
            self.notify(f"{r['alias']} wou je {len(r['files'])} {'bestand' if len(r['files']) == 1 else 'bestanden'} sturen. Er kwam geen antwoord, dus er is niets ontvangen.")
        return dest if yes else None

    def place(self):
        a = self.asking
        if self.use_project and a and a["project"]:
            return a["project"]["path"]
        return self.custom if self.use_custom and self.custom else self.dest

    def choose(self, custom, path=None, project=False):
        """Downloads, de map in het project of de eigen map. path = een nieuwe eigen map, door het programma laten kiezen (nooit door de pagina)."""
        if path:
            self.custom = path
        self.use_custom = bool(custom and self.custom)
        self.use_project = bool(project and not custom and self.asking and self.asking["project"])
        if self.asking:
            self.asking["note"] = ""
        self.push()

    def _problem(self, total):
        """Waarom het hier niet kan, of een lege tekst. Beter nu zeggen dan weigeren als de ander al begint."""
        d = self.place()
        try:
            if d == self.dest:
                os.makedirs(d, exist_ok=True)
            elif not os.path.isdir(d):                  # niet zelf maken: de schijf kan losgekoppeld zijn
                return "Deze map is er nu niet. Is de schijf aangesloten?"
            if shutil.disk_usage(d).free < total + (200 << 20):
                return "Hier is niet genoeg plaats vrij. Kies een andere map."
            probe = os.path.join(d, ".freespace-" + uuid.uuid4().hex)
            os.close(os.open(probe, os.O_CREAT | os.O_EXCL | os.O_WRONLY))
            os.unlink(probe)
        except OSError:
            return "In deze map mag Free Space niet schrijven. Kies een andere map."
        return ""

    def answer(self, ask_id, yes):
        a = self.asking
        if a and a["id"] == ask_id:
            a["note"] = self._problem(a["total"]) if yes else ""
            if a["note"]:
                return self.push()
            a["yes"] = yes
            a["event"].set()

    def stop_incoming(self):
        node = self.node
        if node and node._session:
            node._session.end()

    def _received(self, r):
        i, self.incoming = self.incoming or {}, None
        mark(r["placed"])
        who = i.get("who", "")
        print(f"Ontvangen van {who}: {len(r['placed'])} op hun plek, {len(r['missing'])} niet aangekomen")
        self._need()
        self.result = {"who": who, "received": len(r["placed"]), "missing": len(r["missing"]), "names": [os.path.basename(p) for p in r["placed"][:3]], "dest": self.last_dest}
        self.push()
        self.notify(f"{len(r['placed'])} {'bestand' if len(r['placed']) == 1 else 'bestanden'} ontvangen van {who}" + (f", {len(r['missing'])} niet aangekomen" if r["missing"] else ""))


# ---------------------------------------------------------------- als eigen proces, voor de Mac-app
def main():
    """Eén JSON per regel. Op stdin: {"cmd": ...}, op stdout: {"state": ...}, {"front": true} of {"notify": tekst}. Wat we printen
    komt op stderr, in het logboek van de app. Sluit de app stdin (ook als ze crasht), dan stoppen wij ook."""
    first = json.loads(sys.stdin.readline())
    out, sys.stdout, lock = sys.stdout, sys.stderr, threading.Lock()

    def say(**m):
        try:
            with lock:
                out.write(json.dumps(m) + "\n")
                out.flush()
        except (OSError, ValueError):
            os._exit(0)
    wait, answers = threading.Condition(), {}

    def projects(names):
        """De app kent de catalogus en de schijven: daar vragen, het antwoord komt op stdin."""
        n = uuid.uuid4().hex
        say(projects={"id": n, "names": names})
        with wait:
            wait.wait_for(lambda: n in answers, 5)
            return answers.pop(n, [])
    s = Sharing(first["folder"], first["name"], lambda state: say(state=state), lambda: say(front=True), lambda text: say(notify=text),
                mode=first.get("mode"), window=first.get("window") is True, dest=first.get("dest"), multicast_port=first.get("port") or send.PORT,
                custom=first.get("custom"), pick=first.get("pick") is True,
                projects=projects if first.get("projects") is True else None)

    def do(m):
        cmd = m.get("cmd")
        try:
            if cmd in ("sendOpen", "sendItems") and m.get("name"):
                s.alias = m["name"]
                if s.node:
                    s.node.alias = s.alias
            if cmd == "sendOpen":
                s.open(True)
            elif cmd == "sendClose":
                s.open(False)
            elif cmd == "sendItems":
                s.take(m["paths"], m["wanted"], m["there"])
            elif cmd == "sendPaths":
                s.add(m["paths"])
            elif cmd == "sendClear":
                s.clear()
            elif cmd == "sendFind":
                s.find(str(m.get("address") or ""))
            elif cmd == "sendGo":
                s.go(m.get("id"))
            elif cmd == "sendStop":
                s.stop()
            elif cmd == "recvSet":
                s.set_mode(m.get("mode"))
            elif cmd == "window":
                s.window(m.get("open") is True)
            elif cmd == "recvAnswer":
                s.answer(m.get("id"), m.get("yes") is True)
            elif cmd == "recvPlace":                    # path komt van het programma, na kiezen
                s.choose(m.get("custom") is True, m.get("path"), m.get("project") is True)
            elif cmd == "projects":
                with wait:
                    answers[m["id"]] = [p for p in m["places"] if os.path.isabs(p["path"])]
                    wait.notify_all()
            elif cmd == "recvStop":
                s.stop_incoming()
        except Exception as e:                          # één opdracht die misgaat, mag de rest niet stilleggen
            print(f"Sturen: {cmd} mislukt: {type(e).__name__}: {e}")
            s.result = {"error": f"Dat lukte niet: {e}"}
            s.push()
    s.push()
    for line in sys.stdin:
        m = json.loads(line)
        # sturen, tellen en zoeken duren lang: intussen moet Stoppen blijven werken. De rest gaat op volgorde.
        if m.get("cmd") in ("sendItems", "sendPaths", "sendFind", "sendGo"):
            threading.Thread(target=do, args=(m,), daemon=True).start()
        else:
            do(m)
    s.close()
    os._exit(0)


if __name__ == "__main__":
    main()

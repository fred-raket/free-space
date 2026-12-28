# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Sturen naar en ontvangen van andere toestellen in de Windows-app, rond free_space/app/send.py.

Op het netwerk zijn we alleen zolang het venster "Stuur naar" open staat, er iets verstuurd wordt, of ontvangen aan staat
(standaard uit). Elk binnenkomend verzoek wordt gevraagd; geen antwoord is weigeren. De pagina kiest nooit een pad op de
pc: het programma opent zelf het venster om te kiezen, of zoekt iets uit de catalogus op de aangesloten schijf (disks.inside)."""
import ctypes
import http.client
import os
import shutil
import threading
import time
import uuid

import send

ANSWER = 150                    # seconden om een verzoek aan te nemen; de verzender wacht er 180
# Windows waarschuwt voor deze soorten als ze van een ander toestel komen
PROGRAMS = {"exe", "msi", "msix", "appx", "bat", "cmd", "com", "ps1", "vbs", "vbe", "js", "jse", "wsf", "hta", "scr", "cpl", "lnk", "url", "reg",
            "jar", "dll", "iso", "img", "vhd", "vhdx", "docm", "xlsm", "pptm", "application", "msc", "inf", "chm", "zip", "7z", "rar"}


def downloads():
    """De map Downloads, ook als die verplaatst is."""
    out = ctypes.c_wchar_p()
    guid = (ctypes.c_byte * 16)()
    try:
        ctypes.OleDLL("ole32").CLSIDFromString(ctypes.c_wchar_p("{374DE290-123F-4565-9164-39C4925E467B}"), guid)
        ctypes.OleDLL("shell32").SHGetKnownFolderPath(guid, 0, None, ctypes.byref(out))
        return out.value
    except OSError:
        return os.path.join(os.path.expanduser("~"), "Downloads")


def mark(paths):
    """Programma's en archieven als "van een ander toestel" aanduiden, zoals een browser doet: Windows vraagt dan eerst of je zeker bent."""
    for p in paths:
        if p.rsplit(".", 1)[-1].lower() in PROGRAMS:
            try:
                with open(send.long_path(p) + ":Zone.Identifier", "w", encoding="ascii") as f:
                    f.write("[ZoneTransfer]\nZoneId=3\n")
            except OSError:
                pass                                    # ExFAT kent dit niet


class Sharing:
    """push(stand) gaat naar de pagina, front() haalt het venster naar voren, notify(tekst) is een melding bij de klok."""
    def __init__(self, folder, alias, push, front, notify, receive=False, dest=None, multicast_port=send.PORT):
        self.folder, self.alias, self._push, self.front, self.notify = folder, alias, push, front, notify
        self.receive, self.dest, self.multicast_port = receive, dest or downloads(), multicast_port
        self.node, self.opened, self.counting = None, False, False
        self.paths, self.items = [], []                 # gekozen om te sturen
        self.job = self.incoming = self.asking = self.result = None
        self.refused = {}
        self.lock = threading.RLock()
        self.wake = threading.Event()
        threading.Thread(target=self._loop, daemon=True).start()
        if receive:
            self._need()

    # -------------------------------------------------------- op het netwerk of niet
    def _need(self):
        """Het toestel aan- of afmelden, naargelang het nodig is."""
        with self.lock:
            want = self.receive or self.opened or bool(self.job)
            if want and not self.node:
                shutil.rmtree(os.path.join(self.dest, send.TMP), ignore_errors=True)       # halve bestanden van een vorige keer (stroom weg)
                self.node = send.Node(self.folder, self.alias, ask=self._ask, port=self.multicast_port, multicast_port=self.multicast_port, on_done=self._received).start()
                print(f"Sturen: op het netwerk als {self.alias}, poort {self.node.port}")
            elif not want and self.node:
                node, self.node = self.node, None
                threading.Thread(target=self._down, args=(node,), daemon=True).start()
        self.wake.set()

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
                if not self.incoming and (n % 3 == 1 or not busy):
                    node.announce()
                self._watch(node)
                if busy:
                    self.push()
                    time.sleep(.3)
            except OSError as e:
                print("Sturen:", e)

    def _watch(self, node):
        s, i = node._session, self.incoming
        if s and i and not s.over():
            files = list(s.files.values())
            try:
                half = sum(os.path.getsize(os.path.join(s.tmp, n)) for n in os.listdir(s.tmp))     # wat nog binnenkomt
            except OSError:
                half = 0
            i.update(done=min(i["total"], sum(f["size"] for f in files if f["state"] == "klaar") + half), count=sum(f["state"] == "klaar" for f in files))

    # -------------------------------------------------------- stand voor de pagina
    def state(self):
        node, job = self.node, self.job
        return {"open": self.opened, "receive": self.receive, "name": self.alias, "dest": self.dest, "items": self.items, "counting": self.counting,
                "address": ", ".join(node.addresses()) if node and self.opened else "",
                "peers": [{k: p[k] for k in ("id", "alias", "model", "ip", "freeSpace")} for p in node.peers(20)] if node and self.opened else [],
                "job": {k: v for k, v in job.items() if k != "stop"} if job else None,
                "incoming": self.incoming, "result": self.result,
                "ask": {k: v for k, v in self.asking.items() if k not in ("event", "yes")} if self.asking else None}

    def push(self):
        self._push(self.state())

    def open(self, yes):
        self.opened = yes
        if yes:
            self.result = None
        self._need()
        self.push()

    def set_receive(self, yes):
        self.receive = yes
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
            job = self.job = {"who": peer["alias"], "done": 0, "total": 0, "name": "", "waiting": True, "stop": threading.Event()}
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
            r = node.send(peer, paths, progress, job["stop"].is_set)
            result = {"who": peer["alias"], "sent": r["sent"], "checked": r["checked"], "failed": [list(x) for x in r["failed"][:20]], "failedCount": len(r["failed"]),
                      "secs": time.time() - (t0[0] or time.time())}
        except (OSError, send.SendError, http.client.HTTPException, ValueError) as e:
            result = {"who": peer["alias"], "error": str(e) or type(e).__name__}
        if self.job is not job:                         # gestopt terwijl het andere toestel nog moest kiezen
            return
        print(f"Sturen naar {peer['alias']}: " + (result.get("error") or f"{result['sent']} aangekomen, {result['failedCount']} mislukt"))
        self.job, self.result = None, result
        if not result.get("error") and not result["failedCount"]:
            self.paths, self.items = [], []
        self._need()
        self.push()

    def stop(self):
        job = self.job
        if job:
            job["stop"].set()
            if job["waiting"]:                          # het antwoord kan minuten uitblijven, daar wacht het venster niet op
                self.job, self.result = None, {"who": job["who"], "error": "Gestopt"}
                self._need()
                self.push()

    # -------------------------------------------------------- ontvangen
    def _ask(self, r):
        """Loopt in de draad van het verzoek. Geeft de map terug, of None om te weigeren."""
        if not self.receive or time.time() - self.refused.get(r["ip"], 0) < 30:
            return None
        a = self.asking = {"id": uuid.uuid4().hex, "who": r["alias"], "model": r["model"], "ip": r["ip"], "count": len(r["files"]), "total": r["total"],
                           "names": [f["name"] for f in r["files"][:5]], "event": threading.Event(), "yes": False}
        self.result = None
        self.push()
        self.front()
        a["event"].wait(ANSWER)
        yes = a["yes"] and self.receive
        self.asking = None
        print(f"Ontvangen: {r['alias']} ({r['ip']}), {len(r['files'])} bestanden, {'aangenomen' if yes else 'geweigerd'}")
        if yes:
            os.makedirs(self.dest, exist_ok=True)
            self.incoming = {"who": r["alias"], "done": 0, "total": r["total"], "count": 0, "of": len(r["files"])}
            self.wake.set()
        else:
            self.refused[r["ip"]] = time.time()
        self.push()
        return self.dest if yes else None

    def answer(self, ask_id, yes):
        a = self.asking
        if a and a["id"] == ask_id:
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
        self.result = {"who": who, "received": len(r["placed"]), "missing": len(r["missing"]), "names": [os.path.basename(p) for p in r["placed"][:3]]}
        self.push()
        self.notify(f"{len(r['placed'])} {'bestand' if len(r['placed']) == 1 else 'bestanden'} ontvangen van {who}" + (f", {len(r['missing'])} niet aangekomen" if r["missing"] else ""))

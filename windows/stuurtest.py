# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Test voor het sturen tussen toestellen (free_space/app/send.py). Werkt op Mac en Windows.

  python windows/stuurtest.py zelftest              alles op dit toestel, zonder netwerk
  python windows/stuurtest.py ontvang               wacht op bestanden, vraagt bij elk verzoek ja of nee
  python windows/stuurtest.py ontvang --ja          idem, neemt alles aan (alleen voor de test, stopt na 30 minuten)
  python windows/stuurtest.py zoek                  welke toestellen zijn er
  python windows/stuurtest.py proef <naam of adres>        maakt testbestanden en stuurt ze
  python windows/stuurtest.py stuur <naam of adres> <bestand of map> ...

Ontvangen bestanden komen in de map FreeSpace-stuurtest in je gebruikersmap.
"""
import http.client
import json
import os
import shutil
import socket
import sys
import tempfile
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "free_space", "app"))
import send  # noqa: E402

for _s in (sys.stdout, sys.stderr):
    _s.reconfigure(encoding="utf-8", errors="replace", line_buffering=True)
HOME = os.path.join(os.path.expanduser("~"), "FreeSpace-stuurtest")
NAME = socket.gethostname().split(".")[0] + " (test)"


def mb(n):
    return f"{n / 1e6:.1f} MB"


def fill(path, size):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        while size > 0:
            f.write(os.urandom(min(size, 1 << 20)))
            size -= 1 << 20


def ontvang(minutes, yes):
    dest = os.path.join(HOME, "ontvangen")
    os.makedirs(dest, exist_ok=True)

    def ask(r):
        print(f"\n{r['alias']} ({r['model']}, {r['ip']}) wil {len(r['files'])} bestand(en) sturen, {mb(r['total'])}")
        if yes or input("Aannemen? (j/n) ").strip().lower().startswith("j"):
            print("Aangenomen, bezig...")
            return dest
        return None

    def done(r):
        print(f"Klaar: {len(r['placed'])} gecontroleerd en op hun plek" + (f", {len(r['missing'])} niet aangekomen: {r['missing'][:5]}" if r["missing"] else ""))

    n = send.Node(os.path.join(HOME, "toestel"), NAME, ask=ask, on_done=done).start()
    print(f"{NAME} wacht op bestanden. Adres: {', '.join(n.addresses())}, poort {n.port}\nMap: {dest}\nStoppen met Ctrl+C")
    end = time.time() + minutes * 60
    try:
        while time.time() < end:
            time.sleep(10)
            n.announce()
    except KeyboardInterrupt:
        pass
    n.stop()


def peers(n, seconds=5):
    for _ in range(seconds):
        n.announce()
        time.sleep(1)
    return n.peers()


def zoek():
    n = send.Node(os.path.join(HOME, "toestel"), NAME, port=0).start()
    for p in peers(n):
        print(f"{p['alias']}  {p['model']}  {p['ip']}:{p['port']}  {'Free Space' if p['freeSpace'] else 'LocalSend'}")
    if not n.peers():
        print("Niemand gevonden. Probeer het adres van het andere toestel, en kijk naar de firewall.")
    n.stop()


def stuur(who, paths):
    n = send.Node(os.path.join(HOME, "toestel"), NAME, port=0).start()
    try:
        p = next((x for x in peers(n) if who.lower() in x["alias"].lower() or x["ip"] == who), None)
        print("Vanzelf gevonden" if p else "Niet vanzelf gevonden, rechtstreeks proberen")
        if not p:
            host, _, port = who.partition(":")
            p = n.find(host, int(port or send.PORT))
        print(f"Sturen naar {p['alias']} ({p['ip']}:{p['port']}). Neem aan op het andere toestel.")
        total, t, last = sum(i[2] for i in send.collect(paths)), [None], [0]

        def progress(done, whole, name):
            t[0] = t[0] or time.time()
            if time.time() - last[0] > 2:
                last[0] = time.time()
                print(f"  {done * 100 // max(whole, 1)}%  {name}")

        r = n.send(p, paths, progress)
        sec = max(time.time() - (t[0] or time.time()), .01)
        print(f"Aangekomen: {r['sent']}, mislukt: {len(r['failed'])}, teruggelezen en gelijk: {'ja' if r['checked'] else 'nee'}, {total / 1e6 / sec:.0f} MB/s")
        for name, why in r["failed"][:20]:
            print(f"  {name}: {why}")
        return not r["failed"]
    except (OSError, send.SendError, http.client.HTTPException) as e:
        print("MISLUKT:", e or type(e).__name__)
        return False
    finally:
        n.stop()


def proef(who):
    src = os.path.join(HOME, "proef " + time.strftime("%H%M%S"))
    fill(os.path.join(src, "02_MEDIA", "A001 één.mov"), 500 << 20)
    fill(os.path.join(src, "02_MEDIA", "diep", "in", "een", "map", "b.txt"), 12)
    fill(os.path.join(src, "leeg.txt"), 0)
    for i in range(200):
        fill(os.path.join(src, "02_FOTO", f"IMG_{i:04}.CR3"), 100000)
    try:
        return stuur(who, [src])
    finally:
        shutil.rmtree(src, ignore_errors=True)          # onze eigen testbestanden


def zelftest():
    base = tempfile.mkdtemp(prefix="fs-stuurtest-")
    bad = []

    def ok(what, good):
        print("OK   " if good else "FOUT ", what)
        if not good:
            bad.append(what)

    src, dst = os.path.join(base, "bron"), os.path.join(base, "doel")
    os.makedirs(dst)
    fill(os.path.join(src, "Project", "02 MEDIA", "A001 é.mov"), 100 << 20)
    for i in range(100):
        fill(os.path.join(src, "Project", "foto", f"{i}.CR3"), 20000)
    fill(os.path.join(src, "Project", "leeg.bin"), 0)
    fill(os.path.join(send.long_path(src), "Project", *["een lange mapnaam %d" % i for i in range(15)], "diep.mov"), 3 << 20)     # meer dan 260 tekens
    los = os.path.join(src, "los.mp4")
    fill(los, 5 << 20)
    os.utime(los, (1.7e9, 1.7e9))
    accept, done = [dst], []
    a = send.Node(os.path.join(base, "na"), "A", port=0, multicast_port=53399).start()
    b = send.Node(os.path.join(base, "nb"), "B", ask=lambda r: accept[0], port=0, multicast_port=53399, on_done=done.append).start()

    def hashes(d):
        return {os.path.relpath(os.path.join(p, f), d): send.disk_hash(os.path.join(p, f)) for p, _, fs in os.walk(d) for f in fs} if d == send.long_path(d) else hashes(send.long_path(d))

    def req(path, body, raw=False):
        c = a._connect(p, 20)
        try:
            c.request("POST", send.API + path, body if raw else json.dumps(body))
            r = c.getresponse()
            x = r.read()
            return r.status, (json.loads(x) if x[:1] == b"{" else x)
        except OSError:
            return 0, None                              # verbinding dichtgegooid
        finally:
            c.close()

    def offer(files):
        s = req("prepare-upload", {"info": {"alias": "x"}, "files": {str(i): f for i, f in enumerate(files)}})
        return s[0], s[1] and [f"upload?sessionId={s[1]['sessionId']}&fileId={i}&token={s[1]['files'][str(i)]}" for i in range(len(files))] if s[0] == 200 else None

    def fails(what, *args, **kw):
        try:
            a.send(*args, **kw)
            ok(what, False)
        except send.SendError as e:
            ok(f"{what}: {e}", True)

    try:
        ok("vinden via het netwerk (mag door de firewall mislukken)", any(x["alias"] == "B" for x in peers(a, 3)))
        p = a.find("127.0.0.1", b.port)
        r = a.send(p, [os.path.join(src, "Project"), los])
        ok("map en bestand gelijk", r["checked"] and hashes(src) == hashes(dst))
        ok("datum behouden", abs(os.stat(os.path.join(dst, "los.mp4")).st_mtime - 1.7e9) < 3)
        time.sleep(.3)
        ok("niets achtergebleven", send.TMP not in os.listdir(dst) and done and not done[0]["missing"])
        before = hashes(dst)
        fill(los, 1000)
        a.send(p, [os.path.join(src, "Project"), los])
        after = hashes(dst)
        ok("nooit overschreven", all(after.get(k) == v for k, v in before.items()) and {"los 2.mp4", "Project 2"} <= set(os.listdir(dst)))
        accept[0] = None
        fails("weigeren", p, [los])
        accept[0] = dst
        now, c = sorted(os.listdir(dst)), [0]
        fails("stoppen", p, [os.path.join(src, "Project", "02 MEDIA")], progress=lambda x, y, z: c.__setitem__(0, x), cancelled=lambda: c[0] > 20 << 20)
        time.sleep(1)
        ok("opgeruimd na stoppen", sorted(os.listdir(dst)) == now)
        fails("ander toestel op dat adres", dict(p, fingerprint="0" * 64), [los])
        names = ["../../weg.txt", "/etc/weg.txt", "C:\\Windows\\weg.txt", "..\\..\\x.txt", "con.txt", "a:b.txt", "", "x" * 400 + ".mov",
                 "map/../../../y.txt", "nul\0.txt", ".. /z.txt", "eind. ", "LPT1", "clip?.mov", "con .txt", "half\ud800.txt", "bezet.mov"]
        os.mkdir(os.path.join(dst, "bezet.mov"))         # een map met de naam van een bestand
        outside = set(os.listdir(base))
        code, urls = offer([{"fileName": n, "size": 5} for n in names])
        codes = [req(u, b"hallo", True)[0] for u in urls]
        root = os.path.realpath(dst) + os.sep
        ok("rare namen blijven in de map " + str(set(codes)), set(codes) == {200} and all(os.path.realpath(x).startswith(root) for x in done[-1]["placed"])
           and set(os.listdir(base)) == outside)
        code, urls = offer([{"fileName": "q.bin", "size": 5, "sha256": "0" * 64}])
        ok("fout controlegetal", req(urls[0], b"hallo", True)[0] == 422)
        ok("tweede verzender moet wachten", offer([{"fileName": "r", "size": 1}])[0] == 409)
        ok("fout token", req(urls[0][:-3] + "abc", b"hallo", True)[0] == 403)
        ok("te lang bestand", req(urls[0], b"x" * 50, True)[0] in (0, 400))
        req("cancel?sessionId=" + urls[0].split("=")[1].split("&")[0], {})
        ok("opgeruimd na annuleren", send.TMP not in os.listdir(dst) and not os.path.exists(os.path.join(dst, "q.bin")))
        ok("te weinig plaats", offer([{"fileName": "r", "size": 10 ** 16}])[0] == 507)
        ok("onzin geweigerd", req("prepare-upload", b"{", True)[0] == 400)
        ok("zoals naar LocalSend", a.send(dict(p, freeSpace=False), [los])["sent"] == 1)
    finally:
        a.stop()
        b.stop()
        shutil.rmtree(send.long_path(base), ignore_errors=True)
    print("ALLES OK" if not bad else f"{len(bad)} FOUT: {bad}")
    return not bad


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["zelftest"]:
        sys.exit(not zelftest())
    elif a[:1] == ["ontvang"]:
        ontvang(30, "--ja" in a)
    elif a[:1] == ["zoek"]:
        zoek()
    elif a[:1] == ["proef"] and len(a) == 2:
        sys.exit(not proef(a[1]))
    elif a[:1] == ["stuur"] and len(a) > 2:
        sys.exit(not stuur(a[1], a[2:]))
    else:
        print(__doc__)

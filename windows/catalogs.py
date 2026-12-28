# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Catalogi in de Windows-app: de lijst, een Free Space op het netwerk zoeken, en mappen uit een project lezen.
Zelfde regels als Catalogs.swift, NetFinder.swift en Welcome.swift in de Mac-app. Alleen de standaardbibliotheek."""
import ipaddress
import json
import os
import re
import socket
import sqlite3
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from urllib.parse import parse_qs, urlsplit

_open = urllib.request.build_opener(urllib.request.ProxyHandler({})).open       # rechtstreeks, geen proxy van Windows


def api_open(url, timeout):
    return _open(url, timeout=timeout)


def api(base, path, timeout=5):
    with api_open(base.rstrip("/") + "/" + path, timeout) as r:
        return json.loads(r.read(32 << 20))


# ---------------------------------------------------------------- de lijst
def first_list():
    return [{"id": "eigen", "name": "Mijn schijven", "url": "", "port": 8099}]


def valid(c):
    return isinstance(c, dict) and all(isinstance(c.get(k), str) for k in ("id", "name", "url")) and re.fullmatch(r"\w[\w-]*", c["id"]) \
        and type(c.get("port")) is int


def make(cats, name, url=""):
    return {"id": uuid.uuid4().hex, "name": name.strip()[:60] or "Catalogus", "url": url, "port": max([18100] + [c["port"] for c in cats]) + 10}


def disk_count(db):
    """Aantal schijven in een catalogus op deze pc. 0 als ze nog niet bestaat, None als ze niet te lezen is."""
    if not os.path.exists(db):
        return 0
    try:
        con = sqlite3.connect(db, timeout=5)
        try:
            return con.execute("SELECT COUNT(*) FROM disks").fetchone()[0]
        finally:
            con.close()
    except sqlite3.Error:
        return None


# ---------------------------------------------------------------- een Free Space zoeken
def candidates(text):
    """Adressen om te proberen voor wat iemand intypte: "homeassistant.local" wordt http://homeassistant.local:8099."""
    s = str(text).strip()
    try:
        if s.lower().startswith("freespace:"):          # een geplakte uitnodigingslink
            s = parse_qs(urlsplit(s).query).get("url", [""])[0]
        if not s.lower().startswith(("http://", "https://")):
            s = "http://" + s
        u = urlsplit(s)
        host, port = u.hostname, u.port
    except ValueError:
        return []
    if not host or re.search(r"[\s/\\@]", host):
        return []
    path, h = u.path.rstrip("/"), f"[{host}]" if ":" in host else host
    if port is None:
        return [f"{u.scheme}://{h}:8099{path}", f"{u.scheme}://{h}{path}"]
    return [f"{u.scheme}://{h}:{8099 if port == 8123 else port}{path}"]         # 8123 is Home Assistant zelf


def check(base, timeout=4):
    """Staat er Free Space op dit adres? Dan: naam, schijven en vaste naam van de catalogus."""
    try:
        st = api(base, "api/status", timeout)
        if not isinstance(st, dict) or "version" not in st or "users" not in st:
            return None
    except (OSError, ValueError):
        return None
    r = {"ok": True, "url": base, "catalog_id": st.get("catalog_id") or "", "version": st["version"], "team": {"configured": False}}
    try:
        disks = api(base, "api/disks", 8)
        r.update(disks=len(disks), disk_names=[d.get("name") for d in disks])
    except (OSError, ValueError, AttributeError, TypeError):
        pass
    try:
        t = api(base, "api/team", 4)
        if isinstance(t, dict):
            r["team"] = t
    except (OSError, ValueError):
        pass
    return r


def shown_name(r, cats):
    """De naam van het team, anders de naam die deze pc eraan gaf, anders waar het draait."""
    if r["team"].get("team_name"):
        return r["team"]["team_name"]
    known = next((c["name"] for c in cats if c["url"] == r["url"]), None)
    host = urlsplit(r["url"]).hostname or r["url"]
    return known or (f"Home Assistant ({host})" if "homeassistant" in host.lower() else f"Free Space op {host}")


def probe(text, cats):
    urls = candidates(text)
    if not urls:
        return {"ok": False, "error": "Dat is geen geldig adres."}
    for u in urls:
        r = check(u)
        if r:
            return dict(r, name=shown_name(r, cats))
    return {"ok": False, "error": f"Geen Free Space gevonden op {text}. Kijk het adres na, en of Home Assistant of de server aan staat."}


def own_addresses():
    found = set()
    try:
        found.update(socket.gethostbyname_ex(socket.gethostname())[2])
    except OSError:
        pass
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))                 # verstuurt niets, toont alleen langs welk adres we buitengaan
            found.add(s.getsockname()[0])
        except OSError:
            pass
    return found


def hosts_to_scan(mine):
    """De 254 adressen rond elk eigen adres, alleen in een privénetwerk."""
    out = []
    for a in sorted(mine):
        ip = ipaddress.ip_address(a)
        if ip.is_private and not ip.is_loopback and not ip.is_link_local:
            out += [str(h) for h in ipaddress.ip_network(a + "/24", strict=False).hosts() if str(h) not in mine]
    return out[:254 * 4]


def search(cats):
    """Het eigen netwerk afzoeken. Dezelfde catalogus via naam en via IP: de naam blijft, die werkt nog als het IP verandert."""
    urls = [u for s in [c["url"] for c in cats if c["url"]] + ["homeassistant.local", "homeassistant"] for u in candidates(s)]
    urls = list(dict.fromkeys(urls + [f"http://{h}:8099" for h in hosts_to_scan(own_addresses())]))
    named = {u: bool(re.search("[a-z]", urlsplit(u).hostname or "")) for u in urls}
    with ThreadPoolExecutor(64) as pool:
        found = [r for r in pool.map(lambda u: check(u, 4 if named[u] else 1.5), urls) if r]
    out = {}
    for r in sorted(found, key=lambda r: not named[r["url"]]):
        out.setdefault(r["catalog_id"] or "|".join(sorted(map(str, r.get("disk_names") or [r["url"]]))), dict(r, name=shown_name(r, cats)))
    return list(out.values())


# ---------------------------------------------------------------- mappen overnemen uit een bestaand project
_SPECIFIC = re.compile(r"^[0-9]{6}|^(DCIM|PRIVATE|CLIP|M4ROOT|XDROOT)$")       # horen bij dat ene project


def project_folders(root):
    def subs(d):
        try:
            with os.scandir(d) as it:
                n = [e.name for e in it if e.is_dir(follow_symlinks=False) and not e.name.startswith((".", "$")) and not _SPECIFIC.search(e.name)]
        except OSError:
            return []
        return sorted(n, key=lambda s: [int(x) if x.isdigit() else x.lower() for x in re.split(r"(\d+)", s)])
    out = []
    for a in subs(root):
        kids = subs(os.path.join(root, a))
        out += [a] + ([a + "/" + k for k in kids] if len(kids) <= 8 else [])
    return out

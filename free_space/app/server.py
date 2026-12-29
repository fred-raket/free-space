# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Schijfcatalogus - webserver.

Start:   python3 server.py
Open:    http://localhost:8000
"""
import gzip
import base64
import hashlib
import datetime
import functools
import json
import uuid
import os
import re
import sys
import tempfile
import threading
import time
import unicodedata
import webbrowser
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler
import urllib.parse
import urllib.request
import urllib.error
from urllib.parse import urlparse, parse_qs

import catalog

VERSION = "1.4.1"
PORT = int(os.environ.get("PORT", "8099"))
# Kopie op een Mac (Mac-app): alleen lezen, alleen bereikbaar op die Mac zelf.
READONLY = os.environ.get("CATALOG_READONLY") == "1"
# Werkkopie op een Mac (Mac-app): je mag er wel in werken. Elke wijziging wordt ook in een wachtrij gezet,
# en de app geeft die door aan Home Assistant zodra die bereikbaar is.
LOCAL = os.environ.get("CATALOG_LOCAL") == "1"
# Mac-app met een catalogus die alleen live werkt: de pagina komt uit de app, /api gaat door naar Home Assistant.
PROXY = (os.environ.get("CATALOG_PROXY") or "").rstrip("/")
# Welke schijf hangt nu aan welke Mac (gemeld door de Mac-app). naam_lc -> (mac, tijd)
PRESENCE = {}
# Volgnummer: verhoogt na elke wijziging, zodat de Mac-app weet of er iets nieuws te halen is.
GEN = {"start": int(time.time()), "n": 0}
EXPORT = {"gen": None, "lock": threading.Lock()}
EXPORT_PATH = os.path.join(tempfile.gettempdir(), "schijfcatalogus-export.db")
STATIC = os.path.join(catalog.HERE, "static")
LOCAL_INDEX = "--no-local-index" not in sys.argv

# In Home Assistant komen de instellingen uit /data/options.json
OPTIONS = {}
try:
    with open("/data/options.json", encoding="utf-8") as _f:
        OPTIONS = json.load(_f)
except (OSError, ValueError):
    pass


SHARE_DIR = os.environ.get("CATALOG_SHARE", "/share")
BACKUP_DIR = os.path.join(SHARE_DIR, "schijfcatalogus")
BACKUP_DB = os.path.join(BACKUP_DIR, "catalog-backup.db")


def log(msg):
    print(msg, flush=True)


def share_mounted():
    return os.path.ismount(SHARE_DIR) or os.environ.get("CATALOG_SHARE_FORCE") == "1"


def sqlite_copy(src_path, dst_path):
    """Veilige kopie van een SQLite-database (ook met nog niet weggeschreven wijzigingen)."""
    import sqlite3
    os.makedirs(os.path.dirname(dst_path), exist_ok=True)
    tmp = dst_path + ".tmp"
    src = sqlite3.connect(src_path)
    dst = sqlite3.connect(tmp)
    src.backup(dst)
    dst.close()
    src.close()
    os.replace(tmp, dst_path)


def restore_if_missing():
    """Is er nog geen index in /data, zet dan een eerder bewaarde kopie terug."""
    if os.path.exists(catalog.DB_PATH):
        return
    candidates = [BACKUP_DB, os.path.join(BACKUP_DIR, "catalog.db")]   # reservekopie, of index van versie 0.8.1-0.10
    for c in candidates:
        if os.path.exists(c) and os.path.getsize(c) > 0:
            sqlite_copy(c, catalog.DB_PATH)
            log(f"Index teruggezet vanuit {c}")
            return


def backup_to_share():
    """Reservekopie van de index in de gedeelde map share (alleen als die echt gekoppeld is)."""
    if not share_mounted() and os.environ.get("CATALOG_BACKUP") != "1":      # CATALOG_BACKUP: gewone map (Windows)
        return False
    try:
        sqlite_copy(catalog.DB_PATH, BACKUP_DB)
        return True
    except Exception as ex:
        log(f"Reservekopie mislukt: {ex}")
        return False


log("Schijfcatalogus start...")
os.makedirs(os.path.dirname(os.path.abspath(catalog.DB_PATH)), exist_ok=True)
try:
    restore_if_missing()
except Exception as ex:
    log(f"Terugzetten van reservekopie mislukt: {ex}")
_main = catalog.connect()
catalog.fts_rebuild_if_needed(_main, log=log)
NEED_FULL_REFRESH = catalog.upgrade(_main)
_n = _main.execute("SELECT COUNT(*) FROM disks").fetchone()[0]
_main.close()
log(f"Index: {catalog.DB_PATH} ({_n} schijven)")
if os.environ.get("CATALOG_BACKUP") != "1":
    log(f"Map share gekoppeld: {'ja' if share_mounted() else 'nee (geen reservekopie mogelijk)'}")


# Elke thread (elk verzoek, de achtergrondtaak) krijgt een eigen databaseverbinding.
_tls = threading.local()


def _thread_con():
    c = getattr(_tls, "con", None)
    if c is None:
        c = catalog.open_db()
        _tls.con = c
    return c


class _ConProxy:
    def __getattr__(self, name):
        return getattr(_thread_con(), name)


con = _ConProxy()


# ---------------------------------------------------------------- achtergrondtaken
import queue
BG_QUEUE = queue.Queue()
BG = {"running": False, "label": ""}


def bg_worker():
    while True:
        job = BG_QUEUE.get()
        kind, arg = job
        try:
            BG.update(running=True, label={"after": "Bezig met bijwerken (back-up, projecten, Dubbel)…",
                                           "full": "Bezig met alles opnieuw te berekenen…",
                                           "backup": "Reservekopie maken…"}.get(kind, "Bezig…"))
            c = _thread_con()
            if kind == "after":
                catalog.background_after(c, arg, log=log)
            elif kind == "full":
                log("Alles opnieuw berekenen (eenmalig na een update of typewijziging)...")
                catalog.full_refresh(c)
                catalog.mark_upgraded(c)
                log("Klaar met herberekenen.")
            if kind in ("after", "full", "backup") and BG_QUEUE.empty():
                if backup_to_share():
                    log(f"Reservekopie: {BACKUP_DB}")
        except Exception as ex:
            import traceback
            log("Fout in achtergrondtaak: " + "".join(traceback.format_exception(ex)))
        finally:
            if kind in ("after", "full"):
                GEN["n"] += 1
            BG.update(running=not BG_QUEUE.empty(), label="" if BG_QUEUE.empty() else BG["label"])
            BG_QUEUE.task_done()


threading.Thread(target=bg_worker, daemon=True).start()
if NEED_FULL_REFRESH:
    BG_QUEUE.put(("full", None))
elif not READONLY:
    BG_QUEUE.put(("backup", None))


def outbox_dir():
    d = os.path.join(SHARE_DIR, "wachtrij")
    os.makedirs(d, exist_ok=True)
    return d


def outbox_op(path, body, disk_id=None):
    """Een kleine wijziging (schijfinstelling, schijf of project verwijderen) onthouden om later door te geven."""
    rec = {"op": path, "body": body, "time": time.time()}
    if disk_id is not None:
        r = con.execute("SELECT uuid, name FROM disks WHERE id=?", (int(disk_id),)).fetchone()
        if not r:
            return
        rec["disk"] = {"uuid": r[0], "name": r[1]}
    fn = os.path.join(outbox_dir(), "op-%d.json" % time.time_ns())
    with open(fn + ".tmp", "w", encoding="utf-8") as f:
        json.dump(rec, f)
    os.replace(fn + ".tmp", fn)


def outbox_upload(token, meta):
    """Een indexering die in de pagina op de Mac gebeurde: de rijen bewaren in hetzelfde formaat als de app."""
    info = meta.get("info") or {}
    d = os.path.join(outbox_dir(), "pagina-%d" % time.time_ns())
    os.makedirs(d, exist_ok=True)
    cols = "tmp, parent, name, rel, is_dir, size, mtime, ext, children, duration, width, height, codec, fps"
    part, rows = 0, []
    def flush():
        nonlocal part, rows
        with open(os.path.join(d, "deel-%04d.json" % part), "w", encoding="utf-8") as f:
            json.dump(rows, f)
        part += 1
        rows = []
    for r in con.execute(f"SELECT {cols} FROM stage WHERE token=? ORDER BY tmp", (token,)):
        rows.append(list(r))
        if len(rows) >= 20000:
            flush()
    if rows or part == 0:
        flush()
    with open(os.path.join(d, "meta.json"), "w", encoding="utf-8") as f:
        json.dump({"info": info, "user": meta.get("user") or "?", "decision": meta.get("decision") or "new",
                   "label": info.get("name") or "?", "parts": part, "time": time.time()}, f)


def gen_tag():
    return f'"{GEN["start"]}-{GEN["n"]}"'


def make_export():
    """Een samenhangende kopie van de catalogus maken (voor de Mac-app). Zuinig: pagina per pagina."""
    import sqlite3
    tmp = EXPORT_PATH + ".tmp"
    try:
        os.remove(tmp)
    except OSError:
        pass
    src = catalog.open_db()
    dst = sqlite3.connect(tmp)
    try:
        # rustig aan: in kleine stukjes met korte pauzes, zodat de Pi blijft antwoorden
        src.backup(dst, pages=500, progress=lambda status, remaining, total: time.sleep(0.02))
        dst.execute("DELETE FROM stage")
        dst.execute("DELETE FROM stage_meta")
        dst.commit()
    finally:
        dst.close()
        src.close()
    os.replace(tmp, EXPORT_PATH)

JOB = {"running": False}
JOB_LOCK = threading.Lock()

ENTRY_COLS = ("id,disk_id,parent_id,name,path,is_dir,size,mtime,ext,child_count,duration,width,height,codec,fps,"
              "desc_files,backed_files,backed_size,elsewhere_files,elsewhere_size")


def entry_dict(r):
    d = dict(r)
    d["kind"] = catalog.kind_of(d.get("ext") or "", d.get("is_dir"))
    return d


def disks():
    rows = con.execute("SELECT d.*, e.desc_files AS root_files, e.backed_files AS root_backed_files, "
                       "e.backed_size AS root_backed_size, e.elsewhere_files AS root_elsewhere_files, "
                       "e.elsewhere_size AS root_elsewhere_size FROM disks d LEFT JOIN entries e ON e.id=d.root_id "
                       "ORDER BY CASE d.kind WHEN 'kaart' THEN -1 WHEN 'ssd' THEN 0 WHEN 'hdd' THEN 1 WHEN 'intern' THEN 3 ELSE 2 END, d.name COLLATE NOCASE").fetchall()
    out = []
    for r in rows:
        d = dict(r)
        mp = d.get("mount_path")
        d["online"] = bool(LOCAL_INDEX and mp and os.path.isdir(mp))
        pr = PRESENCE.get((d["name"] or "").lower())
        if pr and time.time() - pr[1] < 180:
            d["online_mac"] = pr[0]
        out.append(d)
    return out


def list_dir(parent_id):
    rows = con.execute(f"SELECT {ENTRY_COLS} FROM entries WHERE parent_id=? "
                       "ORDER BY is_dir DESC, name COLLATE NOCASE LIMIT 5000", (parent_id,)).fetchall()
    out = [entry_dict(r) for r in rows]
    # sterren en beveiliging uit de camera (per bestand: naam + grootte, dus ook bij kopieën)
    rt = {(r["name_lc"], r["size"]): (r["rating"], r["locked"]) for r in con.execute(
        "SELECT r.name_lc, r.size, r.rating, r.locked FROM ratings r JOIN entries e ON e.name_lc=r.name_lc AND e.size=r.size "
        "WHERE e.parent_id=? AND e.is_dir=0", (parent_id,))}
    if rt:
        for e in out:
            v = rt.get(((e.get("name") or "").lower(), e.get("size")))
            if v:
                e["rating"], e["locked"] = v[0] or 0, bool(v[1])
    return out


def ancestors(entry_id):
    chain = []
    cur = entry_id
    while cur is not None:
        r = con.execute(f"SELECT {ENTRY_COLS} FROM entries WHERE id=?", (cur,)).fetchone()
        if not r:
            break
        chain.append(entry_dict(r))
        cur = r["parent_id"]
    return list(reversed(chain))


def file_detail(entry_id):
    r = con.execute(f"SELECT {ENTRY_COLS} FROM entries WHERE id=?", (entry_id,)).fetchone()
    if not r:
        return None
    d = entry_dict(r)
    disk = con.execute("SELECT id,name FROM disks WHERE id=?", (r["disk_id"],)).fetchone()
    d["disk_name"] = disk["name"] if disk else "?"
    d["also_on"] = []
    if not r["is_dir"]:
        rows = con.execute(
            "SELECT e.id, e.path, d.name AS disk_name, d.id AS disk_id FROM entries e JOIN disks d ON d.id=e.disk_id "
            "WHERE e.name_lc=? AND e.size=? AND e.disk_id!=? LIMIT 20",
            (r["name"].lower(), r["size"], r["disk_id"])).fetchall()
        d["also_on"] = [dict(x) for x in rows]
        g = con.execute("SELECT p.name, p.muni, c.raw FROM file_gps g LEFT JOIN places p ON p.id=g.place "
                        "LEFT JOIN cams c ON c.id=g.cam WHERE g.name_lc=? AND g.size=?", (r["name"].lower(), r["size"])).fetchone()
        if g and g["name"]:
            d["place"] = place_title(g)
        if g and g["raw"]:
            d["cam"] = cam_info(g["raw"])[0]
    return d


def search(q, kind, disk_id, limit=300, t0=None, t1=None):
    terms = [t for t in q.lower().split() if t]
    where, args = [], []
    long_terms = [t for t in terms if len(t) >= 3] if catalog.HAS_FTS else []
    if long_terms:
        # snelle zoekindex (trigram): elk woord moet ergens in de naam voorkomen
        # max. 5000 kandidaten uit de zoekindex: genoeg voor de lijst, en zuinig met geheugen
        where.append("e.id IN (SELECT rowid FROM entries_fts WHERE entries_fts MATCH ? LIMIT 5000)")
        args.append(" AND ".join('"' + t.replace('"', '""') + '"' for t in long_terms))
    for t in terms:
        if t not in long_terms:
            where.append("e.name_lc LIKE ?")
            args.append(f"%{t}%")
    exts = {"video": catalog.VIDEO_EXT, "audio": catalog.AUDIO_EXT, "image": catalog.IMAGE_EXT,
            "project": catalog.PROJECT_EXT}.get(kind)
    if kind == "folder":
        where.append("e.is_dir=1")
    elif exts:
        where.append(f"e.ext IN ({','.join('?' * len(exts))})")
        args += sorted(exts)
    if disk_id:
        where.append("e.disk_id=?")
        args.append(int(disk_id))
    if t0 is not None:
        where.append("e.mtime>=? AND e.mtime<?")
        args += [t0, t1]
    where.append("e.parent_id IS NOT NULL")
    sql = (f"SELECT e.id,e.disk_id,e.parent_id,e.name,e.path,e.is_dir,e.size,e.mtime,e.ext,e.child_count,"
           f"e.duration,e.width,e.height,e.codec,e.fps, d.name AS disk_name "
           f"FROM entries e JOIN disks d ON d.id=e.disk_id WHERE {' AND '.join(where)} "
           f"ORDER BY e.is_dir DESC, e.name COLLATE NOCASE LIMIT ?")
    rows = con.execute(sql, args + [limit]).fetchall()
    total = con.execute(f"SELECT COUNT(*) FROM (SELECT 1 FROM entries e WHERE {' AND '.join(where)} LIMIT 2001)",
                        args).fetchone()[0]
    return {"results": [entry_dict(r) for r in rows], "total": min(total, 2000), "more": total > 2000}


def _like(t):
    return "%" + t.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"


def search_dated(q, kind, disk_id, t0, t1, rest, limit=300):
    """Zoeken op een periode [t0, t1). De pagina leest de datum uit wat je typt ("vestrock augustus") en stuurt
    de periode apart; rest = de andere woorden, die mogen overal in het pad staan (dus ook in de naam van het project).
    Eerst de projecten uit die periode, dan wat op naam overeenkomt, dan de bestanden, nieuwste eerst."""
    cols = ("e.id,e.disk_id,e.parent_id,e.name,e.path,e.is_dir,e.size,e.mtime,e.ext,e.child_count,"
            "e.duration,e.width,e.height,e.codec,e.fps, d.name AS disk_name ")
    terms = [t for t in rest.lower().split() if t]
    exts = {"video": catalog.VIDEO_EXT, "audio": catalog.AUDIO_EXT, "image": catalog.IMAGE_EXT,
            "project": catalog.PROJECT_EXT}.get(kind)
    more, margs = "", []
    for t in terms:
        more += " AND e.path LIKE ? ESCAPE '\\'"
        margs.append(_like(t))
    if disk_id:
        more += " AND e.disk_id=?"
        margs.append(int(disk_id))
    out, seen, total = [], set(), 0

    def add(rows, n):
        for r in rows:
            if n > 0 and r["id"] not in seen:
                seen.add(r["id"])
                out.append(entry_dict(r))
                n -= 1

    if not exts:
        d0 = datetime.date.fromtimestamp(t0 + 43200).isoformat()        # midden op de dag: klopt ook als de server
        d1 = datetime.date.fromtimestamp(t1 - 43200).isoformat()        # in een andere tijdzone staat
        rows = con.execute(f"SELECT {cols} FROM projects p JOIN entries e ON e.disk_id=p.disk_id AND e.path=p.path "
                           "JOIN disks d ON d.id=e.disk_id WHERE p.present=1 AND e.is_dir=1 AND p.pdate BETWEEN ? AND ?"
                           f"{more} ORDER BY p.pdate DESC, e.name COLLATE NOCASE LIMIT 2001", [d0, d1] + margs).fetchall()
        total += len(rows)
        add(rows, 100)
    names = search(q, kind, disk_id, 100)
    total += names["total"]
    for e in names["results"]:
        if e["id"] in seen:
            total -= 1
        else:
            seen.add(e["id"])
            out.append(e)
    if kind != "folder":
        w = "e.is_dir=0 AND e.mtime>=? AND e.mtime<?" + more
        a = [t0, t1] + margs
        if exts:
            w += f" AND e.ext IN ({','.join('?' * len(exts))})"
            a += sorted(exts)
        rows = con.execute(f"SELECT {cols} FROM entries e JOIN disks d ON d.id=e.disk_id WHERE {w} "
                           "ORDER BY e.mtime DESC LIMIT ?", a + [limit]).fetchall()
        total += con.execute(f"SELECT COUNT(*) FROM (SELECT 1 FROM entries e WHERE {w} LIMIT 2001)", a).fetchone()[0]
        total -= sum(1 for r in rows if r["id"] in seen)
        add(rows, limit - len(out))
    return {"results": out, "total": min(total, 2000), "more": total > 2000, "dated": True}


def place_norm(s):
    """Plaatsnaam zoals we ze vergelijken: kleine letters, zonder accenten, leestekens worden een spatie."""
    s = "".join(c for c in unicodedata.normalize("NFKD", str(s).lower()) if not unicodedata.combining(c))
    return " ".join(re.findall(r"[^\W_]+", s))


def save_gps(items, places, cams):
    """[[naam, grootte, breedte, lengte, nummer in places, nummer in cams], ...].
    Elke plaats en elk toestel staat één keer in de catalogus."""
    with catalog._db_lock:
        ids = []
        for p in places:
            k = f"{p['cc']}|{p['name']}|{float(p['lat']):.3f}|{float(p['lon']):.3f}"
            names = "|" + "|".join(dict.fromkeys(n for n in map(place_norm, p["names"]) if n)) + "|"
            con.execute("INSERT INTO places(k,name,muni,cc,lat,lon,names) VALUES (?,?,?,?,?,?,?) "
                        "ON CONFLICT(k) DO UPDATE SET muni=excluded.muni, names=excluded.names",
                        (k, p["name"], p.get("muni") or "", p["cc"], p["lat"], p["lon"], names))
            ids.append(con.execute("SELECT id FROM places WHERE k=?", (k,)).fetchone()[0])
        cid = []
        for c in cams:
            con.execute("INSERT OR IGNORE INTO cams(raw) VALUES (?)", (str(c)[:80],))
            cid.append(con.execute("SELECT id FROM cams WHERE raw=?", (str(c)[:80],)).fetchone()[0])
        con.executemany("INSERT OR REPLACE INTO file_gps(name_lc,size,lat,lon,place,cam,v) VALUES (?,?,?,?,?,?,2)",
                        [(str(n).lower(), int(sz), a, o, None if p is None else ids[p], None if c is None else cid[c])
                         for n, sz, a, o, p, c in items])
        con.commit()


def place_title(r):
    return r["name"] if not r["muni"] or r["muni"] == r["name"] else f"{r['name']} ({r['muni']})"


# Codes van DJI-camera's die hun naam niet zelf in het bestand schrijven
DJI_CODES = {"FC220": "Mavic Pro", "FC7203": "Mavic Mini", "FC3170": "Mavic Air 2", "FC3411": "Air 2S", "FC3582": "Mini 3 Pro",
             "FC8482": "Mini 4 Pro", "FC8282": "Air 3", "FC8284": "Air 3", "FC8383": "O3", "FC8885": "O4 Pro", "FC4382": "Mavic 3 Pro",
             "FC4370": "Mavic 3 Pro", "L2D-20C": "Mavic 3", "AC004": "Osmo Action 5 Pro", "OQ001": "Osmo 360", "O4P": "O4 Pro"}


@functools.lru_cache(maxsize=2000)
def cam_info(raw):
    """Wat de camera schrijft ("DJI Mavic3Pro") > (naam, soort, alle woorden waarop je kan zoeken)."""
    name = raw.strip()
    up = name.upper()
    code = next((v for k, v in DJI_CODES.items() if re.search(r"(^|[^A-Z0-9])" + k + r"($|[^A-Z0-9])", up)), None)
    dji = up.startswith(("DJI", "OSMO")) or code is not None
    if dji:
        m = code or re.sub(r"^DJI\s*", "", name)
        m = re.sub(r"(?<=[a-z])(?=[A-Z0-9])|(?<=\d)(?=[A-Z][a-z])", " ", m).strip()      # Mavic3Pro > Mavic 3 Pro
        name = "DJI " + m
    low = name.lower()
    kind = "camera"
    if dji:
        kind = "actie" if re.search(r"osmo|action|pocket", low) else \
            "drone" if re.search(r"mavic|mini|air|avata|neo|flip|spark|phantom|inspire|fpv|\bo[34]\b|\bfc\d", low) else "camera"
    elif "gopro" in low or "insta360" in low:
        kind = "actie"
    elif re.search(r"iphone|ipad|pixel|galaxy|sm-", low):
        kind = "gsm"
    w = place_norm(name).split()
    names = set()
    for a in range(len(w)):
        for b in range(a + 1, len(w) + 1):
            t = w[a:b]
            if len(" ".join(t)) > 1 and re.search(r"[a-z]", " ".join(t)) and t not in (["pro"], ["eos"]):
                names |= {" ".join(t), "".join(t)}
    if kind == "drone":
        names |= {"drone", "drones"}
        o = re.search(r"\bo([34])\b", low)
        if o:
            names |= {f"dji 0{o[1]}", f"o{o[1]} air unit"}
        if o or re.search(r"avata|neo|fpv", low):
            names.add("fpv")
    if kind == "gsm":
        names |= {"gsm", "telefoon"}
    return name, kind, frozenset(names)


def find_phrase(words, rows, least):
    """Zoekt de langste naam die in de getypte woorden staat. rows = [(id, namen)]. Geeft (woorden, ids)."""
    best, ids = [], []
    for i, names in rows:
        hit = []
        for n in names:
            w = n.split()
            if len(n) >= least and (len(w), len(n)) > (len(hit), len(" ".join(hit))) and \
                    any(words[k:k + len(w)] == w for k in range(len(words) - len(w) + 1)):
                hit = w
        if hit and (len(hit), len(" ".join(hit))) > (len(best), len(" ".join(best))):
            best, ids = hit, [i]
        elif hit and hit == best:
            ids.append(i)
    return best, ids


def _without(words, part):
    i = next(i for i in range(len(words)) if words[i:i + len(part)] == part)
    return words[:i] + words[i + len(part):]


def place_key(r):
    return f"{r['muni'] or r['name']}|{r['cc']}"


def search_media(q, t0=None, t1=None, cam="", place="", kind="", disk_id=None, limit=300):
    """Zoeken op plaats en toestel ("hulst drone", "mavic 3", "dji o4").
    Zonder filter: de mappen met die beelden, voor onder de gewone resultaten; wat je al op naam vindt laten we weg.
    Met een filter (cam of place): de bestanden zelf. Een woord telt ook als het in het pad staat."""
    camrows = [(r["id"],) + cam_info(r["raw"]) for r in con.execute("SELECT id,raw FROM cams")]
    placerows = con.execute("SELECT id,name,muni,cc,names FROM places").fetchall()
    words = place_norm(q).split()
    cw, cids = find_phrase(words, [(c[0], c[3]) for c in camrows], 2)
    rest = _without(words, cw) if cw else words
    pw, pids = find_phrase(rest, [(r["id"], r["names"].strip("|").split("|")) for r in placerows], 3)
    rest = _without(rest, pw) if pw else rest
    files = bool(cam or place)
    none = {"place": None, "cam": None, "total": 0, "folders": [], "results": []}
    if not (files or cw or pw):
        return none
    where, args = "e.is_dir=0", []

    def only(col, ids):
        nonlocal where
        where += f" AND g.{col} IN ({','.join('?' * len(ids))})"
        args.extend(ids)

    if cam:
        only("cam", [c[0] for c in camrows if cam in (c[1], "soort:" + c[2])])
    if place:
        only("place", [r["id"] for r in placerows if place_key(r) == place])
    for col, part, ids in (("cam", cw, cids), ("place", pw, pids)):
        if part and not files and not (cw and pw):
            only(col, ids)
        elif part:
            where += f" AND (g.{col} IN ({','.join('?' * len(ids))}) OR e.path LIKE ? ESCAPE '\\')"
            args += ids + [_like(" ".join(part))]
    for w in rest:
        where += " AND e.path LIKE ? ESCAPE '\\'"
        args.append(_like(w))
    if t0 is not None:
        where += " AND +e.mtime>=? AND +e.mtime<?"
        args += [t0, t1]
    exts = {"video": catalog.VIDEO_EXT, "image": catalog.IMAGE_EXT}.get(kind)
    if exts:
        where += f" AND e.ext IN ({','.join('?' * len(exts))})"
        args += sorted(exts)
    if disk_id:
        where += " AND +e.disk_id=?"
        args.append(int(disk_id))
    # CROSS JOIN en de plus bij disk_id en mtime: altijd vertrekken van de beelden met gegevens en opzoeken op naam en grootte.
    # Anders kiest SQLite de index op schijf of datum, en dat duurt tot een halve minuut.
    src = f"FROM file_gps g CROSS JOIN entries e ON e.name_lc=g.name_lc AND e.size=g.size WHERE {where}"
    if files:
        rows = con.execute("SELECT e.id,e.disk_id,e.parent_id,e.name,e.path,e.is_dir,e.size,e.mtime,e.ext,e.child_count,e.duration,"
                           "e.width,e.height,e.codec,e.fps,(SELECT name FROM disks d WHERE d.id=e.disk_id) AS disk_name "
                           f"{src} ORDER BY e.mtime DESC LIMIT ?", args + [limit]).fetchall()
        total = con.execute(f"SELECT COUNT(*) {src}", args).fetchone()[0]
        return {"results": [entry_dict(r) for r in rows], "total": total, "more": total > limit}
    # mappen waar al die woorden in het pad staan, vind je al op naam
    src += " AND NOT (" + " AND ".join("e.path LIKE ? ESCAPE '\\'" for p in (cw, pw) if p) + ")"
    args += [_like(" ".join(p)) for p in (cw, pw) if p]
    rows = con.execute("SELECT e.parent_id, COUNT(*) n, MIN(e.mtime) t0, MAX(e.mtime) t1, MIN(g.place) place, MIN(g.cam) cam, "
                       f"COUNT(DISTINCT g.cam) ncam {src} GROUP BY e.parent_id ORDER BY t1 DESC", args).fetchall()
    titles = {r["id"]: place_title(r) for r in placerows}
    cams = {c[0]: c[1] for c in camrows}
    out = []
    for r in rows[:50]:
        e = con.execute("SELECT e.id,e.disk_id,e.parent_id,e.name,e.path,e.is_dir,e.size,e.ext,d.name AS disk_name "
                        "FROM entries e JOIN disks d ON d.id=e.disk_id WHERE e.id=?", (r["parent_id"],)).fetchone()
        if e:
            out.append(dict(entry_dict(e), n=r["n"], t0=r["t0"], t1=r["t1"], place=titles.get(r["place"], ""),
                            cam=cams.get(r["cam"], "") + (" en andere" if r["ncam"] > 1 else "")))
    pname = cname = None
    if pw:
        word = " ".join(pw)
        pname = next((x for r in placerows if r["id"] in pids for x in (r["muni"], r["name"]) if place_norm(x) == word), word.title())
    if cw:
        word = " ".join(cw)
        full = {cams[i] for i in cids}
        cname = "een drone" if word in ("drone", "drones") else "een gsm" if word in ("gsm", "telefoon") else \
            full.pop() if len(full) == 1 else word.upper() if len(word) < 4 else word.title()
    return {"place": pname, "cam": cname, "total": sum(r["n"] for r in rows), "more": len(rows) > 50, "folders": out}


def search_options():
    """Waaruit je kan kiezen om de resultaten te verkleinen: toestellen, plaatsen (per gemeente) en jaren."""
    cams, kinds, places = {}, {}, {}
    for r in con.execute("SELECT c.raw, COUNT(*) n FROM file_gps g JOIN cams c ON c.id=g.cam GROUP BY c.id"):
        name, kind, _ = cam_info(r["raw"])
        cams[name] = cams.get(name, 0) + r["n"]
        kinds[kind] = kinds.get(kind, 0) + r["n"]
    for r in con.execute("SELECT p.name, p.muni, p.cc, COUNT(*) n FROM file_gps g JOIN places p ON p.id=g.place GROUP BY p.id"):
        places[place_key(r)] = places.get(place_key(r), 0) + r["n"]
    years = [r[0] for r in con.execute("SELECT DISTINCT substr(pdate,1,4) y FROM projects WHERE present=1 AND pdate IS NOT NULL ORDER BY y DESC")]
    return {"cams": sorted(cams, key=str.lower), "drones": kinds.get("drone", 0),
            "places": [{"v": k, "name": k.split("|")[0]} for k in sorted(places, key=str.lower)], "years": years}


def _map_rows(kind, year, box=None):
    """Beelden met een plaats die nu in de catalogus staan, elk maar één keer (naam + grootte).
    kind: "" | drone | image | video. box: (zuid, noord, west, oost). Geeft ook de jaren terug waaruit je kan kiezen."""
    where, args = "g.lat IS NOT NULL", []
    if box:
        where += " AND g.lat BETWEEN ? AND ? AND g.lon BETWEEN ? AND ?"
        args += box
    drones = {r["id"] for r in con.execute("SELECT id, raw FROM cams") if cam_info(r["raw"])[1] == "drone"}
    exts = {"video": catalog.VIDEO_EXT, "image": catalog.IMAGE_EXT}.get(kind)
    years, rows = {}, []
    # CROSS JOIN: vertrekken van de beelden met een plaats, zie search_media. MIN(mtime): de datum hoort bij de oudste kopie.
    for r in con.execute("SELECT g.lat, g.lon, g.cam, g.place, MIN(e.mtime) t, e.id, e.parent_id, e.ext, e.name_lc, e.size FROM file_gps g CROSS JOIN entries e "
                         f"ON e.name_lc=g.name_lc AND e.size=g.size AND e.is_dir=0 WHERE {where} GROUP BY g.name_lc, g.size", args):
        if (kind == "drone" and r["cam"] not in drones) or (exts and r["ext"] not in exts):
            continue
        y = datetime.datetime.fromtimestamp(r["t"] or 0).year
        years[y] = years.get(y, 0) + 1
        if not year or y == year:
            rows.append(r)
    return rows, years


def map_points(kind="", year=0):
    """Punten voor de kaart: [breedte, lengte, aantal], op ongeveer een meter samengenomen."""
    rows, years = _map_rows(kind, year)
    pts = {}
    for r in rows:
        k = (round(r["lat"], 5), round(r["lon"], 5))
        pts[k] = pts.get(k, 0) + 1
    return {"points": [[a, o, n] for (a, o), n in pts.items()], "total": len(rows), "years": sorted(years, reverse=True)}


def map_files(box, kind="", year=0, limit=300):
    """De beelden in een stuk van de kaart, nieuwste eerst, met alle plaatsen waar ze staan.
    Een timelapse (minstens 20 foto's in één map, snel na elkaar) is één regel: `n` is dan het aantal."""
    rows, _ = _map_rows(kind, year, box)
    total = len(rows)
    rows.sort(key=lambda r: r["t"] or 0, reverse=True)
    series = {}
    for r in rows:
        if r["ext"] in catalog.IMAGE_EXT:
            series.setdefault((r["parent_id"], r["ext"], re.sub(r"\d+\.\w+$", "", r["name_lc"])), []).append(r)
    first, skip = {}, set()
    for l in series.values():
        if len(l) >= 20 and (l[0]["t"] or 0) - (l[-1]["t"] or 0) <= 15 * len(l):
            first[l[0]["id"]] = len(l)
            skip.update(r["id"] for r in l[1:])
    rows = [r for r in rows if r["id"] not in skip]
    titles = {r["id"]: place_title(r) for r in con.execute("SELECT id,name,muni,cc FROM places")}
    cams = {r["id"]: cam_info(r["raw"])[0] for r in con.execute("SELECT id, raw FROM cams")}
    out = []
    for r in rows[:limit]:
        at = con.execute("SELECT e.id, e.name, e.path, d.name AS disk FROM entries e JOIN disks d ON d.id=e.disk_id "
                         "WHERE e.name_lc=? AND e.size=? AND e.is_dir=0 ORDER BY e.id", (r["name_lc"], r["size"])).fetchall()
        if at:
            out.append({"name": at[0]["name"], "kind": catalog.kind_of(r["ext"] or "", 0), "mtime": r["t"], "size": r["size"],
                        "n": first.get(r["id"], 1), "place": titles.get(r["place"], ""), "cam": cams.get(r["cam"], ""),
                        "at": [{"id": a["id"], "disk": a["disk"], "path": a["path"]} for a in at]})
    return {"files": out, "total": total, "rows": len(rows)}


def wipe_check(disk_id):
    """Welke bestanden staan alleen op deze schijf? (op basis van naam + grootte)"""
    total = con.execute("SELECT COUNT(*) FROM entries WHERE disk_id=? AND is_dir=0", (disk_id,)).fetchone()[0]
    rows = con.execute(
        "SELECT e.id, e.path, e.size FROM entries e WHERE e.disk_id=? AND e.is_dir=0 AND NOT EXISTS ("
        " SELECT 1 FROM entries o WHERE o.name_lc=e.name_lc AND o.size=e.size AND o.disk_id!=e.disk_id)"
        " ORDER BY e.path", (disk_id,)).fetchall()
    return {"total": total, "unique_count": len(rows), "unique_size": sum(r["size"] for r in rows),
            "unique": [dict(r) for r in rows[:1000]]}


def overlap(disk_id):
    """Per andere schijf: hoeveel bestanden van deze schijf staan daar ook (op naam + grootte)."""
    rows = con.execute(
        "SELECT x.other AS disk_id, d.name AS name, COUNT(*) AS files, COALESCE(SUM(x.size),0) AS size FROM ("
        " SELECT DISTINCT e.id, e.size, o.disk_id AS other FROM entries e"
        " JOIN entries o ON o.name_lc=e.name_lc AND o.size=e.size AND o.disk_id!=e.disk_id AND o.is_dir=0"
        " WHERE e.disk_id=? AND e.is_dir=0) x JOIN disks d ON d.id=x.other"
        " GROUP BY x.other ORDER BY files DESC", (disk_id,)).fetchall()
    w = wipe_check(disk_id)
    return {"total": w["total"], "unique_count": w["unique_count"], "unique_size": w["unique_size"],
            "others": [dict(r) for r in rows]}


def overlap_files(disk_id, other_id, limit=3000):
    rows = con.execute(
        "SELECT e.id AS id, e.path AS path, e.size AS size, MIN(o.id) AS other_id, MIN(o.path) AS other_path"
        " FROM entries e JOIN entries o ON o.name_lc=e.name_lc AND o.size=e.size AND o.disk_id=? AND o.is_dir=0"
        " WHERE e.disk_id=? AND e.is_dir=0 GROUP BY e.id ORDER BY e.path LIMIT ?",
        (other_id, disk_id, limit)).fetchall()
    return [dict(r) for r in rows]


def unique_files(disk_id):
    return wipe_check(disk_id)["unique"]


def pairs():
    """Alle schijfparen met hoeveel bestanden ze gemeen hebben (naam + grootte)."""
    rows = con.execute(
        "SELECT a, b, COUNT(*) AS files, COALESCE(SUM(size),0) AS size FROM ("
        " SELECT DISTINCT e.id, e.size, e.disk_id AS a, o.disk_id AS b FROM entries e"
        " JOIN entries o ON o.name_lc=e.name_lc AND o.size=e.size AND o.disk_id>e.disk_id AND o.is_dir=0"
        " WHERE e.is_dir=0) GROUP BY a, b ORDER BY files DESC").fetchall()
    names = {r["id"]: dict(r) for r in con.execute("SELECT id, name, kind, file_count FROM disks")}
    out = []
    for r in rows:
        if r["a"] in names and r["b"] in names:
            out.append({"a": names[r["a"]], "b": names[r["b"]], "files": r["files"], "size": r["size"]})
    uniq = []
    for d in names.values():
        w = wipe_check(d["id"])
        uniq.append({"disk": d, "unique_count": w["unique_count"], "unique_size": w["unique_size"], "total": w["total"]})
    uniq.sort(key=lambda x: -x["unique_count"])
    return {"pairs": out, "unique": uniq}


def projects_list():
    rows = con.execute(
        "SELECT name_lc, MAX(name) AS name, MAX(pdate) AS pdate, SUM(present) AS present, "
        "MAX(CASE WHEN present=1 THEN size ELSE 0 END) AS size, MIN(first_seen) AS first_seen, MAX(gone_at) AS gone_at, "
        "MAX(size) AS last_size "
        "FROM projects GROUP BY name_lc").fetchall()
    out = [dict(r) for r in rows]
    meta = {r["name_lc"]: dict(r) for r in con.execute("SELECT * FROM project_meta")}
    for r in out:
        m = meta.get(r["name_lc"]) or {}
        r["keep_until"] = m.get("keep_until")
        r["fav"] = bool(m.get("fav"))
        r["tags"] = [t for t in (m.get("tags") or "").split(",") if t]
    out.sort(key=lambda r: (r["pdate"] is None, "" if r["pdate"] is None else r["pdate"], r["name"].lower()))
    dated = sorted([r for r in out if r["pdate"]], key=lambda r: (r["pdate"], r["name"].lower()), reverse=True)
    undated = sorted([r for r in out if not r["pdate"]], key=lambda r: r["name"].lower())
    return dated + undated


def deletable():
    """Projecten waarvan de bewaartermijn voorbij is en die nog ergens staan."""
    now = time.time()
    out = []
    for m in con.execute("SELECT * FROM project_meta WHERE keep_until IS NOT NULL AND keep_until < ?", (now,)):
        rows = con.execute("SELECT p.name, p.size, d.name AS disk FROM projects p JOIN disks d ON d.id=p.disk_id "
                           "WHERE p.name_lc=? AND p.present=1", (m["name_lc"],)).fetchall()
        if not rows:
            continue
        out.append({"name_lc": m["name_lc"], "name": rows[0]["name"], "keep_until": m["keep_until"],
                    "size": sum(r["size"] or 0 for r in rows), "disks": [r["disk"] for r in rows]})
    # standaard bewaartermijn van het team: projecten zonder eigen termijn, ouder dan zoveel jaar
    years = int(catalog.get_team(con).get("keep_years") or 0)
    if years > 0:
        seen = {r["name_lc"] for r in out}
        own = {r[0] for r in con.execute("SELECT name_lc FROM project_meta WHERE keep_until IS NOT NULL")}
        rows = con.execute("SELECT p.name, p.name_lc, p.pdate, p.size, d.name AS disk FROM projects p "
                           "JOIN disks d ON d.id=p.disk_id WHERE p.present=1 AND p.pdate IS NOT NULL").fetchall()
        groups = {}
        for r in rows:
            if r["name_lc"] in seen or r["name_lc"] in own:
                continue
            try:
                d = datetime.date.fromisoformat(r["pdate"])
                until = time.mktime(d.replace(year=d.year + years).timetuple())
            except ValueError:
                continue
            if until >= now:
                continue
            g = groups.setdefault(r["name_lc"], {"name_lc": r["name_lc"], "name": r["name"], "keep_until": until,
                                                 "size": 0, "disks": [], "default": True})
            g["size"] += r["size"] or 0
            g["disks"].append(r["disk"])
        out.extend(groups.values())
    out.sort(key=lambda r: -r["size"])
    return out


def project_detail(name_lc):
    pres = con.execute(
        "SELECT p.*, d.name AS disk_name, d.kind AS kind FROM projects p JOIN disks d ON d.id=p.disk_id "
        "WHERE p.name_lc=? ORDER BY p.present DESC, d.kind='hdd', d.name", (name_lc,)).fetchall()
    out = []
    for p in pres:
        x = dict(p)
        e = con.execute("SELECT id FROM entries WHERE disk_id=? AND path=? AND is_dir=1",
                        (p["disk_id"], p["path"])).fetchone() if p["present"] else None
        x["entry_id"] = e["id"] if e else None
        out.append(x)
    ev = con.execute("SELECT * FROM project_events WHERE name_lc=? ORDER BY ts DESC, id DESC", (name_lc,)).fetchall()
    m = con.execute("SELECT * FROM project_meta WHERE name_lc=?", (name_lc,)).fetchone()
    meta = {"keep_until": m["keep_until"] if m else None, "fav": bool(m["fav"]) if m else False,
            "tags": [t for t in ((m["tags"] if m else "") or "").split(",") if t]}
    return {"presence": out, "events": [dict(r) for r in ev], "meta": meta,
            "name": out[0]["name"] if out else name_lc, "pdate": out[0]["pdate"] if out else None}


def not_backed(disk_id, limit=2000):
    rows = con.execute("SELECT id, path, size FROM entries WHERE disk_id=? AND is_dir=0 AND backed_files=0 "
                       "ORDER BY path LIMIT ?", (disk_id, limit)).fetchall()
    return [dict(r) for r in rows]


THUMB_DIR = None
# Kopie op een Mac: waar de echte catalogus staat, en of miniaturen ook op de Mac bewaard worden
# ---------------------------------------------------------------- meldingen via Home Assistant
# Als add-on: via de Supervisor (homeassistant_api in config.yaml). Standalone of Docker: HA_URL + HA_TOKEN.
def supervisor_token():
    """Sleutel van de Supervisor. Normaal in de omgeving; met de s6-init van het basisbeeld staat ze
    soms alleen in een bestand (dan zag de server ze niet en werkten meldingen niet)."""
    tok = os.environ.get("SUPERVISOR_TOKEN") or os.environ.get("HASSIO_TOKEN")
    if tok:
        return tok.strip()
    for f in ("/run/s6/container_environment/SUPERVISOR_TOKEN", "/var/run/s6/container_environment/SUPERVISOR_TOKEN",
              "/run/s6/container_environment/HASSIO_TOKEN"):
        try:
            with open(f) as fh:
                tok = fh.read().strip()
            if tok:
                return tok
        except OSError:
            pass
    return None


def ha_api():
    tok = supervisor_token()
    if tok:
        return "http://supervisor/core/api", tok
    url, tok = (os.environ.get("HA_URL") or "").rstrip("/"), os.environ.get("HA_TOKEN")
    if url and tok:
        return url + "/api", tok
    return None, None


def ha_call(method, path, body=None, timeout=8):
    base, tok = ha_api()
    if not base:
        raise RuntimeError("Geen verbinding met Home Assistant ingesteld")
    req = urllib.request.Request(base + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + tok, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        raw = r.read()
        return json.loads(raw) if raw else None


def notify_services():
    if not ha_api()[0]:
        return {"available": False, "services": [], "persons": {}}
    try:
        out = []
        for d in ha_call("GET", "/services") or []:
            if d.get("domain") == "notify":
                out += ["notify." + k for k in (d.get("services") or {}) if k not in ("send_message", "persistent_notification")]
        return {"available": True, "services": sorted(out), "persons": person_phones(set(out))}
    except Exception as e:
        return {"available": False, "services": [], "persons": {}, "error": str(e)}


def person_phones(services):
    """Per persoon in Home Assistant de telefoon (notify.mobile_app_...): via de device trackers van die persoon."""
    out = {}
    for st in ha_call("GET", "/states") or []:
        eid = st.get("entity_id") or ""
        if not eid.startswith("person."):
            continue
        a = st.get("attributes") or {}
        name = a.get("friendly_name") or eid[7:]
        for dt in a.get("device_trackers") or []:
            svc = "notify.mobile_app_" + dt.split(".", 1)[-1]
            if svc in services:
                out[name] = svc
                break
    return out


def phone_for(user):
    """De telefoon van de gebruiker die in Free Space gekozen is: zelfde naam als een persoon in Home Assistant
    (hoofdletters en spaties maken niet uit; ook alleen de voornaam mag)."""
    if not user:
        return None
    svcs = set(notify_services().get("services") or [])
    persons = person_phones(svcs)
    norm = lambda x: "".join(ch for ch in x.lower() if ch.isalnum())
    u = norm(user)
    for name, svc in persons.items():
        if norm(name) == u:
            return svc
    first = norm(user.split()[0])
    hits = [svc for name, svc in persons.items() if norm(name.split()[0]) == first]
    if len(hits) == 1:
        return hits[0]
    # verkorte naam: "Fred" in Free Space, "Frederik" in Home Assistant (of omgekeerd)
    pre = lambda a, b: len(a) >= 3 and len(b) >= 3 and (a.startswith(b) or b.startswith(a))
    hits = [svc for name, svc in persons.items() if pre(norm(name.split()[0]), first)]
    if len(hits) == 1:
        return hits[0]
    # geen persoon met een telefoon: de naam van de telefoon zelf, bv. notify.mobile_app_iphone_van_fred.
    # Liefst een telefoon (geen Mac of iPad), en alleen als er precies één past.
    import re as _re
    mine = [x for x in svcs if x.startswith("notify.mobile_app_")
            and any(pre(w, first) for w in _re.split(r"[_\W]+", x.lower()[len("notify.mobile_app_"):]))]
    phones = [x for x in mine if not _re.search(r"macbook|imac|mac_|ipad|tablet", x)]
    for lst in (phones, mine):
        if len(lst) == 1:
            return lst[0]
    return None


REMOTE = (os.environ.get("CATALOG_REMOTE") or "").rstrip("/")
THUMB_CACHE = os.environ.get("CATALOG_THUMB_CACHE", "1") == "1"
REMOTE_DOWN = {"until": 0}


def remote_thumb(key):
    if time.time() < REMOTE_DOWN["until"]:
        return None                        # Home Assistant antwoordde net niet: even niet meer proberen
    try:
        url = REMOTE + "/api/thumb_key?" + urllib.parse.urlencode({"k": key})
        with urllib.request.urlopen(url, timeout=3) as r:
            data = r.read()
        return data if len(data) >= 300 else None
    except urllib.error.HTTPError:
        return None
    except Exception:
        REMOTE_DOWN["until"] = time.time() + 60
        return None


def thumb_dir():
    global THUMB_DIR
    if THUMB_DIR is None:
        THUMB_DIR = os.path.join(BACKUP_DIR, "thumbs") if share_mounted() else \
            os.path.join(os.path.dirname(os.path.abspath(catalog.DB_PATH)), "thumbs")
        os.makedirs(THUMB_DIR, exist_ok=True)
    return THUMB_DIR


def thumb_ok(fp):
    """Een thumbnail van minder dan 300 bytes is (bijna) egaal zwart: telt als 'geen thumbnail'."""
    try:
        return os.path.getsize(fp) >= 300
    except OSError:
        return False


def thumb_path(key):
    h = hashlib.sha1(key.encode("utf-8")).hexdigest()
    return os.path.join(thumb_dir(), h[:2], h[2:22] + ".img")


def thumb_key(name, size):
    return f"{name.lower()}|{size}"


def events(limit=50):
    rows = con.execute("SELECT ev.*, d.name AS disk_name FROM events ev LEFT JOIN disks d ON d.id=ev.disk_id "
                       "ORDER BY ts DESC LIMIT ?", (limit,)).fetchall()
    return [dict(r) for r in rows]


UPLOAD_DIR = os.path.join(os.path.dirname(os.path.abspath(catalog.DB_PATH)), "uploads")
USERS_FILE = os.path.join(catalog.HERE, "users.txt")


def users():
    if OPTIONS.get("users"):
        return [u for u in OPTIONS["users"] if str(u).strip()]
    try:
        with open(USERS_FILE, encoding="utf-8") as f:
            return [l.strip() for l in f if l.strip() and not l.startswith("#")]
    except FileNotFoundError:
        return ["Gast"]


BROWSE_ROOTS = ["/Volumes", "/media", "/mnt", "/run/media", os.path.expanduser("~")]


def browse(path):
    """Mappen tonen om een map te kiezen (alleen onder /Volumes of je thuismap)."""
    path = os.path.abspath(path or "/Volumes")
    if not any(path == r or path.startswith(r.rstrip("/") + "/") for r in BROWSE_ROOTS if os.path.isdir(r)):
        path = "/Volumes" if os.path.isdir("/Volumes") else os.path.expanduser("~")
    try:
        names = sorted((e.name for e in os.scandir(path)
                        if e.is_dir() and not e.name.startswith(".") and not e.is_symlink()), key=str.lower)
    except OSError:
        names = []
    parent = os.path.dirname(path)
    can_up = path not in BROWSE_ROOTS
    return {"path": path, "parent": parent if can_up else None, "dirs": names}


def run_job(path, user, probe, decision):
    def progress(**k):
        with JOB_LOCK:
            JOB.update(k)
    try:
        res = catalog.index_path(path, user, probe, decision, progress=progress)
        with JOB_LOCK:
            JOB.update(running=False, result=res, phase="done")
    except Exception as ex:
        with JOB_LOCK:
            JOB.update(running=False, result={"error": str(ex)}, phase="error")


def _close_thread_con():
    c = getattr(_tls, "con", None)
    if c is not None:
        try:
            c.close()
        except Exception:
            pass
        _tls.con = None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def handle(self):
        try:
            super().handle()
        finally:
            _close_thread_con()

    def send_json(self, obj, code=200):
        body = json.dumps(obj, default=str).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def send_export(self):
        tag = gen_tag()
        if self.headers.get("If-None-Match") == tag:
            self.send_response(304)
            self.send_header("ETag", tag)
            self.end_headers()
            return
        if BG["running"] or not BG_QUEUE.empty():
            self.send_response(503)
            self.send_header("Retry-After", "60")
            self.end_headers()
            return
        with EXPORT["lock"]:
            fresh = os.path.exists(EXPORT_PATH) and time.time() - EXPORT.get("made", 0) < 1800
            # de Mac-app heeft net zelf wijzigingen doorgegeven: dan wel meteen een nieuwe kopie
            if "fresh=1" in (urlparse(self.path).query or ""):
                fresh = False
            if EXPORT["gen"] != tag and fresh:
                # hoogstens één nieuwe kopie per half uur: de vorige is nog goed genoeg
                if self.headers.get("If-None-Match") == EXPORT["gen"]:
                    self.send_response(304)
                    self.send_header("ETag", EXPORT["gen"])
                    self.end_headers()
                    return
                tag = EXPORT["gen"]
            elif EXPORT["gen"] != tag or not os.path.exists(EXPORT_PATH):
                log("Kopie maken voor de Mac-app...")
                make_export()
                EXPORT["gen"] = tag
                EXPORT["made"] = time.time()
                log(f"Kopie klaar ({os.path.getsize(EXPORT_PATH) // 1048576} MB)")
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Encoding", "gzip")
        self.send_header("ETag", tag)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        gz = gzip.GzipFile(fileobj=self.wfile, mode="wb", compresslevel=1)
        with open(EXPORT_PATH, "rb") as f:
            while True:
                b = f.read(1 << 20)
                if not b:
                    break
                gz.write(b)
                time.sleep(0.003)
        gz.close()
        self.close_connection = True

    def proxy(self, method, raw=None):
        """Door naar Home Assistant (Mac-app met een catalogus die alleen live werkt)."""
        import urllib.request, urllib.error
        hdr = {k: v for k, v in self.headers.items() if k.lower() in ("content-type", "user-agent", "if-none-match", "content-encoding")}
        req = urllib.request.Request(PROXY + self.path, data=raw, method=method, headers=hdr)
        try:
            r = urllib.request.urlopen(req, timeout=300)
            code, h, data = r.status, r.headers, r.read()
        except urllib.error.HTTPError as e:
            code, h, data = e.code, e.headers, e.read()
        except Exception as e:
            return self.send_json({"error": "Home Assistant is niet bereikbaar: %s" % e}, 502)
        self.send_response(code)
        for k in ("Content-Type", "ETag", "Cache-Control", "Content-Encoding", "Content-Disposition"):
            if h.get(k):
                self.send_header(k, h.get(k))
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if method != "HEAD":
            self.wfile.write(data)

    def do_GET(self):
        u = urlparse(self.path)
        if PROXY and u.path.startswith("/api/"):
            return self.proxy("GET")
        q = {k: v[0] for k, v in parse_qs(u.query).items()}
        p = u.path
        if p == "/api/export":
            return self.send_export()
        if p == "/api/nowhere":
            return self.send_json(catalog.nowhere_files(con, int(q["disk"])))
        if p == "/api/disks":
            return self.send_json(disks())
        if p == "/api/list":
            par = q.get("parent", "")
            if not par.isdigit():
                return self.send_json([])
            return self.send_json(list_dir(int(par)))
        if p == "/api/path":
            return self.send_json(ancestors(int(q["id"])))
        if p == "/api/entry":
            return self.send_json(file_detail(int(q["id"])))
        if p == "/api/search":
            if q.get("from") and q.get("to"):
                try:
                    t0, t1 = float(q["from"]), float(q["to"])
                    if not (-2e9 < t0 < t1 < 2e10):
                        raise ValueError
                except ValueError:
                    return self.send_json({"error": "Ongeldige periode"}, 400)
                if q.get("strict"):         # het jaar uit de filterbalk: gewoon op naam zoeken, maar enkel in dat jaar
                    return self.send_json(dict(search(q.get("rest", ""), q.get("kind", ""), q.get("disk"), 300, t0, t1), dated=True))
                return self.send_json(search_dated(q.get("q", ""), q.get("kind", ""), q.get("disk"), t0, t1, q.get("rest", "")))
            return self.send_json(search(q.get("q", ""), q.get("kind", ""), q.get("disk")))
        if p == "/api/search_media":
            try:
                t = (float(q["from"]), float(q["to"])) if q.get("from") and q.get("to") else (None, None)
            except ValueError:
                return self.send_json({"error": "Ongeldige periode"}, 400)
            return self.send_json(search_media(q.get("q", ""), *t, q.get("cam", ""), q.get("place", ""), q.get("kind", ""), q.get("disk")))
        if p == "/api/search_options":
            return self.send_json(search_options())
        if p in ("/api/map_points", "/api/map_files"):
            try:
                kind, year = q.get("kind", ""), int(q.get("year") or 0)
                if p == "/api/map_points":
                    return self.send_json(map_points(kind, year))
                return self.send_json(map_files([float(q[k]) for k in ("s", "n", "w", "e")], kind, year))
            except (KeyError, ValueError):
                return self.send_json({"error": "Ongeldig stuk van de kaart"}, 400)
        if p == "/api/wipecheck":
            return self.send_json(wipe_check(int(q["disk"])))
        if p == "/api/folders_status":
            return self.send_json(catalog.folder_status(con, int(q["disk"])))
        if p == "/api/first_shot":
            return self.send_json({"mtime": catalog.first_shot(con, int(q["disk"]), q.get("path", "/"))})
        if p == "/api/entry_at":
            # een map die in Finder gekozen werd: welke map in de catalogus is dat?
            path = "/" + q.get("path", "").strip("/")
            for name in [x for x in q.get("disk", "").split("|") if x]:
                r = con.execute("SELECT e.id FROM entries e JOIN disks d ON d.id=e.disk_id "
                                "WHERE d.name=? AND e.path=? AND e.is_dir=1 LIMIT 1", (name, path)).fetchone()
                if r:
                    return self.send_json({"id": r["id"]})
            return self.send_json({"id": None})
        if p == "/api/folder_compare":
            return self.send_json(catalog.folder_compare(con, int(q["a"]), int(q["b"]), full=q.get("full") == "1"))
        if p == "/api/dubbel_compare":
            return self.send_json(catalog.dubbel_compare(con, q["name"].lower(), int(q["disk"])))
        if p == "/api/dubbel":
            return self.send_json(catalog.get_dubbel(con))
        if p == "/api/dubbel_missing":
            return self.send_json(catalog.dubbel_missing(con, q["name"].lower(), int(q["disk"])))
        if p == "/api/filelist":
            return self.send_json(catalog.file_list(con, int(q["disk"]), q.get("mode", "backed"), q.get("sort", "path")))
        if p in ("/api/thumb", "/api/thumb_key"):
            if p == "/api/thumb_key":
                key = q.get("k", "")
            else:
                r = con.execute("SELECT name, size FROM entries WHERE id=?", (int(q["id"]),)).fetchone()
                key = thumb_key(r["name"], r["size"]) if r else ""
            fp = thumb_path(key) if key else None
            data = None
            if fp and thumb_ok(fp):
                data = open(fp, "rb").read()
            elif key and REMOTE and p == "/api/thumb":
                # kopie op de Mac: miniatuur ophalen bij Home Assistant, en alleen bewaren als dat mag
                data = remote_thumb(key)
                if data and THUMB_CACHE:
                    try:
                        os.makedirs(os.path.dirname(fp), exist_ok=True)
                        with open(fp, "wb") as f:
                            f.write(data)
                    except OSError:
                        pass
            if not data:
                self.send_response(404)
                self.end_headers()
                return
            ctype = "image/webp" if data[8:12] == b"WEBP" else "image/jpeg" if data[:2] == b"\xff\xd8" else "image/png"
            self.send_response(200)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "max-age=86400")
            self.end_headers()
            self.wfile.write(data)
            return
        if p == "/api/pairs":
            return self.send_json(pairs())
        if p == "/api/project_places":
            rows = con.execute("SELECT p.name, p.pdate, p.path, p.size, d.name AS disk, d.kind FROM projects p "
                               "JOIN disks d ON d.id=p.disk_id WHERE p.present=1 AND d.kind IN ('ssd','hdd','intern') "
                               "ORDER BY p.pdate DESC, p.name").fetchall()
            return self.send_json([dict(r) for r in rows])
        if p == "/api/team":
            return self.send_json(catalog.get_team(con))
        if p == "/api/hash":
            # wanneer en met welk controlegetal dit bestand gecontroleerd is
            return self.send_json(catalog.get_hash(con, q.get("disk", ""), q.get("path", "")))
        if p == "/api/hash_count":
            rows = catalog.hashes_under(con, q.get("disk", ""), q.get("path", "/"))
            return self.send_json({"n": len(rows)})
        if p == "/api/mhl":
            xml, n = catalog.mhl_xml(con, q.get("disk", ""), q.get("path", "/"), "Free Space " + VERSION)
            if not xml:
                return self.send_json({"error": "Voor deze map zijn nog geen controlegetallen bewaard."}, 404)
            data = xml.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/xml; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        if p == "/api/notify_services":
            return self.send_json(notify_services())
        if p == "/api/deletable":
            return self.send_json(deletable())
        if p == "/api/tags":
            tags = set()
            for (t,) in con.execute("SELECT tags FROM project_meta WHERE tags != ''"):
                tags.update(x for x in t.split(",") if x)
            return self.send_json(sorted(tags, key=str.lower))
        if p == "/api/projects":
            return self.send_json(projects_list())
        if p == "/api/project":
            return self.send_json(project_detail(q["name"].lower()))
        if p == "/api/notbacked":
            return self.send_json(not_backed(int(q["disk"])))
        if p == "/api/overlap":
            return self.send_json(overlap(int(q["disk"])))
        if p == "/api/overlap_files":
            if q.get("other") == "none":
                return self.send_json(unique_files(int(q["disk"])))
            return self.send_json(overlap_files(int(q["disk"]), int(q["other"])))
        if p == "/api/changes":
            return self.send_json(catalog.get_changes(con, int(q["disk"])))
        if p == "/api/events":
            return self.send_json(events())
        if p == "/api/status":
            with JOB_LOCK:
                job = dict(JOB)
            known = {r[0]: r[1] for r in con.execute("SELECT mount_path, name FROM disks")}
            vols = catalog.list_volumes() if LOCAL_INDEX else []
            for v in vols:
                v["known"] = v["path"] in known
            return self.send_json({"ffprobe": catalog.has_ffprobe(), "volumes": vols, "users": users(), "job": job,
                                   "home": os.path.expanduser("~"), "db": catalog.DB_PATH, "version": VERSION,
                                   "local_index": LOCAL_INDEX, "readonly": READONLY and not LOCAL, "local": LOCAL, "gen": gen_tag(),
                                   "catalog_id": catalog.catalog_id(con), "app": "free-space",
                                   "bg": {"running": BG["running"] or not BG_QUEUE.empty(), "label": BG["label"]}})
        if p == "/api/browse":
            return self.send_json(browse(q.get("path")))
        # statische bestanden
        f = "index.html" if p in ("/", "") else p.lstrip("/")
        fp = os.path.normpath(os.path.join(STATIC, f))
        if not fp.startswith(STATIC) or not os.path.isfile(fp):
            self.send_response(404)
            self.end_headers()
            return
        ctype = {"html": "text/html", "js": "text/javascript", "css": "text/css", "svg": "image/svg+xml",
                 "png": "image/png", "json": "application/manifest+json", "webmanifest": "application/manifest+json"}.get(
            fp.rsplit(".", 1)[-1], "application/octet-stream")
        data = open(fp, "rb").read()
        self.send_response(200)
        self.send_header("Content-Type", ctype + ("" if ctype.startswith("image/") else "; charset=utf-8"))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        u = urlparse(self.path)
        if PROXY and u.path.startswith("/api/"):
            n = int(self.headers.get("Content-Length") or 0)
            return self.proxy("POST", self.rfile.read(n))
        # Op de kopie van een Mac mag alleen een kaart toegevoegd worden (en hun beeldjes); de rest is alleen lezen.
        ro_ok = ("/api/gps", "/api/gps_have", "/api/card_check", "/api/ratings", "/api/thumbs_have", "/api/thumb_upload", "/api/upload_chunk", "/api/upload_finish",
                 "/api/upload_start")
        if LOCAL:
            ro_ok = ro_ok + ("/api/check", "/api/set_disk", "/api/set_capacity", "/api/delete_disk", "/api/project_forget",
                             "/api/project_meta", "/api/project_rename", "/api/team", "/api/notify", "/api/hashes")
        if READONLY and u.path not in ro_ok:
            return self.send_json({"error": "Dit is de kopie op je Mac: hier kan niets gewijzigd worden. "
                                            "Indexeren gaat via de catalogus op Home Assistant."}, 403)
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n)
        if raw[:2] == b"\x1f\x8b":          # gzip-gecomprimeerd
            raw = gzip.decompress(raw)
        body = json.loads(raw or b"{}")
        if READONLY and not LOCAL and u.path == "/api/upload_start" and ((body.get("info") or {}).get("kind") != "kaart") \
                and not body.get("local_update"):
            return self.send_json({"error": "Dit is de kopie op je Mac: hier kan niets gewijzigd worden."}, 403)
        if u.path == "/api/check":
            return self.send_json(catalog.check(con, body["info"]))
        # Upload in stukken: start -> chunk (meerdere keren) -> finish
        # Upload in stukken: start -> chunk (meerdere keren) -> finish. Alles gaat via de staging-tabel.
        # een catalogus alleen op dit toestel (CATALOG_BIND=local) leest het eigen toestel altijd in
        if not LOCAL and os.environ.get("CATALOG_BIND") != "local" and u.path in ("/api/upload_start", "/api/upload") \
                and str((body.get("info") or {}).get("uuid") or "").startswith("mac:") and not catalog.macs_allowed(con):
            # Macs worden hier niet ingelezen (instelling uit): ieder ziet zijn eigen Mac live in de app.
            return self.send_json({"error": "In deze catalogus worden Macs niet ingelezen. Je eigen Mac zie je live in de app.",
                                   "mac_skipped": True}, 409)
        if u.path == "/api/upload_start":
            token = uuid.uuid4().hex
            meta = {k: body.get(k) for k in ("info", "user", "decision", "sync", "append", "local_update")}
            con.execute("INSERT INTO stage_meta(token, ts, meta) VALUES (?,?,?)", (token, time.time(), json.dumps(meta)))
            con.commit()
            return self.send_json({"token": token})
        if u.path == "/api/upload_chunk":
            token = str(body["token"])
            if not con.execute("SELECT 1 FROM stage_meta WHERE token=?", (token,)).fetchone():
                return self.send_json({"error": "Onbekende upload"}, 400)
            catalog.stage_insert(con, token, body["entries"])
            return self.send_json({"ok": True})
        if u.path == "/api/upload_finish":
            token = str(body["token"])
            row = con.execute("SELECT meta FROM stage_meta WHERE token=?", (token,)).fetchone()
            if not row:
                return self.send_json({"error": "Onbekende upload"}, 400)
            meta = json.loads(row["meta"])
            if LOCAL and not meta.get("local_update") and (meta.get("info") or {}).get("kind") != "kaart":
                outbox_upload(token, meta)          # in de pagina op de Mac geïndexeerd: later doorgeven
            try:
                res = catalog.ingest_sync(con, token, meta) if meta.get("sync") else catalog.ingest_stage(con, token, meta)
            except ValueError as ex:
                return self.send_json({"error": str(ex)}, 400)
            BG_QUEUE.put(("after", res["disk_id"]))
            return self.send_json(res)
        if u.path == "/api/upload":
            entries = catalog.unpack(body["entries"])
            if not entries:
                return self.send_json({"error": "Lege index"}, 400)
            res = catalog.ingest(con, body["info"], body.get("user") or "?", body.get("decision"), entries,
                                 mount_path=body.get("mount_path"))
            return self.send_json(res)
        if u.path == "/api/index":
            if not LOCAL_INDEX:
                return self.send_json({"error": "Indexeren gebeurt op de Mac."}, 400)
            path = body.get("path", "")
            if not os.path.isdir(path):
                return self.send_json({"error": "Map of schijf niet gevonden: " + path}, 400)
            with JOB_LOCK:
                if JOB.get("running"):
                    return self.send_json({"error": "Er is al een indexering bezig."}, 409)
            if body.get("decision") is None:
                info = catalog.volume_info(path)
                status, row = catalog.find_disk(con, info)
                if status == "name_match":
                    return self.send_json({"needs_confirm": True, "name": info["name"], "capacity": info["capacity"],
                                           "candidate": dict(row)})
            with JOB_LOCK:
                JOB.clear()
                JOB.update(running=True, phase="scan", done=0, path=path, started=time.time())
            threading.Thread(target=run_job, daemon=True,
                             args=(path, body.get("user") or "?", bool(body.get("probe")),
                                   body.get("decision") or "new")).start()
            return self.send_json({"started": True})
        if u.path == "/api/set_disk":
            if LOCAL:
                outbox_op(u.path, body, body["disk"])
            cap = body.get("capacity")
            catalog.set_disk(con, int(body["disk"]),
                             capacity=None if cap is None else (int(cap) or 0),
                             kind=body.get("kind"), folders=body.get("folders"))
            if body.get("kind") is not None:
                BG_QUEUE.put(("full", None))
            return self.send_json({"ok": True})
        if u.path == "/api/ratings":
            # sterren uit de camera: [[naam, grootte, sterren, beveiligd], ...]
            rows = [(str(n).lower(), int(sz), int(r or 0), 1 if l else 0) for n, sz, r, l in (body.get("items") or [])]
            with catalog._db_lock:
                con.executemany("INSERT OR REPLACE INTO ratings(name_lc,size,rating,locked) VALUES (?,?,?,?)", rows)
                con.commit()
            GEN["n"] += 1
            return self.send_json({"ok": True, "n": len(rows)})
        if u.path == "/api/gps_have":
            have = []
            for k in body.get("keys") or []:
                n, _, sz = str(k).rpartition("|")
                if con.execute("SELECT 1 FROM file_gps WHERE name_lc=? AND size=? AND v>=2", (n, int(sz))).fetchone():
                    have.append(k)
            return self.send_json({"have": have, "v": 2})
        if u.path == "/api/gps":
            save_gps(body.get("items") or [], body.get("places") or [], body.get("cams") or [])
            GEN["n"] += 1
            return self.send_json({"ok": True})
        if u.path == "/api/presence":
            mac = (body.get("mac") or "?")[:80]
            now = time.time()
            for k, v in list(PRESENCE.items()):
                if v[0] == mac:
                    del PRESENCE[k]
            for nm in body.get("disks") or []:
                PRESENCE[str(nm).lower()] = (mac, now)
            return self.send_json({"ok": True})
        if u.path == "/api/project_meta":
            if LOCAL:
                outbox_op(u.path, body)
            nm = (body.get("name") or "").lower()
            if not nm:
                return self.send_json({"error": "geen naam"}, 400)
            with catalog._db_lock:
                con.execute("INSERT OR IGNORE INTO project_meta(name_lc, updated) VALUES(?,?)", (nm, time.time()))
                if "keep_until" in body:
                    con.execute("UPDATE project_meta SET keep_until=? WHERE name_lc=?", (body["keep_until"], nm))
                if "fav" in body:
                    con.execute("UPDATE project_meta SET fav=? WHERE name_lc=?", (1 if body["fav"] else 0, nm))
                if "tags" in body:
                    tags = ",".join(sorted({t.strip()[:40] for t in body["tags"] if t and t.strip()}, key=str.lower))
                    con.execute("UPDATE project_meta SET tags=? WHERE name_lc=?", (tags, nm))
                con.execute("UPDATE project_meta SET updated=? WHERE name_lc=?", (time.time(), nm))
                con.commit()
            GEN["n"] += 1          # zodat de kopie op de Mac dit ook krijgt
            return self.send_json({"ok": True})
        if u.path == "/api/hashes":
            # controlegetallen na een gecontroleerde kopie (geen .mhl-bestanden meer op de schijven)
            if LOCAL:
                outbox_op(u.path, body)
            n = catalog.save_hashes(con, body.get("disk") or "", body.get("items") or [], body.get("algo") or "xxhash64be", body.get("by") or "")
            return self.send_json({"ok": True, "n": n})
        if u.path == "/api/notify":
            # melding naar een telefoon via Home Assistant (bv. "backup geslaagd")
            svc = (body.get("service") or "").strip()
            try:
                if not svc or svc == "auto":
                    svc = phone_for((body.get("user") or "").strip()) or ""
                    if not svc:
                        return self.send_json({"error": "Geen telefoon gevonden voor " + (body.get("user") or "?")}, 404)
                if not svc.startswith("notify."):
                    svc = "notify." + svc          # ook "mobile_app_iphone" zonder "notify." ervoor
                if "/" in svc or " " in svc:
                    return self.send_json({"error": "Geen geldige melding"}, 400)
                ha_call("POST", "/services/notify/" + svc[7:], {"title": str(body.get("title") or "Free Space")[:200],
                                                                 "message": str(body.get("message") or "")[:2000]})
                return self.send_json({"ok": True})
            except Exception as e:
                return self.send_json({"error": str(e)}, 502)
        if u.path == "/api/team":
            # instellingen voor iedereen in deze catalogus (projectnamen, mapstructuur, bewaartermijn)
            if LOCAL:
                outbox_op(u.path, body)
            out = catalog.set_team(con, body.get("settings") or {}, body.get("by") or "")
            GEN["n"] += 1
            return self.send_json(out)
        if u.path == "/api/project_rename":
            # project hernoemd in de Mac-app: bewaartermijn, favoriet en tags gaan mee
            if LOCAL:
                outbox_op(u.path, body)
            old, new = (body.get("old") or "").lower(), (body.get("new") or "").lower()
            if old and new and old != new:
                with catalog._db_lock:
                    if not con.execute("SELECT 1 FROM project_meta WHERE name_lc=?", (new,)).fetchone():
                        con.execute("UPDATE project_meta SET name_lc=? WHERE name_lc=?", (new, old))
                    con.commit()
                GEN["n"] += 1
            return self.send_json({"ok": True})
        if u.path == "/api/project_forget" and LOCAL:
            outbox_op(u.path, body)
        if u.path == "/api/project_forget":
            # verwijderde projecten (die op geen enkele schijf meer staan) uit de catalogus halen
            names = [body["name"].lower()] if body.get("name") else [
                r[0] for r in con.execute("SELECT name_lc FROM projects GROUP BY name_lc HAVING SUM(present)=0")]
            n = 0
            with catalog._db_lock:
                for nm in names:
                    if con.execute("SELECT 1 FROM projects WHERE name_lc=? AND present=1", (nm,)).fetchone():
                        continue
                    con.execute("DELETE FROM projects WHERE name_lc=?", (nm,))
                    con.execute("DELETE FROM project_events WHERE name_lc=?", (nm,))
                    n += 1
                con.commit()
            return self.send_json({"ok": True, "removed": n})
        if u.path == "/api/card_check":
            return self.send_json({"results": catalog.card_check(con, body.get("files") or [])})
        if u.path == "/api/thumbs_have":
            keys = body.get("keys") or []
            return self.send_json({"have": [k for k in keys if thumb_ok(thumb_path(k))]})
        if u.path == "/api/thumb_upload":
            n = 0
            for it in body.get("items") or []:
                try:
                    data = base64.b64decode(it["d"])
                    if 0 < len(data) < 200000:
                        fp = thumb_path(it["k"])
                        os.makedirs(os.path.dirname(fp), exist_ok=True)
                        with open(fp, "wb") as f:
                            f.write(data)
                        n += 1
                except Exception:
                    pass
            return self.send_json({"ok": True, "saved": n})
        if u.path == "/api/set_capacity":
            if LOCAL:
                outbox_op(u.path, body, body["disk"])
            cap = int(body.get("capacity") or 0) or None
            con.execute("UPDATE disks SET capacity=? WHERE id=?", (cap, int(body["disk"])))
            con.commit()
            return self.send_json({"ok": True})
        if u.path == "/api/delete_disk":
            did = int(body["disk"])
            if LOCAL:
                outbox_op(u.path, body, did)
            con.execute("DELETE FROM entries WHERE disk_id=?", (did,))
            con.execute("DELETE FROM projects WHERE disk_id=?", (did,))
            con.execute("DELETE FROM project_events WHERE disk_id=?", (did,))
            con.execute("DELETE FROM changes WHERE disk_id=?", (did,))
            con.execute("DELETE FROM disks WHERE id=?", (did,))
            con.commit()
            BG_QUEUE.put(("full", None))
            con.commit()
            return self.send_json({"ok": True})
        self.send_json({"error": "onbekend"}, 404)


if sys.platform == "win32":
    ThreadingHTTPServer.allow_reuse_address = False     # anders kunnen op Windows twee programma's dezelfde poort delen


if __name__ == "__main__":
    try:
        srv = ThreadingHTTPServer(("127.0.0.1" if READONLY or os.environ.get("CATALOG_BIND") == "local" else "0.0.0.0", PORT), Handler)
    except OSError:
        print(f"Poort {PORT} is al in gebruik: er draait waarschijnlijk nog een oudere versie.")
        print("Sluit dat andere Terminal-venster (of druk daar Ctrl+C) en start opnieuw.")
        sys.exit(1)
    log(f"Thumbnails: {thumb_dir()}")
    log(f"Zoekindex: {'ja' if catalog.HAS_FTS else 'nee (gewoon zoeken)'}")
    log(f"Versie {VERSION} - catalogus: {catalog.DB_PATH}")
    if os.path.exists("/data/options.json"):     # als add-on: kunnen we meldingen sturen via Home Assistant?
        log("Meldingen via Home Assistant: " + ("ja" if supervisor_token() else "nee, geen SUPERVISOR_TOKEN (staat homeassistant_api: true in config.yaml?)"))
    url = f"http://localhost:{PORT}"
    log(f"Schijfcatalogus draait op poort {PORT}")
    if "--no-browser" not in sys.argv:
        threading.Timer(1.0, lambda: webbrowser.open(url)).start()
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass

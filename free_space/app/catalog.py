# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Schijfcatalogus - database en indexer.

Alles gebruikt alleen de standaardbibliotheek van Python.
ffprobe (van ffmpeg) is optioneel: als het aanwezig is, wordt video-info uitgelezen.
"""
import json
import os
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import threading
import time
import hashlib
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
def _default_db():
    # In Home Assistant is /data de vaste map van de add-on: die blijft bewaard bij herstarten en bijwerken.
    if os.path.isdir("/data") and os.access("/data", os.W_OK):
        return "/data/catalog.db"
    return os.path.join(HERE, "catalog.db")


DB_PATH = os.environ.get("CATALOG_DB") or _default_db()

VIDEO_EXT = {"mp4", "mov", "mxf", "mts", "m2ts", "avi", "mkv", "braw", "r3d", "crm", "insv", "m4v", "lrv"}
AUDIO_EXT = {"wav", "mp3", "aif", "aiff", "m4a", "flac", "bwf"}
IMAGE_EXT = {"jpg", "jpeg", "png", "tif", "tiff", "dng", "cr2", "cr3", "arw", "nef", "heic", "psd"}
PROJECT_EXT = {"drp", "prproj", "fcpbundle", "aep", "fcpxml", "xml", "edl"}

SKIP_NAMES = {
    ".Spotlight-V100", ".fseventsd", ".Trashes", ".DocumentRevisions-V100", ".TemporaryItems",
    "$RECYCLE.BIN", "System Volume Information", ".DS_Store", ".apdisk", ".VolumeIcon.icns",
}

SCHEMA = """
CREATE TABLE IF NOT EXISTS disks(
  id INTEGER PRIMARY KEY,
  uuid TEXT UNIQUE,
  name TEXT,
  fs TEXT,
  capacity INTEGER,
  free INTEGER,
  root_id INTEGER,
  file_count INTEGER DEFAULT 0,
  total_size INTEGER DEFAULT 0,
  first_seen REAL,
  last_indexed REAL,
  indexed_by TEXT,
  mount_path TEXT
);
CREATE TABLE IF NOT EXISTS entries(
  id INTEGER PRIMARY KEY,
  disk_id INTEGER,
  parent_id INTEGER,
  name TEXT,
  name_lc TEXT,
  path TEXT,
  is_dir INTEGER,
  size INTEGER,
  mtime REAL,
  ext TEXT,
  child_count INTEGER DEFAULT 0,
  duration REAL,
  width INTEGER,
  height INTEGER,
  codec TEXT,
  fps REAL
);
CREATE INDEX IF NOT EXISTS ix_parent ON entries(disk_id, parent_id);
CREATE INDEX IF NOT EXISTS ix_name ON entries(name_lc);
CREATE INDEX IF NOT EXISTS ix_namesize ON entries(name_lc, size);
CREATE TABLE IF NOT EXISTS changes(
  id INTEGER PRIMARY KEY, disk_id INTEGER, ts REAL, user TEXT, prev_ts REAL,
  kind TEXT, path TEXT, old_path TEXT, size INTEGER, elsewhere INTEGER
);
CREATE INDEX IF NOT EXISTS ix_changes ON changes(disk_id);
CREATE TABLE IF NOT EXISTS events(
  id INTEGER PRIMARY KEY, ts REAL, disk_id INTEGER, user TEXT, kind TEXT, detail TEXT
);
"""

PROJECT_SCHEMA = """
CREATE TABLE IF NOT EXISTS projects(
  id INTEGER PRIMARY KEY,
  name TEXT,
  name_lc TEXT,
  pdate TEXT,
  disk_id INTEGER,
  path TEXT,
  present INTEGER,
  first_seen REAL,
  last_seen REAL,
  gone_at REAL,
  size INTEGER,
  files INTEGER
);
CREATE INDEX IF NOT EXISTS ix_projects ON projects(name_lc);
CREATE TABLE IF NOT EXISTS project_events(
  id INTEGER PRIMARY KEY, name_lc TEXT, disk_id INTEGER, disk_name TEXT, ts REAL, kind TEXT, size INTEGER
);
CREATE INDEX IF NOT EXISTS ix_project_events ON project_events(name_lc);
CREATE TABLE IF NOT EXISTS ratings(
  name_lc TEXT, size INTEGER, rating INTEGER DEFAULT 0, locked INTEGER DEFAULT 0, PRIMARY KEY(name_lc, size)
);
CREATE TABLE IF NOT EXISTS places(
  id INTEGER PRIMARY KEY, k TEXT UNIQUE, name TEXT, muni TEXT, cc TEXT, lat REAL, lon REAL, names TEXT
);
CREATE TABLE IF NOT EXISTS file_gps(
  name_lc TEXT, size INTEGER, lat REAL, lon REAL, place INTEGER, PRIMARY KEY(name_lc, size)
) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS cams(
  id INTEGER PRIMARY KEY, raw TEXT UNIQUE
);
CREATE INDEX IF NOT EXISTS ix_gps_place ON file_gps(place) WHERE place IS NOT NULL;
CREATE TABLE IF NOT EXISTS project_meta(
  name_lc TEXT PRIMARY KEY, keep_until REAL, fav INTEGER DEFAULT 0, tags TEXT DEFAULT '', updated REAL
);
CREATE TABLE IF NOT EXISTS team_settings(
  key TEXT PRIMARY KEY, value TEXT, updated REAL, by TEXT
);
CREATE TABLE IF NOT EXISTS catalog_meta(
  key TEXT PRIMARY KEY, value TEXT
);
CREATE TABLE IF NOT EXISTS file_hashes(
  disk TEXT, path TEXT, size INTEGER, mtime REAL, hash TEXT, algo TEXT, verified REAL, by TEXT,
  PRIMARY KEY(disk, path)
);
"""

_db_lock = threading.Lock()


def _add_column(con, table, col, decl):
    cols = [r[1] for r in con.execute(f"PRAGMA table_info({table})")]
    if col not in cols:
        con.execute(f"ALTER TABLE {table} ADD COLUMN {col} {decl}")


def open_db():
    """Lichte verbinding (per thread/verzoek). Het schema wordt eenmalig bij de start aangemaakt via connect()."""
    con = sqlite3.connect(DB_PATH, timeout=120)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA busy_timeout=120000")
    con.execute("PRAGMA temp_store=FILE")
    con.execute("PRAGMA cache_size=-4000")          # ca. 4 MB per verbinding: zuinig voor de Pi
    con.execute("PRAGMA soft_heap_limit=60000000")  # SQLite probeert onder 60 MB te blijven
    return con


def connect():
    con = sqlite3.connect(DB_PATH, check_same_thread=False, timeout=120)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("PRAGMA busy_timeout=120000")
    con.executescript(SCHEMA)
    _add_column(con, "disks", "kind", "TEXT")                       # 'ssd' of 'hdd'
    _add_column(con, "entries", "desc_files", "INTEGER DEFAULT 0")  # aantal bestanden in (sub)map
    _add_column(con, "entries", "backed_files", "INTEGER DEFAULT 0")  # waarvan op een HDD
    _add_column(con, "entries", "backed_size", "INTEGER DEFAULT 0")
    _add_column(con, "entries", "elsewhere_files", "INTEGER DEFAULT 0")  # (Intern) op een SSD of HDD
    _add_column(con, "entries", "elsewhere_size", "INTEGER DEFAULT 0")
    _add_column(con, "disks", "folders", "TEXT")                       # (Intern) gekozen mappen, JSON
    con.executescript(PROJECT_SCHEMA)
    _add_column(con, "file_gps", "cam", "INTEGER")              # toestel, zie cams
    _add_column(con, "file_gps", "v", "INTEGER DEFAULT 1")      # 2 = ook het toestel is gelezen
    con.execute("CREATE INDEX IF NOT EXISTS ix_gps_cam ON file_gps(cam) WHERE cam IS NOT NULL")
    # Indexen voor snelheid
    con.execute("CREATE INDEX IF NOT EXISTS ix_entries_parent ON entries(parent_id)")
    con.execute("CREATE INDEX IF NOT EXISTS ix_entries_disk_path ON entries(disk_id, path)")
    con.execute("CREATE INDEX IF NOT EXISTS ix_mtime ON entries(mtime) WHERE is_dir=0")      # zoeken op datum
    con.execute("CREATE TABLE IF NOT EXISTS cache(k TEXT PRIMARY KEY, v TEXT, ts REAL)")
    con.executescript("""
    CREATE TABLE IF NOT EXISTS stage(
      token TEXT, tmp INTEGER, parent INTEGER, name TEXT, name_lc TEXT, rel TEXT, is_dir INTEGER,
      size INTEGER, mtime REAL, ext TEXT, children INTEGER, duration REAL, width INTEGER, height INTEGER,
      codec TEXT, fps REAL);
    CREATE INDEX IF NOT EXISTS ix_stage_tok ON stage(token, tmp);
    CREATE INDEX IF NOT EXISTS ix_stage_rel ON stage(token, rel);
    CREATE INDEX IF NOT EXISTS ix_stage_key ON stage(token, name_lc, size);
    CREATE TABLE IF NOT EXISTS stage_meta(token TEXT PRIMARY KEY, ts REAL, meta TEXT);
    CREATE TABLE IF NOT EXISTS changed_keys(disk_id INTEGER, name_lc TEXT, size INTEGER);
    CREATE INDEX IF NOT EXISTS ix_changed ON changed_keys(disk_id, name_lc, size);
    """)
    global HAS_FTS
    try:
        con.execute("CREATE VIRTUAL TABLE IF NOT EXISTS entries_fts USING fts5("
                    "name_lc, content='entries', content_rowid='id', tokenize='trigram')")
        con.executescript("""
        CREATE TRIGGER IF NOT EXISTS entries_ai AFTER INSERT ON entries BEGIN
          INSERT INTO entries_fts(rowid, name_lc) VALUES (new.id, new.name_lc);
        END;
        CREATE TRIGGER IF NOT EXISTS entries_ad AFTER DELETE ON entries BEGIN
          INSERT INTO entries_fts(entries_fts, rowid, name_lc) VALUES ('delete', old.id, old.name_lc);
        END;
        """)
        HAS_FTS = True
    except sqlite3.OperationalError:
        HAS_FTS = False
    con.commit()
    return con


HAS_FTS = False


def fts_rebuild_if_needed(con, log=print):
    """Zoekindex de eerste keer opbouwen (bij een bestaande catalogus)."""
    if not HAS_FTS:
        return
    n_entries = con.execute("SELECT COUNT(*) FROM entries").fetchone()[0]
    n_fts = con.execute("SELECT COUNT(*) FROM entries_fts_docsize").fetchone()[0] if _has_table(con, "entries_fts_docsize") else 0
    if n_entries and n_fts < n_entries * 0.99:
        log(f"Zoekindex opbouwen voor {n_entries} items (eenmalig)...")
        con.execute("INSERT INTO entries_fts(entries_fts) VALUES('rebuild')")
        con.commit()
        log("Zoekindex klaar.")


def _has_table(con, name):
    return con.execute("SELECT 1 FROM sqlite_master WHERE name=?", (name,)).fetchone() is not None


def first_shot(con, disk_id, path):
    """Datum van de oudste foto of video in een map (of op de hele schijf), None als er geen is."""
    base = "/" + path.strip("/")
    exts = sorted(VIDEO_EXT | IMAGE_EXT)
    sql = ("SELECT MIN(mtime) FROM entries WHERE disk_id=? AND is_dir=0 AND mtime>631152000 "   # voor 1990: klok niet ingesteld
           "AND ext IN (%s)" % ",".join("?" * len(exts)))
    args = [disk_id] + exts
    if base != "/":
        sql += " AND path>? AND path<?"          # alles onder deze map ("0" komt net na "/")
        args += [base + "/", base + "0"]
    return con.execute(sql, args).fetchone()[0]


def kind_of(ext, is_dir):
    if is_dir:
        return "folder"
    if ext in VIDEO_EXT:
        return "video"
    if ext in AUDIO_EXT:
        return "audio"
    if ext in IMAGE_EXT:
        return "image"
    if ext in PROJECT_EXT:
        return "project"
    return "file"


# ---------------------------------------------------------------- volume-info

def volume_info(path):
    """Naam, unieke ID, bestandssysteem en capaciteit van de schijf waarop `path` staat."""
    path = os.path.abspath(path)
    du = shutil.disk_usage(path)          # werkt op Linux, Mac en Windows
    info = {
        "uuid": None,
        "name": os.path.basename(path.rstrip("/\\")) or path,
        "fs": "?",
        "capacity": du.total,
        "free": du.free,
        "is_mount": os.path.ismount(path),
    }
    if sys.platform == "darwin":
        try:
            out = subprocess.run(["diskutil", "info", "-plist", path], capture_output=True, timeout=15).stdout
            d = plistlib.loads(out)
            info["uuid"] = d.get("VolumeUUID") or d.get("DiskUUID")
            info["fs"] = d.get("FilesystemName") or d.get("FilesystemType") or "?"
            if info["is_mount"] and d.get("VolumeName"):
                info["name"] = d["VolumeName"]
        except Exception:
            pass
    elif sys.platform.startswith("linux"):
        try:
            src = subprocess.run(["findmnt", "-n", "-o", "SOURCE,FSTYPE", "--target", path],
                                 capture_output=True, text=True, timeout=10).stdout.split()
            if src:
                info["fs"] = src[1] if len(src) > 1 else "?"
                out = subprocess.run(["blkid", "-o", "export", src[0]], capture_output=True, text=True, timeout=10).stdout
                kv = dict(l.split("=", 1) for l in out.splitlines() if "=" in l)
                info["uuid"] = kv.get("UUID")
                if info["is_mount"] and kv.get("LABEL"):
                    info["name"] = kv["LABEL"]
        except Exception:
            pass
    if not info["uuid"]:
        info["uuid"] = "path-" + hashlib.sha1(path.encode()).hexdigest()[:16]
    elif not info["is_mount"]:
        # Een gewone map (geen hele schijf): maak de ID uniek per map, handig om te testen.
        info["uuid"] = info["uuid"] + ":" + hashlib.sha1(path.encode()).hexdigest()[:10]
    return info


def list_volumes():
    """Aangesloten schijven (op de Mac onder /Volumes, op Linux onder /media en /mnt)."""
    roots = ["/Volumes"] if sys.platform == "darwin" else ["/media", "/mnt", "/run/media"]
    vols = []
    for r in roots:
        if not os.path.isdir(r):
            continue
        for base, dirs, _ in os.walk(r):
            for d in list(dirs):
                p = os.path.join(base, d)
                if os.path.islink(p) or d.startswith("."):
                    continue
                if os.path.ismount(p):
                    try:
                        st = os.statvfs(p)
                        cap, free = st.f_blocks * st.f_frsize, st.f_bavail * st.f_frsize
                    except OSError:
                        cap = free = None
                    vols.append({"name": d, "path": p, "capacity": cap, "free": free})
            if base.count(os.sep) - r.count(os.sep) >= 2:
                dirs[:] = []
    return vols


# ---------------------------------------------------------------- scannen

def has_ffprobe():
    return shutil.which("ffprobe") is not None


def probe(path):
    try:
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-print_format", "json", "-show_entries",
             "format=duration:stream=codec_type,codec_name,width,height,r_frame_rate", path],
            capture_output=True, timeout=30).stdout
        d = json.loads(out or b"{}")
    except Exception:
        return {}
    res = {}
    try:
        res["duration"] = float(d.get("format", {}).get("duration"))
    except (TypeError, ValueError):
        pass
    for s in d.get("streams", []):
        if s.get("codec_type") == "video":
            res["codec"] = s.get("codec_name")
            res["width"] = s.get("width")
            res["height"] = s.get("height")
            try:
                n, m = s.get("r_frame_rate", "0/1").split("/")
                res["fps"] = round(float(n) / float(m), 3) if float(m) else None
            except Exception:
                pass
            break
    return res


def scan(root, progress=None, do_probe=False):
    """Loopt de hele mappenstructuur af. Geeft een lijst entries terug (index 0 = root)."""
    root = os.path.abspath(root)
    entries = [{"tmp": 0, "parent": None, "name": "", "rel": "/", "is_dir": 1, "size": 0,
                "mtime": os.stat(root).st_mtime, "ext": "", "children": 0}]
    stack = [(root, 0)]
    count = 0
    denied = []
    while stack:
        dpath, did = stack.pop()
        try:
            it = list(os.scandir(dpath))
        except (PermissionError, OSError):
            denied.append(dpath)
            continue
        for e in it:
            n = e.name
            if n in SKIP_NAMES or n.startswith("._"):
                continue
            try:
                is_dir = e.is_dir(follow_symlinks=False)
                if not is_dir and not e.is_file(follow_symlinks=False):
                    continue
                st = e.stat(follow_symlinks=False)
            except OSError:
                continue
            ext = "" if is_dir else (n.rsplit(".", 1)[-1].lower() if "." in n else "")
            rel = entries[did]["rel"].rstrip("/") + "/" + n
            tmp = len(entries)
            entries.append({"tmp": tmp, "parent": did, "name": n, "rel": rel, "is_dir": 1 if is_dir else 0,
                            "size": 0 if is_dir else st.st_size, "mtime": st.st_mtime, "ext": ext,
                            "children": 0, "abs": e.path})
            entries[did]["children"] += 1
            if is_dir:
                stack.append((e.path, tmp))
            count += 1
            if progress and count % 500 == 0:
                progress(phase="scan", done=count)

    # Mapgroottes optellen (kinderen hebben altijd een hoger nummer dan hun ouder).
    for e in reversed(entries):
        if e["parent"] is not None:
            entries[e["parent"]]["size"] += e["size"]

    if do_probe and has_ffprobe():
        vids = [e for e in entries if not e["is_dir"] and e["ext"] in VIDEO_EXT]
        done = [0]

        def work(e):
            e.update(probe(e["abs"]))
            done[0] += 1
            if progress and done[0] % 10 == 0:
                progress(phase="probe", done=done[0], total=len(vids))

        with ThreadPoolExecutor(4) as ex:
            list(ex.map(work, vids))
    entries[0]["denied"] = denied
    return entries


# ---------------------------------------------------------------- opslaan

def find_disk(con, info):
    row = con.execute("SELECT * FROM disks WHERE uuid=?", (info["uuid"],)).fetchone()
    if row:
        return "known", row
    row = con.execute("SELECT * FROM disks WHERE name=?", (info["name"],)).fetchone()
    if row:
        return "name_match", row
    return "new", None


def unique_name(con, name, skip=None):
    n, i = name, 2
    while con.execute("SELECT 1 FROM disks WHERE name=? AND id IS NOT ?", (n, skip)).fetchone():
        n = f"{name} ({i})"
        i += 1
    return n


def keep_name(con, row, new):
    """Naam voor een bekende schijf. Twee schijven met dezelfde naam heten in de catalogus
    'X' en 'X (2)': die '(2)' moet blijven staan, niet bij elke indexering verspringen."""
    old = row["name"]
    if not new or new == old:
        return old
    if old and old.startswith(new + " (") and old.endswith(")") and old[len(new) + 2:-1].isdigit():
        return old
    return unique_name(con, new, skip=row["id"])


def store(con, disk_id, disk_name, entries):
    with _db_lock:
        con.execute("DELETE FROM entries WHERE disk_id=?", (disk_id,))
        base = (con.execute("SELECT COALESCE(MAX(id),0) FROM entries").fetchone()[0]) + 1
        rows = []
        for e in entries:
            name = disk_name if e["tmp"] == 0 else e["name"]
            rows.append((base + e["tmp"], disk_id, None if e["parent"] is None else base + e["parent"],
                         name, name.lower(), e["rel"], e["is_dir"], e["size"], e["mtime"], e["ext"],
                         e["children"], e.get("duration"), e.get("width"), e.get("height"),
                         e.get("codec"), e.get("fps")))
        con.executemany("INSERT INTO entries(id,disk_id,parent_id,name,name_lc,path,is_dir,size,mtime,ext,child_count,duration,width,height,codec,fps) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", rows)
        files = sum(1 for e in entries if not e["is_dir"])
        con.execute("UPDATE disks SET root_id=?, file_count=?, total_size=? WHERE id=?",
                    (base, files, entries[0]["size"], disk_id))
        con.commit()


def ingest(con, info, user, decision, entries, mount_path=None):
    """Slaat een index op. info = volume_info(), entries = scan().

    decision: "same" (bestaande schijf met dezelfde naam) of "new"/None.
    """
    now = time.time()
    status, row = find_disk(con, info)
    if status == "known":
        disk_id = row["id"]
        name = keep_name(con, row, info["name"]) if info.get("is_mount", True) else row["name"]
    elif status == "name_match" and decision == "same":
        disk_id = row["id"]
        name = row["name"]
        con.execute("UPDATE disks SET uuid=? WHERE id=?", (info["uuid"], disk_id))
        con.execute("INSERT INTO events(ts,disk_id,user,kind,detail) VALUES (?,?,?,?,?)",
                    (now, disk_id, user, "herkend", "Nieuwe ID gekoppeld aan bestaande schijf"))
    else:
        name = unique_name(con, info["name"])
        cur = con.execute("INSERT INTO disks(uuid,name,first_seen) VALUES (?,?,?)", (info["uuid"], name, now))
        disk_id = cur.lastrowid
    con.execute("UPDATE disks SET name=?, fs=?, capacity=?, free=?, mount_path=? WHERE id=?",
                (name, info.get("fs"), info.get("capacity"), info.get("free"), mount_path, disk_id))
    store(con, disk_id, name, entries)
    files = sum(1 for e in entries if not e["is_dir"])
    after_index(con, disk_id)
    con.execute("UPDATE disks SET last_indexed=?, indexed_by=? WHERE id=?", (time.time(), user, disk_id))
    con.execute("INSERT INTO events(ts,disk_id,user,kind,detail) VALUES (?,?,?,?,?)",
                (time.time(), disk_id, user, "geïndexeerd", f"{files} bestanden"))
    con.commit()
    return {"ok": True, "disk_id": disk_id, "name": name, "files": files, "size": entries[0]["size"]}


def check(con, info):
    """Kijkt of een schijf al bekend is, voor de vraag 'Is dit dezelfde schijf?'."""
    status, row = find_disk(con, info)
    res = {"status": status}
    if row:
        res["candidate"] = {"id": row["id"], "name": row["name"], "capacity": row["capacity"],
                            "kind": row["kind"], "last_indexed": row["last_indexed"],
                            "indexed_by": row["indexed_by"]}
    return res


# Compacte vorm om entries over het netwerk te sturen.
FIELDS = ["tmp", "parent", "name", "rel", "is_dir", "size", "mtime", "ext", "children",
          "duration", "width", "height", "codec", "fps"]


def pack(entries):
    return [[e.get(f) for f in FIELDS] for e in entries]


def unpack(rows):
    return [dict(zip(FIELDS, r)) for r in rows]


def index_path(path, user="?", do_probe=False, decision=None, progress=None):
    """Lokaal indexeren (als de catalogus op dezelfde computer draait als de schijf)."""
    con = connect()
    info = volume_info(path)
    c = check(con, info)
    if c["status"] == "name_match" and decision is None:
        return {"needs_confirm": True, "name": info["name"], "candidate": c["candidate"], "capacity": info["capacity"]}
    entries = scan(path, progress=progress, do_probe=do_probe)
    if progress:
        progress(phase="save", done=len(entries))
    res = ingest(con, info, user, decision, entries, mount_path=os.path.abspath(path))
    denied = entries[0].get("denied", [])
    res["denied"] = len(denied)
    res["root_denied"] = os.path.abspath(path) in [os.path.abspath(d) for d in denied]
    return res



def store_stream(con, disk_id, disk_name, chunks, collect=None):
    """Zoals store(), maar leest de entries in stukken (spaart geheugen op de Pi).

    collect: dict dat gevuld wordt met {pad: (grootte, naam)} van alle bestanden.
    """
    with _db_lock:
        con.execute("DELETE FROM entries WHERE disk_id=?", (disk_id,))
        base = (con.execute("SELECT COALESCE(MAX(id),0) FROM entries").fetchone()[0]) + 1
        files, root_size = 0, 0
        for chunk in chunks:
            rows = []
            for r in chunk:
                e = dict(zip(FIELDS, r))
                name = disk_name if e["tmp"] == 0 else e["name"]
                if e["tmp"] == 0:
                    root_size = e["size"] or 0
                if not e["is_dir"]:
                    files += 1
                    if collect is not None:
                        collect[e["rel"]] = (e["size"], e["name"])
                rows.append((base + e["tmp"], disk_id, None if e["parent"] is None else base + e["parent"],
                             name, name.lower(), e["rel"], e["is_dir"], e["size"], e["mtime"], e["ext"],
                             e["children"], e.get("duration"), e.get("width"), e.get("height"),
                             e.get("codec"), e.get("fps")))
            con.executemany("INSERT INTO entries(id,disk_id,parent_id,name,name_lc,path,is_dir,size,mtime,ext,child_count,duration,width,height,codec,fps) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", rows)
        con.execute("UPDATE disks SET root_id=?, file_count=?, total_size=? WHERE id=?",
                    (base, files, root_size, disk_id))
        con.commit()
    return files, root_size


def register(con, info, user, decision, mount_path=None):
    """Zoekt of maakt de schijf. Geeft (disk_id, naam)."""
    now = time.time()
    status, row = find_disk(con, info)
    if status == "known":
        disk_id, name = row["id"], row["name"]
        new = keep_name(con, row, info.get("name"))
        if new != name:
            name = new
            con.execute("UPDATE disks SET name=? WHERE id=?", (name, disk_id))
    elif status == "name_match" and decision == "same":
        disk_id, name = row["id"], row["name"]
        con.execute("UPDATE disks SET uuid=? WHERE id=?", (info["uuid"], disk_id))
        con.execute("INSERT INTO events(ts,disk_id,user,kind,detail) VALUES (?,?,?,?,?)",
                    (now, disk_id, user, "herkend", "Nieuwe ID gekoppeld aan bestaande schijf"))
    else:
        name = unique_name(con, info["name"])
        cur = con.execute("INSERT INTO disks(uuid,name,first_seen) VALUES (?,?,?)", (info["uuid"], name, now))
        disk_id = cur.lastrowid
    con.execute("UPDATE disks SET fs=COALESCE(?,fs), capacity=COALESCE(?,capacity), free=COALESCE(?,free), "
                "kind=COALESCE(?,kind), mount_path=? WHERE id=?",
                (info.get("fs"), info.get("capacity"), info.get("free"), info.get("kind"), mount_path, disk_id))
    if info.get("folders") is not None:
        con.execute("UPDATE disks SET folders=? WHERE id=?", (json.dumps(info["folders"]), disk_id))
    con.commit()
    return disk_id, name


def finish(con, disk_id, user, files):
    con.execute("UPDATE disks SET last_indexed=?, indexed_by=? WHERE id=?", (time.time(), user, disk_id))
    con.execute("INSERT INTO events(ts,disk_id,user,kind,detail) VALUES (?,?,?,?,?)",
                (time.time(), disk_id, user, "geïndexeerd", f"{files} bestanden"))
    con.commit()


MAX_LIST = 5000


def old_files(con, disk_id):
    """Bestanden van de vorige indexering: {pad: (grootte, naam)}."""
    return {r[0]: (r[1], r[2]) for r in
            con.execute("SELECT path, size, name FROM entries WHERE disk_id=? AND is_dir=0", (disk_id,))}


def diff(con, disk_id, user, old, new, prev_ts):
    """Vergelijkt de vorige en de nieuwe index en bewaart de verschillen."""
    added = [p for p in new if p not in old]
    removed = [p for p in old if p not in new]
    changed = [p for p in new if p in old and new[p][0] != old[p][0]]

    # Verplaatst/hernoemd: verwijderd + nieuw met dezelfde naam en grootte
    by_key = {}
    for p in added:
        by_key.setdefault((new[p][1].lower(), new[p][0]), []).append(p)
    moved, really_removed = [], []
    for p in removed:
        lst = by_key.get((old[p][1].lower(), old[p][0]))
        if lst:
            moved.append((lst.pop(), p))
        else:
            really_removed.append(p)
    moved_new = {m[0] for m in moved}
    really_added = [p for p in added if p not in moved_new]

    # Staan verwijderde bestanden nog op een andere schijf?
    rem = []
    for p in sorted(really_removed):
        size, name = old[p]
        other = con.execute("SELECT 1 FROM entries WHERE name_lc=? AND size=? AND disk_id!=? AND is_dir=0 LIMIT 1",
                            (name.lower(), size, disk_id)).fetchone() if len(rem) < MAX_LIST else None
        rem.append((p, size, 1 if other else 0))

    now = time.time()
    with _db_lock:
        con.execute("DELETE FROM changes WHERE disk_id=?", (disk_id,))
        rows = [(disk_id, now, user, prev_ts, "nieuw", p, None, new[p][0], None) for p in sorted(really_added)[:MAX_LIST]]
        rows += [(disk_id, now, user, prev_ts, "verwijderd", p, None, sz, el) for p, sz, el in rem[:MAX_LIST]]
        rows += [(disk_id, now, user, prev_ts, "verplaatst", n, o, new[n][0], None) for n, o in sorted(moved)[:MAX_LIST]]
        rows += [(disk_id, now, user, prev_ts, "gewijzigd", p, None, new[p][0], None) for p in sorted(changed)[:MAX_LIST]]
        if not rows:
            rows = [(disk_id, now, user, prev_ts, "geen", None, None, None, None)]
        con.executemany("INSERT INTO changes(disk_id,ts,user,prev_ts,kind,path,old_path,size,elsewhere) "
                        "VALUES (?,?,?,?,?,?,?,?,?)", rows)
        con.commit()
    return {"nieuw": len(really_added), "verwijderd": len(really_removed), "verplaatst": len(moved),
            "gewijzigd": len(changed), "alleen_hier": sum(1 for r in rem if not r[2]), "prev_ts": prev_ts}


def get_changes(con, disk_id):
    rows = con.execute("SELECT * FROM changes WHERE disk_id=? ORDER BY kind, path", (disk_id,)).fetchall()
    if not rows:
        return None
    out = {"ts": rows[0]["ts"], "user": rows[0]["user"], "prev_ts": rows[0]["prev_ts"],
           "nieuw": [], "verwijderd": [], "verplaatst": [], "gewijzigd": []}
    for r in rows:
        if r["kind"] in out:
            out[r["kind"]].append({"path": r["path"], "old_path": r["old_path"], "size": r["size"],
                                   "elsewhere": r["elsewhere"]})
    return out



# ---------------------------------------------------------------- na het indexeren

import datetime
import re

PROJECT_RE = re.compile(r"^(\d{2})(\d{2})(\d{2})")
PROJECT_RE_ISO = re.compile(r"^((?:19|20)\d{2})-(\d{2})-(\d{2})")
PROJECT_RE_8 = re.compile(r"^((?:19|20)\d{2})(\d{2})(\d{2})(?!\d)")
DATE_START = re.compile(r"^(\d{6}|[12]\d{3}-\d{2}-\d{2})")     # zoals de GLOB's in scan_projects


def project_date(name):
    """Datum aan het begin van de naam -> 'yyyy-mm-dd', of None als het geen geldige datum is.

    Herkent yymmdd (260730_project), yyyymmdd (20260730_project) en yyyy-mm-dd (2026-07-30 project)."""
    for rx, century in ((PROJECT_RE_ISO, 0), (PROJECT_RE_8, 0), (PROJECT_RE, 2000)):
        m = rx.match(name)
        if not m:
            continue
        y, mm, dd = (int(x) for x in m.groups())
        try:
            return datetime.date(century + y, mm, dd).isoformat()
        except ValueError:
            continue
    return None


def number_rx(team):
    """Regex voor projectmappen met een projectnummer vooraan (bv. 26123_naam of P0042 naam), of None."""
    if (team or {}).get("proj_name") != "number":
        return None
    prefix = re.escape(team.get("num_prefix") or "")
    n = int(team.get("num_len") or 0)
    digits = r"\d{%d}" % n if n else r"\d{3,10}"
    return re.compile("^" + prefix + digits + r"(?!\d)", re.I)


def project_dater(con):
    """Functie naam -> projectdatum. Bij projectnummers is de naam geen datum: dan None
    (scan_projects neemt dan de datum van de map)."""
    team = get_team(con)
    nrx = number_rx(team)
    free_len = not int(team.get("num_len") or 0)
    def pd(name):
        d = project_date(name)
        if nrx and nrx.match(name) and not (free_len and d):
            return None
        return d
    return pd


# ---------------------------------------------------------------- teaminstellingen

TEAM_DEFAULTS = {
    "configured": False,
    "team_name": "",
    "date_format": "yymmdd",          # yymmdd, yyyymmdd of yyyy-mm-dd
    "sep": "_",                        # tussen datum en naam: "_", " " of " - "
    "templates": {
        "video": {"folders": ["00_RENDER", "01_PROJECT", "02_MEDIA", "03_MUSIC", "04_ASSETS"], "media": "02_MEDIA"},
        "foto": {"folders": ["00_FOTO_EXPORTS", "01_LR_CATALOG", "02_RAW_FOTOS"], "media": "02_RAW_FOTOS"},
    },
    "keep_years": 0,                   # 0 = geen standaard bewaartermijn
    "share_macs": False,               # Macs inlezen en voor iedereen tonen (alleen werken); uit = alleen live in de app
    "proj_name": "date",               # projectmap begint met een datum ("date") of met een projectnummer ("number")
    "num_prefix": "",                  # letters voor het nummer, bv. "P" in P0042 (mag leeg)
    "num_len": 0,                      # aantal cijfers van het nummer; 0 = vrij (3 tot 10)
    "accent": "",                      # hoofdkleur (huisstijl), bv. "#ff6a00"; leeg = standaard van Free Space
    "accent_text": "",                 # kleur van de letters op die kleur (knoppen); leeg = automatisch wit of zwart
    "bg": "",                          # achtergrondkleur; leeg = donker van Free Space (letters passen zich aan bij een lichte kleur)
}


def catalog_id(con):
    """Vaste naam van deze catalogus. Zo herkent de app haar terug, ook als Home Assistant een ander adres krijgt."""
    r = con.execute("SELECT value FROM catalog_meta WHERE key='id'").fetchone()
    if r:
        return r[0]
    import uuid
    try:
        with _db_lock:
            con.execute("INSERT OR IGNORE INTO catalog_meta(key, value) VALUES ('id', ?)", (uuid.uuid4().hex,))
            con.commit()
        return con.execute("SELECT value FROM catalog_meta WHERE key='id'").fetchone()[0]
    except sqlite3.Error:
        return ""          # alleen-lezen kopie zonder vaste naam


# ---------------------------------------------------------------- controlegetallen (in plaats van .mhl-bestanden)

def save_hashes(con, disk, items, algo="xxhash64be", by=""):
    """Na een gecontroleerde kopie: per bestand het controlegetal bewaren (schijf + pad)."""
    now = time.time()
    n = 0
    for it in items or []:
        path = "/" + (it.get("path") or "").strip("/")
        h = (it.get("hash") or "").strip().lower()
        if not h or path == "/":
            continue
        con.execute("INSERT OR REPLACE INTO file_hashes(disk, path, size, mtime, hash, algo, verified, by) VALUES (?,?,?,?,?,?,?,?)",
                    (disk, path, int(it.get("size") or 0), float(it.get("mtime") or 0), h, algo, float(it.get("verified") or now), by))
        n += 1
    con.commit()
    return n


def get_hash(con, disk, path):
    r = con.execute("SELECT * FROM file_hashes WHERE disk=? AND path=?", (disk, "/" + path.strip("/"))).fetchone()
    return dict(r) if r else None


def hashes_under(con, disk, path, limit=200000):
    p = "/" + path.strip("/")
    if p == "/":
        rows = con.execute("SELECT * FROM file_hashes WHERE disk=? ORDER BY path LIMIT ?", (disk, limit)).fetchall()
    else:
        lo, hi = _folder_range(p)
        rows = con.execute("SELECT * FROM file_hashes WHERE disk=? AND path>=? AND path<? ORDER BY path LIMIT ?",
                           (disk, lo, hi, limit)).fetchall()
    return [dict(r) for r in rows]


def mhl_xml(con, disk, path, tool="Free Space"):
    """Een MHL-rapport (versie 1.1, zoals Silverstack en ShotPut) voor alles wat onder deze map gecontroleerd is."""
    import datetime as _dt
    from xml.sax.saxutils import escape
    rows = hashes_under(con, disk, path)
    if not rows:
        return None, 0
    iso = lambda t: _dt.datetime.utcfromtimestamp(t or 0).strftime("%Y-%m-%dT%H:%M:%SZ")
    base = "/" + path.strip("/")
    cut = 1 if base == "/" else len(base) + 1
    first = min(r["verified"] or 0 for r in rows)
    last = max(r["verified"] or 0 for r in rows)
    x = ['<?xml version="1.0" encoding="UTF-8"?>', '<hashlist version="1.1">', '  <creatorinfo>',
         f'    <name>{escape(rows[-1]["by"] or "")}</name>', f'    <tool>{escape(tool)}</tool>',
         f'    <startdate>{iso(first)}</startdate>', f'    <finishdate>{iso(last)}</finishdate>', '  </creatorinfo>']
    for r in rows:
        x += ['  <hash>', f'    <file>{escape(r["path"][cut:])}</file>', f'    <size>{r["size"]}</size>',
              f'    <lastmodificationdate>{iso(r["mtime"])}</lastmodificationdate>',
              f'    <{r["algo"] or "xxhash64be"}>{escape(r["hash"])}</{r["algo"] or "xxhash64be"}>',
              f'    <hashdate>{iso(r["verified"])}</hashdate>', '  </hash>']
    x.append('</hashlist>')
    return "\n".join(x) + "\n", len(rows)


def get_team(con):
    """Instellingen die voor iedereen in deze catalogus gelden (projectnamen, mapstructuur, bewaartermijn)."""
    out = json.loads(json.dumps(TEAM_DEFAULTS))
    meta = {}
    for r in con.execute("SELECT key, value, updated, by FROM team_settings"):
        try:
            out[r["key"]] = json.loads(r["value"])
        except ValueError:
            continue
        meta[r["key"]] = {"updated": r["updated"], "by": r["by"]}
    out["_meta"] = meta
    if not out.get("configured"):
        # een catalogus die al schijven heeft is in gebruik: nooit het welkomstscherm tonen
        try:
            if con.execute("SELECT 1 FROM disks LIMIT 1").fetchone():
                out["configured"] = True
        except sqlite3.Error:
            pass
    return out


def macs_allowed(con):
    """Mogen Macs in deze catalogus ingelezen worden? (instelling "Macs inlezen en overal tonen")"""
    return bool(get_team(con).get("share_macs"))


def set_team(con, settings, by=""):
    allowed = set(TEAM_DEFAULTS)
    now = time.time()
    before = {k: get_team(con).get(k) for k in ("proj_name", "num_prefix", "num_len")}
    with _db_lock:
        for k, v in (settings or {}).items():
            if k not in allowed:
                continue
            if k == "date_format" and v not in ("yymmdd", "yyyymmdd", "yyyy-mm-dd"):
                continue
            if k == "sep" and v not in ("_", " ", " - ", "-"):
                continue
            if k == "share_macs":
                v = bool(v)
            if k == "keep_years":
                v = max(0, min(50, int(v or 0)))
            if k == "proj_name" and v not in ("date", "number"):
                continue
            if k in ("accent", "accent_text", "bg"):
                v = str(v or "").strip()
                if v and not re.fullmatch(r"#[0-9a-fA-F]{6}", v):
                    continue
            if k == "num_prefix":
                v = re.sub(r"[^A-Za-z]", "", str(v or ""))[:6]
            if k == "num_len":
                try:
                    v = max(0, min(10, int(v or 0)))
                except (TypeError, ValueError):
                    continue
            con.execute("INSERT OR REPLACE INTO team_settings(key, value, updated, by) VALUES (?,?,?,?)",
                        (k, json.dumps(v), now, (by or "")[:80]))
        con.commit()
    after = get_team(con)
    if any(after.get(k) != v for k, v in before.items()):
        # andere projectnamen: alle schijven opnieuw nakijken (stil: geen "gezien"/"weg" in de tijdlijn)
        for d in con.execute("SELECT id FROM disks").fetchall():
            scan_projects(con, d["id"], quiet=True)
    return after


def aggregate(con, disk_id, backup=False):
    """Telt per map het aantal bestanden, en hoeveel daarvan elders staan.

    backup: False (HDD), 'ssd' (kijk of het op een HDD staat) of 'intern' (op een HDD, en op een SSD of HDD).
    True geldt als 'ssd'.
    """
    mode = "ssd" if backup is True else (backup or None)
    if mode in ("ssd", "intern"):
        con.execute(
            "UPDATE entries SET backed_files = CASE WHEN EXISTS ("
            " SELECT 1 FROM entries o JOIN disks d ON d.id=o.disk_id"
            " WHERE o.name_lc=entries.name_lc AND o.size=entries.size AND o.is_dir=0 AND d.kind='hdd'"
            " AND o.disk_id!=entries.disk_id) THEN 1 ELSE 0 END WHERE disk_id=? AND is_dir=0", (disk_id,))
    else:
        con.execute("UPDATE entries SET backed_files=0 WHERE disk_id=? AND is_dir=0", (disk_id,))
    if mode == "intern":
        con.execute(
            "UPDATE entries SET elsewhere_files = CASE WHEN backed_files=1 OR EXISTS ("
            " SELECT 1 FROM entries o JOIN disks d ON d.id=o.disk_id"
            " WHERE o.name_lc=entries.name_lc AND o.size=entries.size AND o.is_dir=0 AND d.kind='ssd'"
            " AND o.disk_id!=entries.disk_id) THEN 1 ELSE 0 END WHERE disk_id=? AND is_dir=0", (disk_id,))
    else:
        con.execute("UPDATE entries SET elsewhere_files=backed_files WHERE disk_id=? AND is_dir=0", (disk_id,))
    con.execute("UPDATE entries SET backed_size = CASE WHEN backed_files=1 THEN size ELSE 0 END, "
                "elsewhere_size = CASE WHEN elsewhere_files=1 THEN size ELSE 0 END, desc_files=1 "
                "WHERE disk_id=? AND is_dir=0", (disk_id,))
    acc = {}
    cur = con.execute("SELECT id, parent_id, is_dir, backed_files, backed_size, elsewhere_files, elsewhere_size "
                      "FROM entries WHERE disk_id=? ORDER BY id DESC", (disk_id,))
    while True:
        rows = cur.fetchmany(20000)
        if not rows:
            break
        for r in rows:
            if r["is_dir"]:
                v = acc.get(r["id"], (0, 0, 0, 0, 0))
            else:
                v = (1, r["backed_files"] or 0, r["backed_size"] or 0, r["elsewhere_files"] or 0, r["elsewhere_size"] or 0)
            if r["parent_id"] is not None:
                a2 = acc.get(r["parent_id"], (0, 0, 0, 0, 0))
                acc[r["parent_id"]] = tuple(x + y for x, y in zip(a2, v))
    con.execute("UPDATE entries SET desc_files=0, backed_files=0, backed_size=0, elsewhere_files=0, elsewhere_size=0 "
                "WHERE disk_id=? AND is_dir=1", (disk_id,))
    con.executemany("UPDATE entries SET desc_files=?, backed_files=?, backed_size=?, elsewhere_files=?, elsewhere_size=? "
                    "WHERE id=?", [(v[0], v[1], v[2], v[3], v[4], k) for k, v in acc.items()])


def refresh_backups(con):
    """Back-upstatus van alle SSD's opnieuw berekenen (na elke indexering of type-wijziging)."""
    for r in con.execute("SELECT id, kind FROM disks").fetchall():
        if r["kind"] in ("ssd", "intern"):
            aggregate(con, r["id"], backup=r["kind"])
    con.commit()


def scan_projects(con, disk_id, ts=None, quiet=False):
    """Zoekt projectmappen (naam begint met een datum, of met een projectnummer als het team
    dat zo instelde) en werkt de tijdlijn bij. quiet: na een andere instelling, niets in de tijdlijn."""
    ts = ts or time.time()
    disk = con.execute("SELECT name FROM disks WHERE id=?", (disk_id,)).fetchone()
    disk_name = disk["name"] if disk else "?"
    team = get_team(con)
    nrx = number_rx(team)
    pd = project_dater(con)
    globs = ["[0-9][0-9][0-9][0-9][0-9][0-9]*", "[12][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]*"]
    if nrx:
        pre = "".join(f"[{c.upper()}{c.lower()}]" for c in (team.get("num_prefix") or ""))
        globs.append(pre + "[0-9][0-9][0-9]*")
    rows = con.execute("SELECT name, path, size, desc_files, mtime FROM entries WHERE disk_id=? AND is_dir=1 "
                       "AND parent_id IS NOT NULL AND (" + " OR ".join("name GLOB ?" for _ in globs) + ") "
                       "ORDER BY length(path)", (disk_id, *globs)).fetchall()
    def pdate(r):
        # projectnummer: geen datum in de naam, dan de datum van de map zelf
        d = pd(r["name"])
        if d is None and nrx and nrx.match(r["name"]) and r["mtime"]:
            d = datetime.date.fromtimestamp(r["mtime"]).isoformat()
        return d

    found, kept = {}, []
    for r in rows:
        if not (DATE_START.match(r["name"]) or (nrx and nrx.match(r["name"]))):
            continue                      # begint met cijfers, maar niet zoals een project
        if any(r["path"].startswith(k + "/") for k in kept):
            continue                      # submap van een project: niet apart volgen
        kept.append(r["path"])
        key = r["name"].lower()
        if key in found:                  # zelfde projectnaam twee keer op één schijf: grootste houden
            if (r["size"] or 0) <= (found[key]["size"] or 0):
                continue
        found[key] = dict(r)

    existing = {r["name_lc"]: r for r in con.execute("SELECT * FROM projects WHERE disk_id=?", (disk_id,))}
    for key, r in found.items():
        old = existing.get(key)
        if old is None:
            con.execute("INSERT INTO projects(name,name_lc,pdate,disk_id,path,present,first_seen,last_seen,size,files)"
                        " VALUES (?,?,?,?,?,1,?,?,?,?)",
                        (r["name"], key, pdate(r), disk_id, r["path"], ts, ts, r["size"], r["desc_files"]))
            if not quiet:
                con.execute("INSERT INTO project_events(name_lc,disk_id,disk_name,ts,kind,size) VALUES (?,?,?,?,?,?)",
                            (key, disk_id, disk_name, ts, "gezien", r["size"]))
        else:
            if not old["present"] and not quiet:
                con.execute("INSERT INTO project_events(name_lc,disk_id,disk_name,ts,kind,size) VALUES (?,?,?,?,?,?)",
                            (key, disk_id, disk_name, ts, "terug", r["size"]))
            con.execute("UPDATE projects SET name=?, pdate=?, path=?, present=1, last_seen=?, gone_at=NULL, size=?, files=? "
                        "WHERE id=?", (r["name"], pdate(r), r["path"], ts, r["size"], r["desc_files"], old["id"]))
    for key, old in existing.items():
        if key not in found and quiet:
            # door een andere instelling geen project meer: weghalen, niet als "weg" tonen
            con.execute("DELETE FROM projects WHERE id=?", (old["id"],))
        elif key not in found and old["present"]:
            con.execute("UPDATE projects SET present=0, gone_at=? WHERE id=?", (ts, old["id"]))
            con.execute("INSERT INTO project_events(name_lc,disk_id,disk_name,ts,kind,size) VALUES (?,?,?,?,?,?)",
                        (key, disk_id, disk_name, ts, "weg", old["size"]))
    con.commit()


def after_index(con, disk_id):
    kind = con.execute("SELECT kind FROM disks WHERE id=?", (disk_id,)).fetchone()["kind"]
    aggregate(con, disk_id, backup=kind if kind in ("ssd", "intern") else False)
    refresh_backups(con)          # een nieuwe HDD/SSD kan de status van andere schijven veranderen
    scan_projects(con, disk_id)
    compute_dubbel(con)


SCHEMA_VERSION = "0.12.1"  # 0.12.2: geen schemawijziging

# Pakketten die macOS als één bestand toont (zelfde lijst als in de webpagina)
BUNDLE_EXT = ("fcpbundle app photoslibrary imovielibrary lrlibrary lrdata bundle framework plugin pkg mpkg rtfd "
              "pages numbers key xcodeproj xcworkspace tvlibrary musiclibrary aplibrary dvdmedia rdc band logicx "
              "motn moef moti fcarch prproj-bundle photolibrary migratedphotolibrary sparsebundle kext qlgenerator "
              "prefpane saver mdimporter").split()


def upgrade(con):
    """Bij de start: lichte controles. Geeft True terug als er op de achtergrond alles herberekend moet worden."""
    for d in con.execute("SELECT id, root_id, last_indexed FROM disks").fetchall():
        if not con.execute("SELECT 1 FROM projects WHERE disk_id=? LIMIT 1", (d["id"],)).fetchone():
            scan_projects(con, d["id"], ts=d["last_indexed"])
    # projectdatums (opnieuw) berekenen, bv. na een wijziging van het datumformaat
    pd, numbers = project_dater(con), number_rx(get_team(con)) is not None
    for p in con.execute("SELECT id, name, pdate FROM projects").fetchall():
        d = pd(p["name"])
        if d is None and p["pdate"] and numbers:
            continue                      # projectnummer: datum van de map blijft staan
        if d != p["pdate"]:
            con.execute("UPDATE projects SET pdate=? WHERE id=?", (d, p["id"]))
    con.execute("DELETE FROM changed_keys WHERE disk_id NOT IN (SELECT id FROM disks)")
    stage_cleanup(con)
    r = con.execute("SELECT v FROM cache WHERE k='schema'").fetchone()
    con.commit()
    return not r or r["v"] != SCHEMA_VERSION


def mark_upgraded(con):
    con.execute("INSERT OR REPLACE INTO cache(k, v, ts) VALUES ('schema', ?, ?)", (SCHEMA_VERSION, time.time()))
    con.commit()


def set_disk(con, disk_id, capacity=None, kind=None, folders=None):
    if capacity is not None:
        con.execute("UPDATE disks SET capacity=? WHERE id=?", (capacity or None, disk_id))
    if folders is not None:
        con.execute("UPDATE disks SET folders=? WHERE id=?", (json.dumps(folders), disk_id))
    if kind is not None:
        con.execute("UPDATE disks SET kind=? WHERE id=?", (kind or None, disk_id))
        # wie er geraakt kan worden: alle bestanden van deze schijf als 'gewijzigd' markeren
        con.execute("DELETE FROM changed_keys WHERE disk_id=?", (disk_id,))
        con.execute("INSERT INTO changed_keys SELECT ?, name_lc, size FROM entries WHERE disk_id=? AND is_dir=0",
                    (disk_id, disk_id))
    con.commit()



# ---------------------------------------------------------------- tabblad Dubbel (per project)

def _folder_range(path):
    """Alle paden binnen een map: path/... (bruikbaar met de index op (disk_id, path))."""
    return path + "/", path + "0"          # '0' komt net na '/' in de tekentabel


def compare_copy(con, src_disk, src_path, targets, list_missing=False, limit=2000):
    """Hoeveel bestanden van één projectmap staan ook in (een van) de doelmappen? (naam + grootte)"""
    lo, hi = _folder_range(src_path)
    cond, args = [], []
    for d, p in targets:
        tlo, thi = _folder_range(p)
        cond.append("(o.disk_id=? AND o.path>=? AND o.path<?)")
        args += [d, tlo, thi]
    exists = ("EXISTS (SELECT 1 FROM entries o WHERE o.name_lc=e.name_lc AND o.size=e.size AND o.is_dir=0 AND ("
              + " OR ".join(cond) + "))") if cond else "0"
    base = "FROM entries e WHERE e.disk_id=? AND e.path>=? AND e.path<? AND e.is_dir=0"
    if list_missing:
        rows = con.execute(f"SELECT e.id, e.path, e.size {base} AND NOT {exists} ORDER BY e.path LIMIT ?",
                           [src_disk, lo, hi] + args + [limit]).fetchall()
        tot = con.execute(f"SELECT COUNT(*), COALESCE(SUM(e.size),0) {base} AND NOT {exists}",
                          [src_disk, lo, hi] + args).fetchone()
        return {"count": tot[0], "size": tot[1], "rows": [dict(r) for r in rows]}
    r = con.execute(f"SELECT COUNT(*), COALESCE(SUM(CASE WHEN {exists} THEN 1 ELSE 0 END),0), "
                    f"COALESCE(SUM(CASE WHEN {exists} THEN 0 ELSE e.size END),0) {base}",
                    args + args + [src_disk, lo, hi]).fetchone()
    return {"total": r[0], "found": r[1], "missing_size": r[2]}


def _targets_for(copy, copies):
    """Waarmee vergelijken we een kopie? SSD/Intern -> met de HDD's; HDD -> met de andere HDD's."""
    hdd = [c for c in copies if c["kind"] == "hdd" and c is not copy]
    if copy["kind"] != "hdd":
        return hdd
    return hdd


def compute_dubbel(con):
    rows = con.execute(
        "SELECT p.name_lc, p.name, p.pdate, p.disk_id, p.path, p.size, p.files, d.name AS disk_name, d.kind AS kind "
        "FROM projects p JOIN disks d ON d.id=p.disk_id WHERE p.present=1").fetchall()
    groups = {}
    for r in rows:
        groups.setdefault(r["name_lc"], []).append(dict(r))
    order = {"ssd": 0, "intern": 1, "hdd": 2}
    items, single = [], []
    for key, copies in groups.items():
        copies.sort(key=lambda c: (order.get(c["kind"], 3), c["disk_name"].lower()))
        for c in copies:
            e = con.execute("SELECT id FROM entries WHERE disk_id=? AND path=? AND is_dir=1",
                            (c["disk_id"], c["path"])).fetchone()
            c["entry_id"] = e["id"] if e else None
        has_hdd = any(c["kind"] == "hdd" for c in copies)
        if len(copies) == 1:
            if copies[0]["kind"] in ("ssd", "intern"):
                single.append({"name": copies[0]["name"], "name_lc": key, "pdate": copies[0]["pdate"], "copies": copies})
            continue
        checks = []
        for c in copies:
            tg = _targets_for(c, copies)
            if not tg:
                continue
            if c["kind"] == "hdd" and any(x["kind"] != "hdd" for x in copies):
                continue                   # HDD-kopie zelf hoeft niet gecontroleerd als er een SSD-bron is
            r = compare_copy(con, c["disk_id"], c["path"], [(t["disk_id"], t["path"]) for t in tg])
            c["check"] = r
            checks.append(r)
        if not has_hdd:
            status = "nohdd"
        elif all(ch["found"] >= ch["total"] for ch in checks):
            status = "ok"
        else:
            status = "diff"
        items.append({"name": copies[0]["name"], "name_lc": key, "pdate": copies[0]["pdate"],
                      "copies": copies, "status": status})
    sk = lambda x: (x["pdate"] or "", x["name"].lower())
    items.sort(key=sk, reverse=True)
    single.sort(key=sk, reverse=True)
    data = json.dumps({"items": items, "single": single, "ts": time.time()})
    con.execute("INSERT OR REPLACE INTO cache(k, v, ts) VALUES ('dubbel', ?, ?)", (data, time.time()))
    con.commit()


def get_dubbel(con):
    r = con.execute("SELECT v FROM cache WHERE k='dubbel'").fetchone()
    if not r:
        compute_dubbel(con)
        r = con.execute("SELECT v FROM cache WHERE k='dubbel'").fetchone()
    return json.loads(r["v"])


def dubbel_missing(con, name_lc, disk_id):
    copies = [dict(r) for r in con.execute(
        "SELECT p.disk_id, p.path, d.kind FROM projects p JOIN disks d ON d.id=p.disk_id "
        "WHERE p.name_lc=? AND p.present=1", (name_lc,))]
    src = next((c for c in copies if c["disk_id"] == disk_id), None)
    if not src:
        return {"count": 0, "size": 0, "rows": []}
    tg = [c for c in copies if c["kind"] == "hdd" and c is not src]
    return compare_copy(con, src["disk_id"], src["path"], [(t["disk_id"], t["path"]) for t in tg], list_missing=True)


# ---------------------------------------------------------------- lijsten om plaats vrij te maken

def file_list(con, disk_id, mode, sort="path", limit=3000):
    """mode: 'backed' (staat op een HDD), 'elsewhere' (op een HDD of SSD), 'notbacked' (nog niet op een HDD)."""
    where = {"backed": "backed_files=1", "elsewhere": "elsewhere_files=1", "notbacked": "backed_files=0"}[mode]
    order = "size DESC" if sort == "size" else "path"
    tot = con.execute(f"SELECT COUNT(*), COALESCE(SUM(size),0) FROM entries WHERE disk_id=? AND is_dir=0 AND {where}",
                      (disk_id,)).fetchone()
    rows = con.execute(f"SELECT id, path, size, name_lc FROM entries WHERE disk_id=? AND is_dir=0 AND {where} "
                       f"ORDER BY {order} LIMIT ?", (disk_id, limit)).fetchall()
    out = []
    for r in rows:
        d = {"id": r["id"], "path": r["path"], "size": r["size"]}
        if mode != "notbacked" or True:
            w = con.execute("SELECT DISTINCT d.name, d.kind FROM entries o JOIN disks d ON d.id=o.disk_id "
                            "WHERE o.name_lc=? AND o.size=? AND o.disk_id!=? AND o.is_dir=0 AND d.kind IN ('hdd','ssd') "
                            "ORDER BY d.kind='ssd', d.name LIMIT 3", (r["name_lc"], r["size"], disk_id)).fetchall()
            d["where"] = [{"name": x["name"], "kind": x["kind"]} for x in w]
        out.append(d)
    return {"count": tot[0], "size": tot[1], "rows": out}



# ---------------------------------------------------------------- versie 0.12.1: inlezen via staging (zuinig met geheugen)

def stage_insert(con, token, rows):
    """Een stuk entries (in de compacte vorm van pack()) in de staging-tabel zetten."""
    data = []
    for r in rows:
        e = dict(zip(FIELDS, r))
        nm = e.get("name") or ""
        data.append((token, e["tmp"], e["parent"], nm, nm.lower(), e["rel"], e["is_dir"], e["size"] or 0,
                     e["mtime"], e.get("ext") or "", e.get("children") or 0, e.get("duration"), e.get("width"),
                     e.get("height"), e.get("codec"), e.get("fps")))
    with _db_lock:
        con.executemany("INSERT INTO stage VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", data)
        con.commit()


def stage_cleanup(con, max_age=86400):
    old = [r[0] for r in con.execute("SELECT token FROM stage_meta WHERE ts<?", (time.time() - max_age,))]
    for t in old:
        con.execute("DELETE FROM stage WHERE token=?", (t,))
        con.execute("DELETE FROM stage_meta WHERE token=?", (t,))
    con.commit()


def _diff_sql(con, disk_id, user, prev_ts, old_where, old_args, new_prefix, token, append=False):
    """Vergelijkt oude en nieuwe bestanden volledig in SQLite (geen grote lijsten in het geheugen).

    old_where/old_args: welke bestaande entries (van disk_id) vergeleken worden.
    new_prefix: wordt vóór het rel-pad van de staging gezet ('' bij een volledige schijf).
    """
    c = con
    c.execute("DROP TABLE IF EXISTS temp.d_old")
    c.execute("DROP TABLE IF EXISTS temp.d_new")
    c.execute("CREATE TEMP TABLE d_old(path TEXT PRIMARY KEY, size INTEGER, name_lc TEXT)")
    c.execute("CREATE TEMP TABLE d_new(path TEXT PRIMARY KEY, size INTEGER, name_lc TEXT)")
    c.execute(f"INSERT OR IGNORE INTO d_old SELECT path, size, name_lc FROM entries WHERE disk_id=? AND is_dir=0 {old_where}",
              [disk_id] + old_args)
    c.execute("INSERT OR IGNORE INTO d_new SELECT ? || rel, size, name_lc FROM stage WHERE token=? AND is_dir=0",
              (new_prefix, token))
    c.execute("CREATE INDEX temp.ix_dold ON d_old(name_lc, size)")
    c.execute("CREATE INDEX temp.ix_dnew ON d_new(name_lc, size)")
    for t in ("d_add", "d_rem", "d_mov"):
        c.execute(f"DROP TABLE IF EXISTS temp.{t}")
    c.execute("CREATE TEMP TABLE d_add AS SELECT n.* FROM d_new n LEFT JOIN d_old o ON o.path=n.path WHERE o.path IS NULL")
    c.execute("CREATE TEMP TABLE d_rem AS SELECT o.* FROM d_old o LEFT JOIN d_new n ON n.path=o.path WHERE n.path IS NULL")
    c.execute("CREATE INDEX temp.ix_dadd ON d_add(name_lc, size)")
    # Bestanden die nu in een pakket zitten (bv. Previews.lrdata, Start.app) zijn niet echt weg:
    # het pakket telt sinds 0.12.1 als één item. Niet als "verwijderd" melden.
    like = " OR ".join("name_lc LIKE ?" for _ in BUNDLE_EXT)
    c.execute("DROP TABLE IF EXISTS temp.d_bnd")
    c.execute(f"CREATE TEMP TABLE d_bnd AS SELECT path FROM d_add WHERE {like}", ["%." + e for e in BUNDLE_EXT])
    c.execute("CREATE INDEX temp.ix_dbnd ON d_bnd(path)")
    c.execute("DROP TABLE IF EXISTS temp.d_inb")
    c.execute("CREATE TEMP TABLE d_inb AS SELECT r.* FROM d_rem r WHERE EXISTS (SELECT 1 FROM d_bnd b "
              "WHERE b.path = substr(r.path, 1, length(b.path)) AND substr(r.path, length(b.path)+1, 1) = '/')")
    if c.execute("SELECT COUNT(*) FROM d_bnd").fetchone()[0]:
        c.execute("DELETE FROM d_rem WHERE path IN (SELECT path FROM d_inb)")
    # verplaatst: verdwenen + nieuw met dezelfde naam en grootte (elk oud pad maar één keer)
    c.execute("CREATE TEMP TABLE d_mov AS SELECT MIN(a.path) AS new_path, r.path AS old_path, r.size AS size "
              "FROM d_rem r JOIN d_add a ON a.name_lc=r.name_lc AND a.size=r.size GROUP BY r.path")
    c.execute("DELETE FROM d_mov WHERE rowid NOT IN (SELECT MIN(rowid) FROM d_mov GROUP BY new_path)")
    n_add = c.execute("SELECT COUNT(*) FROM d_add WHERE path NOT IN (SELECT new_path FROM d_mov)").fetchone()[0]
    n_rem = c.execute("SELECT COUNT(*) FROM d_rem WHERE path NOT IN (SELECT old_path FROM d_mov)").fetchone()[0]
    n_mov = c.execute("SELECT COUNT(*) FROM d_mov").fetchone()[0]
    n_chg = c.execute("SELECT COUNT(*) FROM d_new n JOIN d_old o ON o.path=n.path WHERE o.size!=n.size").fetchone()[0]
    only_here = c.execute(
        "SELECT COUNT(*) FROM d_rem r WHERE r.path NOT IN (SELECT old_path FROM d_mov) AND NOT EXISTS ("
        " SELECT 1 FROM entries o WHERE o.name_lc=r.name_lc AND o.size=r.size AND o.disk_id!=? AND o.is_dir=0)",
        (disk_id,)).fetchone()[0]
    now = time.time()
    with _db_lock:
        if not append:
            c.execute("DELETE FROM changes WHERE disk_id=?", (disk_id,))
        c.execute("INSERT INTO changes(disk_id,ts,user,prev_ts,kind,path,old_path,size,elsewhere) "
                  "SELECT ?,?,?,?,'nieuw',path,NULL,size,NULL FROM d_add WHERE path NOT IN (SELECT new_path FROM d_mov) "
                  "ORDER BY path LIMIT ?", (disk_id, now, user, prev_ts, MAX_LIST))
        c.execute("INSERT INTO changes(disk_id,ts,user,prev_ts,kind,path,old_path,size,elsewhere) "
                  "SELECT ?,?,?,?,'verwijderd',r.path,NULL,r.size, EXISTS(SELECT 1 FROM entries o WHERE o.name_lc=r.name_lc "
                  "AND o.size=r.size AND o.disk_id!=? AND o.is_dir=0) FROM d_rem r "
                  "WHERE r.path NOT IN (SELECT old_path FROM d_mov) ORDER BY r.path LIMIT ?",
                  (disk_id, now, user, prev_ts, disk_id, MAX_LIST))
        c.execute("INSERT INTO changes(disk_id,ts,user,prev_ts,kind,path,old_path,size,elsewhere) "
                  "SELECT ?,?,?,?,'verplaatst',new_path,old_path,size,NULL FROM d_mov ORDER BY new_path LIMIT ?",
                  (disk_id, now, user, prev_ts, MAX_LIST))
        c.execute("INSERT INTO changes(disk_id,ts,user,prev_ts,kind,path,old_path,size,elsewhere) "
                  "SELECT ?,?,?,?,'gewijzigd',n.path,NULL,n.size,NULL FROM d_new n JOIN d_old o ON o.path=n.path "
                  "WHERE o.size!=n.size ORDER BY n.path LIMIT ?", (disk_id, now, user, prev_ts, MAX_LIST))
        if not (n_add or n_rem or n_mov or n_chg):
            c.execute("INSERT INTO changes(disk_id,ts,user,prev_ts,kind) VALUES (?,?,?,?,'geen')", (disk_id, now, user, prev_ts))
        # sleutels die de back-upstatus van andere schijven kunnen beïnvloeden
        c.execute("INSERT INTO changed_keys SELECT ?, name_lc, size FROM d_inb", (disk_id,))
        c.execute("INSERT INTO changed_keys SELECT ?, name_lc, size FROM d_add UNION SELECT ?, name_lc, size FROM d_rem",
                  (disk_id, disk_id))
        c.commit()
    for t in ("d_old", "d_new", "d_add", "d_rem", "d_mov", "d_bnd", "d_inb"):
        c.execute(f"DROP TABLE IF EXISTS temp.{t}")
    return {"nieuw": n_add, "verwijderd": n_rem, "verplaatst": n_mov, "gewijzigd": n_chg,
            "alleen_hier": only_here, "prev_ts": prev_ts}


def _merge_stage(con, disk_id, token, name):
    """Opnieuw indexeren: alleen wat veranderd is aanpassen (veel sneller dan alles wissen en
    opnieuw schrijven, en mappen houden hun nummer zodat open vensters blijven werken)."""
    c = con
    c.execute("DROP TABLE IF EXISTS temp.s_map")
    c.execute("CREATE TEMP TABLE s_map(tmp INTEGER PRIMARY KEY, id INTEGER, isnew INTEGER)")
    c.execute("INSERT INTO s_map SELECT s.tmp, e.id, e.id IS NULL FROM stage s LEFT JOIN entries e "
              "ON e.disk_id=? AND e.path=s.rel AND e.is_dir=s.is_dir WHERE s.token=?", (disk_id, token))
    c.execute("CREATE INDEX temp.ix_smap_id ON s_map(id)")
    # verdwenen (of van map naar bestand veranderd)
    c.execute("DELETE FROM entries WHERE disk_id=? AND id NOT IN (SELECT id FROM s_map WHERE id IS NOT NULL)",
              (disk_id,))
    base = c.execute("SELECT COALESCE(MAX(id),0)+1 FROM entries").fetchone()[0]
    c.execute("UPDATE s_map SET id=?+tmp WHERE id IS NULL", (base,))
    # bestaande rijen: alleen bijwerken als er iets anders is
    c.execute(
        "UPDATE entries SET parent_id=x.pid, size=x.size, mtime=x.mtime, ext=x.ext, child_count=x.children, "
        "duration=x.duration, width=x.width, height=x.height, codec=x.codec, fps=x.fps "
        "FROM (SELECT m.id AS id, pm.id AS pid, s.size, s.mtime, s.ext, s.children, s.duration, s.width, s.height, "
        "      s.codec, s.fps FROM stage s JOIN s_map m ON m.tmp=s.tmp AND m.isnew=0 "
        "      LEFT JOIN s_map pm ON pm.tmp=s.parent WHERE s.token=?) AS x "
        "WHERE entries.id=x.id AND (entries.parent_id IS NOT x.pid OR entries.size IS NOT x.size "
        " OR entries.mtime IS NOT x.mtime OR entries.child_count IS NOT x.children OR entries.ext IS NOT x.ext "
        " OR entries.duration IS NOT x.duration OR entries.width IS NOT x.width OR entries.codec IS NOT x.codec)",
        (token,))
    # nieuwe rijen
    c.execute(
        "INSERT INTO entries(id,disk_id,parent_id,name,name_lc,path,is_dir,size,mtime,ext,child_count,"
        "duration,width,height,codec,fps) SELECT m.id, ?, pm.id, "
        "CASE WHEN s.tmp=0 THEN ? ELSE s.name END, CASE WHEN s.tmp=0 THEN ? ELSE s.name_lc END, s.rel, s.is_dir, "
        "s.size, s.mtime, s.ext, s.children, s.duration, s.width, s.height, s.codec, s.fps "
        "FROM stage s JOIN s_map m ON m.tmp=s.tmp AND m.isnew=1 LEFT JOIN s_map pm ON pm.tmp=s.parent "
        "WHERE s.token=? ORDER BY s.tmp", (disk_id, name, name.lower(), token))
    c.execute("UPDATE entries SET name=?, name_lc=? WHERE id=(SELECT id FROM s_map WHERE tmp=0) AND name IS NOT ?",
              (name, name.lower(), name))
    root_id = c.execute("SELECT id FROM s_map WHERE tmp=0").fetchone()[0]
    c.execute("DROP TABLE IF EXISTS temp.s_map")
    return root_id


def ingest_stage(con, token, meta):
    """Volledige schijf: de nieuwe lijst uit de staging-tabel in de catalogus zetten."""
    info, user = meta["info"], meta.get("user") or "?"
    disk_id, name = register(con, info, user, meta.get("decision"))
    prev = con.execute("SELECT last_indexed FROM disks WHERE id=?", (disk_id,)).fetchone()
    had = bool(prev["last_indexed"])
    files = con.execute("SELECT COUNT(*) FROM stage WHERE token=? AND is_dir=0", (token,)).fetchone()[0]
    root = con.execute("SELECT size FROM stage WHERE token=? AND tmp=0", (token,)).fetchone()
    root_size = root[0] if root else 0
    summary = _diff_sql(con, disk_id, user, prev["last_indexed"], "", [], "", token) if had else None
    with _db_lock:
        if not had:
            con.execute("INSERT INTO changed_keys SELECT ?, name_lc, size FROM stage WHERE token=? AND is_dir=0",
                        (disk_id, token))
        if had:
            root_id = _merge_stage(con, disk_id, token, name)
        else:
            con.execute("DELETE FROM entries WHERE disk_id=?", (disk_id,))
            base = con.execute("SELECT COALESCE(MAX(id),0)+1 FROM entries").fetchone()[0]
            con.execute(
                "INSERT INTO entries(id,disk_id,parent_id,name,name_lc,path,is_dir,size,mtime,ext,child_count,"
                "duration,width,height,codec,fps) SELECT ?+tmp, ?, CASE WHEN parent IS NULL THEN NULL ELSE ?+parent END, "
                "CASE WHEN tmp=0 THEN ? ELSE name END, CASE WHEN tmp=0 THEN ? ELSE name_lc END, rel, is_dir, size, mtime, "
                "ext, children, duration, width, height, codec, fps FROM stage WHERE token=? ORDER BY tmp",
                (base, disk_id, base, name, name.lower(), token))
            root_id = base
        con.execute("UPDATE disks SET root_id=?, file_count=?, total_size=? WHERE id=?", (root_id, files, root_size, disk_id))
        con.execute("DELETE FROM stage WHERE token=?", (token,))
        con.execute("DELETE FROM stage_meta WHERE token=?", (token,))
        con.commit()
    finish(con, disk_id, user, files)
    return {"ok": True, "disk_id": disk_id, "name": name, "files": files, "size": root_size, "changes": summary}


def ingest_sync(con, token, meta):
    """Sync van één map: alleen die deelboom vervangen."""
    user = meta.get("user") or "?"
    disk_id, path = int(meta["sync"]["disk_id"]), meta["sync"]["path"]
    folder = con.execute("SELECT id, parent_id FROM entries WHERE disk_id=? AND path=? AND is_dir=1",
                         (disk_id, path)).fetchone()
    if not folder:
        raise ValueError("Deze map staat niet (meer) in de catalogus.")
    fid = folder["id"]
    lo, hi = path + "/", path + "0"
    prev = con.execute("SELECT last_indexed FROM disks WHERE id=?", (disk_id,)).fetchone()
    summary = _diff_sql(con, disk_id, user, prev["last_indexed"], "AND path>=? AND path<?", [lo, hi], path, token,
                        append=bool(meta.get("append")))
    root = con.execute("SELECT size, mtime, children FROM stage WHERE token=? AND tmp=0", (token,)).fetchone()
    with _db_lock:
        con.execute("DELETE FROM entries WHERE disk_id=? AND path>=? AND path<?", (disk_id, lo, hi))
        base = con.execute("SELECT COALESCE(MAX(id),0)+1 FROM entries").fetchone()[0]
        con.execute(
            "INSERT INTO entries(id,disk_id,parent_id,name,name_lc,path,is_dir,size,mtime,ext,child_count,"
            "duration,width,height,codec,fps) SELECT ?+tmp, ?, CASE WHEN parent=0 THEN ? ELSE ?+parent END, "
            "name, name_lc, ? || rel, is_dir, size, mtime, ext, children, duration, width, height, codec, fps "
            "FROM stage WHERE token=? AND tmp>0 ORDER BY tmp",
            (base, disk_id, fid, base, path, token))
        con.execute("UPDATE entries SET size=?, mtime=?, child_count=? WHERE id=?",
                    (root["size"] or 0, root["mtime"], root["children"] or 0, fid))
        # bovenliggende mappen opnieuw optellen
        cur = folder["parent_id"]
        while cur is not None:
            agg = con.execute("SELECT COALESCE(SUM(size),0), COUNT(*) FROM entries WHERE parent_id=?", (cur,)).fetchone()
            con.execute("UPDATE entries SET size=?, child_count=? WHERE id=?", (agg[0], agg[1], cur))
            cur = con.execute("SELECT parent_id FROM entries WHERE id=?", (cur,)).fetchone()[0]
        d = con.execute("SELECT root_id FROM disks WHERE id=?", (disk_id,)).fetchone()
        tot = con.execute("SELECT size FROM entries WHERE id=?", (d["root_id"],)).fetchone()[0]
        files = con.execute("SELECT COUNT(*) FROM entries WHERE disk_id=? AND is_dir=0", (disk_id,)).fetchone()[0]
        con.execute("UPDATE disks SET file_count=?, total_size=?, last_indexed=?, indexed_by=? WHERE id=?",
                    (files, tot, time.time(), user, disk_id))
        n = con.execute("SELECT COUNT(*) FROM stage WHERE token=? AND is_dir=0", (token,)).fetchone()[0]
        con.execute("INSERT INTO events(ts,disk_id,user,kind,detail) VALUES (?,?,?,?,?)",
                    (time.time(), disk_id, user, "map gesynct", f"{path} ({n} bestanden)"))
        con.execute("DELETE FROM stage WHERE token=?", (token,))
        con.execute("DELETE FROM stage_meta WHERE token=?", (token,))
        con.commit()
    name = con.execute("SELECT name FROM disks WHERE id=?", (disk_id,)).fetchone()["name"]
    return {"ok": True, "disk_id": disk_id, "name": name, "files": n, "size": root["size"] or 0,
            "changes": summary, "folder_id": fid, "sync": True}


def file_flags(con, disk_id, mode, only_changed_from=None):
    """Back-upvlaggen van bestanden zetten; met only_changed_from alleen voor bestanden die door een
    andere schijf geraakt zijn (gerichte herberekening). Geeft het aantal bekeken rijen terug."""
    extra, args = "", []
    if only_changed_from is not None:
        extra = (" AND EXISTS (SELECT 1 FROM changed_keys k WHERE k.disk_id=? AND k.name_lc=entries.name_lc "
                 "AND k.size=entries.size)")
        args = [only_changed_from]
    hdd = ("EXISTS (SELECT 1 FROM entries o JOIN disks d ON d.id=o.disk_id WHERE o.name_lc=entries.name_lc "
           "AND o.size=entries.size AND o.is_dir=0 AND d.kind='hdd' AND o.disk_id!=entries.disk_id)")
    ssd = ("EXISTS (SELECT 1 FROM entries o JOIN disks d ON d.id=o.disk_id WHERE o.name_lc=entries.name_lc "
           "AND o.size=entries.size AND o.is_dir=0 AND d.kind='ssd' AND o.disk_id!=entries.disk_id)")
    mac = ("EXISTS (SELECT 1 FROM entries o JOIN disks d ON d.id=o.disk_id WHERE o.name_lc=entries.name_lc "
           "AND o.size=entries.size AND o.is_dir=0 AND d.kind='intern' AND o.disk_id!=entries.disk_id)")
    if mode in ("ssd", "intern", "kaart"):
        cur = con.execute(f"UPDATE entries SET backed_files = CASE WHEN {hdd} THEN 1 ELSE 0 END "
                          f"WHERE disk_id=? AND is_dir=0{extra}", [disk_id] + args)
    else:
        cur = con.execute(f"UPDATE entries SET backed_files=0 WHERE disk_id=? AND is_dir=0{extra}", [disk_id] + args)
    n = cur.rowcount
    if mode == "intern":
        con.execute(f"UPDATE entries SET elsewhere_files = CASE WHEN backed_files=1 OR {ssd} THEN 1 ELSE 0 END "
                    f"WHERE disk_id=? AND is_dir=0{extra}", [disk_id] + args)
    elif mode == "kaart":
        # een geheugenkaart: "ergens anders" = op een HDD, SSD of Mac
        con.execute(f"UPDATE entries SET elsewhere_files = CASE WHEN backed_files=1 OR {ssd} OR {mac} THEN 1 ELSE 0 END "
                    f"WHERE disk_id=? AND is_dir=0{extra}", [disk_id] + args)
    else:
        con.execute(f"UPDATE entries SET elsewhere_files=backed_files WHERE disk_id=? AND is_dir=0{extra}", [disk_id] + args)
    con.execute(f"UPDATE entries SET backed_size = CASE WHEN backed_files=1 THEN size ELSE 0 END, "
                f"elsewhere_size = CASE WHEN elsewhere_files=1 THEN size ELSE 0 END, desc_files=1 "
                f"WHERE disk_id=? AND is_dir=0{extra}", [disk_id] + args)
    return n


def dir_totals(con, disk_id):
    """Mappen optellen (alleen mappen in het geheugen, in stukken gelezen)."""
    acc = {}
    cur = con.execute("SELECT id, parent_id, is_dir, backed_files, backed_size, elsewhere_files, elsewhere_size "
                      "FROM entries WHERE disk_id=? ORDER BY id DESC", (disk_id,))
    while True:
        rows = cur.fetchmany(20000)
        if not rows:
            break
        for r in rows:
            v = acc.pop(r["id"], (0, 0, 0, 0, 0)) if r["is_dir"] else \
                (1, r["backed_files"] or 0, r["backed_size"] or 0, r["elsewhere_files"] or 0, r["elsewhere_size"] or 0)
            if r["is_dir"]:
                acc[("done", r["id"])] = v
            if r["parent_id"] is not None:
                a = acc.get(r["parent_id"], (0, 0, 0, 0, 0))
                acc[r["parent_id"]] = (a[0] + v[0], a[1] + v[1], a[2] + v[2], a[3] + v[3], a[4] + v[4])
    with _db_lock:
        con.execute("UPDATE entries SET desc_files=0, backed_files=0, backed_size=0, elsewhere_files=0, elsewhere_size=0 "
                    "WHERE disk_id=? AND is_dir=1", (disk_id,))
        batch = []
        for k, v in acc.items():
            if isinstance(k, tuple):
                batch.append((v[0], v[1], v[2], v[3], v[4], k[1]))
                if len(batch) >= 20000:
                    con.executemany("UPDATE entries SET desc_files=?, backed_files=?, backed_size=?, "
                                    "elsewhere_files=?, elsewhere_size=? WHERE id=?", batch)
                    batch = []
        if batch:
            con.executemany("UPDATE entries SET desc_files=?, backed_files=?, backed_size=?, "
                            "elsewhere_files=?, elsewhere_size=? WHERE id=?", batch)
        con.commit()


def background_after(con, disk_id, log=print):
    """Rekenwerk na indexeren/sync, op de achtergrond."""
    kind_row = con.execute("SELECT kind FROM disks WHERE id=?", (disk_id,)).fetchone()
    if not kind_row:
        con.execute("DELETE FROM changed_keys WHERE disk_id=?", (disk_id,))
        con.commit()
        return
    kind = kind_row["kind"]
    with _db_lock:
        file_flags(con, disk_id, kind if kind in ("ssd", "intern", "kaart") else None)
        con.commit()
    dir_totals(con, disk_id)
    # andere SSD's/Macs/kaarten alleen herberekenen als deze schijf hun status kan veranderen
    if kind in ("hdd", "ssd", "intern"):
        for r in con.execute("SELECT id, kind FROM disks WHERE id!=? AND kind IN ('ssd','intern','kaart')", (disk_id,)).fetchall():
            if r["kind"] == "ssd" and kind != "hdd":
                continue          # een SSD-wijziging raakt alleen Macs en kaarten
            if r["kind"] == "intern" and kind == "intern":
                continue
            with _db_lock:
                n = file_flags(con, r["id"], r["kind"], only_changed_from=disk_id)
                con.commit()
            if n:
                dir_totals(con, r["id"])
    with _db_lock:
        con.execute("DELETE FROM changed_keys WHERE disk_id=?", (disk_id,))
        con.commit()
    if kind != "kaart":
        scan_projects(con, disk_id)
        with _db_lock:
            purge_gone_projects(con)
        compute_dubbel(con)


def purge_gone_projects(con, days=365):
    """Projecten die al meer dan een jaar op geen enkele schijf meer staan, vergeten."""
    limit = time.time() - days * 86400
    old = [r[0] for r in con.execute("SELECT name_lc FROM projects GROUP BY name_lc "
                                     "HAVING SUM(present)=0 AND MAX(IFNULL(gone_at,0)) < ?", (limit,))]
    for nm in old:
        con.execute("DELETE FROM projects WHERE name_lc=?", (nm,))
        con.execute("DELETE FROM project_events WHERE name_lc=?", (nm,))
    con.commit()
    return len(old)


def full_refresh(con):
    """Alles herberekenen (na een wijziging van type, of eenmalig na een update)."""
    for r in con.execute("SELECT id, kind FROM disks").fetchall():
        with _db_lock:
            file_flags(con, r["id"], r["kind"] if r["kind"] in ("ssd", "intern", "kaart") else None)
            con.commit()
        dir_totals(con, r["id"])
    compute_dubbel(con)



# ---------------------------------------------------------------- weergave per map: wat staat al ergens anders?

def _where_for_folder(con, disk_id, path, limit=40):
    """Op welke andere schijven staan (een steekproef van) de bestanden van deze map?"""
    lo, hi = _folder_range(path)
    rows = con.execute(
        "SELECT d.name AS name, d.kind AS kind, COUNT(*) AS n FROM (SELECT name_lc, size FROM entries "
        " WHERE disk_id=? AND path>=? AND path<? AND is_dir=0 LIMIT ?) e "
        "JOIN entries o ON o.name_lc=e.name_lc AND o.size=e.size AND o.is_dir=0 AND o.disk_id!=? "
        "JOIN disks d ON d.id=o.disk_id WHERE d.kind IN ('hdd','ssd') GROUP BY d.id ORDER BY d.kind='ssd', n DESC LIMIT 3",
        (disk_id, lo, hi, limit, disk_id)).fetchall()
    return [{"name": r["name"], "kind": r["kind"]} for r in rows]


def folder_status(con, disk_id, limit=400):
    """Per map (en losse bestanden bovenaan): staat het al op een HDD, op een SSD, gedeeltelijk of nergens?
    Telkens het hoogste item dat helemaal in die toestand is."""
    d = con.execute("SELECT kind, root_id FROM disks WHERE id=?", (disk_id,)).fetchone()
    intern = d["kind"] in ("intern", "kaart")
    full = "e.desc_files>0 AND e.backed_files=e.desc_files"
    pfull = "p.desc_files>0 AND p.backed_files=p.desc_files"
    sel = ("SELECT e.id, e.path, e.is_dir, e.size, e.name_lc, e.desc_files, e.backed_files, e.backed_size, "
           "e.elsewhere_files, e.elsewhere_size FROM entries e JOIN entries p ON p.id=e.parent_id WHERE e.disk_id=? AND ")
    # bovenste niveau: bij een Mac de inhoud van Bureaublad, Documenten, ...; bij een schijf de inhoud van de schijf
    if d["kind"] == "intern":
        top = "(p.parent_id IS NOT NULL AND (SELECT parent_id FROM entries WHERE id=p.parent_id) IS NULL)"
    else:
        top = "p.parent_id IS NULL"
    out = {"kind": d["kind"], "sections": []}

    def where_for(r):
        if r["is_dir"]:
            return _where_for_folder(con, disk_id, r["path"])
        rows = con.execute(
            "SELECT DISTINCT d.name AS name, d.kind AS kind FROM entries o JOIN disks d ON d.id=o.disk_id "
            "WHERE o.name_lc=? AND o.size=? AND o.is_dir=0 AND o.disk_id!=? AND d.kind IN ('hdd','ssd') "
            "ORDER BY d.kind='ssd', d.name LIMIT 3", (r["name_lc"], r["size"], disk_id)).fetchall()
        return [{"name": x["name"], "kind": x["kind"]} for x in rows]

    def section(key, title, where, with_where=True, files_too=True):
        kind_cond = f"(e.is_dir=1 OR {top})" if files_too else "e.is_dir=1"
        q = sel + kind_cond + " AND " + where
        rows = [dict(r) for r in con.execute(q + " ORDER BY e.size DESC LIMIT ?", (disk_id, limit)).fetchall()]
        tot = con.execute("SELECT COUNT(*), COALESCE(SUM(e.size),0) FROM entries e JOIN entries p ON p.id=e.parent_id "
                          "WHERE e.disk_id=? AND " + kind_cond + " AND " + where, (disk_id,)).fetchone()
        if with_where:
            for r in rows[:60]:
                r["where"] = where_for(r)
        for r in rows:
            r.pop("name_lc", None)
        out["sections"].append({"key": key, "title": title, "rows": rows, "count": tot[0], "total": tot[1]})

    # 1. volledig op een HDD (hoogste map die in orde is)
    section("hdd", "Staat al op een HDD", f"{full} AND NOT ({pfull})")
    if intern:
        # 2. volledig ergens anders, maar niet volledig op een HDD
        section("ssd", "Staat op een SSD, nog niet volledig op een HDD",
                "e.desc_files>0 AND e.elsewhere_files=e.desc_files AND e.backed_files<e.desc_files "
                "AND NOT (p.desc_files>0 AND p.elsewhere_files=p.desc_files AND p.backed_files<p.desc_files)")
        partial = "e.elsewhere_files>0 AND e.elsewhere_files<e.desc_files"
        none_ = "e.desc_files>0 AND e.elsewhere_files=0 AND NOT (p.desc_files>0 AND p.elsewhere_files=0)"
    else:
        partial = "e.backed_files>0 AND e.backed_files<e.desc_files"
        none_ = "e.desc_files>0 AND e.backed_files=0 AND NOT (p.desc_files>0 AND p.backed_files=0)"
    # 3. gedeeltelijk: alleen de mappen bovenaan
    section("partial", "Gedeeltelijk", f"{partial} AND {top}", files_too=False)
    # 4. nog nergens
    section("none", "Staat nog nergens" if intern else "Nog niet op een HDD", none_, with_where=False)
    return out


# ---------------------------------------------------------------- Dubbel: vergelijking naast elkaar

def dubbel_compare(con, name_lc, disk_id, limit=20000):
    copies = [dict(r) for r in con.execute(
        "SELECT p.disk_id, p.path, d.kind, d.name AS disk_name FROM projects p JOIN disks d ON d.id=p.disk_id "
        "WHERE p.name_lc=? AND p.present=1", (name_lc,))]
    src = next((c for c in copies if c["disk_id"] == disk_id), None)
    if not src:
        return None
    tgts = [c for c in copies if c["kind"] == "hdd" and c["disk_id"] != disk_id]
    if not tgts:
        tgts = [c for c in copies if c["disk_id"] != disk_id]
    tgt = tgts[0] if tgts else None
    lo, hi = _folder_range(src["path"])
    cond, args = [], []
    for t in tgts:
        tlo, thi = _folder_range(t["path"])
        cond.append("(o.disk_id=? AND o.path>=? AND o.path<?)")
        args += [t["disk_id"], tlo, thi]
    exists = ("EXISTS (SELECT 1 FROM entries o WHERE o.name_lc=e.name_lc AND o.size=e.size AND o.is_dir=0 AND ("
              + " OR ".join(cond) + "))") if cond else "0"
    n0 = len(src["path"])
    left = [dict(r) for r in con.execute(
        f"SELECT e.id, substr(e.path, ?) AS rel, e.is_dir, e.size, CASE WHEN e.is_dir=1 THEN 1 ELSE {exists} END AS ok "
        f"FROM entries e WHERE e.disk_id=? AND e.path>=? AND e.path<? ORDER BY e.path LIMIT ?",
        [n0 + 1] + args + [src["disk_id"], lo, hi, limit]).fetchall()]
    right = []
    if tgt:
        tlo, thi = _folder_range(tgt["path"])
        n1 = len(tgt["path"])
        right = [dict(r) for r in con.execute(
            "SELECT id, substr(path, ?) AS rel, is_dir, size FROM entries WHERE disk_id=? AND path>=? AND path<? "
            "ORDER BY path LIMIT ?", (n1 + 1, tgt["disk_id"], tlo, thi, limit)).fetchall()]
    return {"src": {"disk_name": src["disk_name"], "kind": src["kind"], "path": src["path"]},
            "tgt": {"disk_name": tgt["disk_name"], "kind": tgt["kind"], "path": tgt["path"]} if tgt else None,
            "left": left, "right": right, "truncated": len(left) >= limit or len(right) >= limit}


def folder_compare(con, a_id, b_id, limit=60000, full=False):
    """Twee willekeurige mappen vergelijken op relatief pad: wat staat alleen links, alleen rechts,
    of op beide plaatsen maar met een andere grootte. Mappen zelf worden niet vergeleken, alleen bestanden."""
    def info(eid):
        r = con.execute("SELECT e.id, e.disk_id, e.path, e.name, e.is_dir, d.name AS disk_name, d.kind "
                        "FROM entries e JOIN disks d ON d.id=e.disk_id WHERE e.id=?", (eid,)).fetchone()
        return dict(r) if r and r["is_dir"] else None
    a, b = info(a_id), info(b_id)
    if not a or not b:
        return None

    def files(x):
        p = x["path"].rstrip("/")             # de hoofdmap van een schijf heet "/"
        lo, hi = _folder_range(p)
        n0 = len(p) + 2
        rows = con.execute("SELECT id, substr(path, ?) AS rel, size, mtime FROM entries "
                           "WHERE disk_id=? AND path>=? AND path<? AND is_dir=0 ORDER BY path LIMIT ?",
                           (n0, x["disk_id"], lo, hi, limit + 1)).fetchall()
        return {r["rel"].lower(): dict(r) for r in rows}, len(rows) > limit
    fa, ta = files(a)
    fb, tb = files(b)
    rows = []
    count = {"same": 0, "only_a": 0, "only_b": 0, "diff": 0}
    size = {"same": 0, "only_a": 0, "only_b": 0, "diff": 0}
    for k in sorted(set(fa) | set(fb)):
        x, y = fa.get(k), fb.get(k)
        if x and y:
            st = "same" if x["size"] == y["size"] else "diff"
        else:
            st = "only_a" if x else "only_b"
        count[st] += 1
        size[st] += (x or y)["size"] or 0
        if st != "same" or full:
            rows.append({"rel": (x or y)["rel"], "st": st,
                         "a": {"id": x["id"], "size": x["size"], "mtime": x["mtime"]} if x else None,
                         "b": {"id": y["id"], "size": y["size"], "mtime": y["mtime"]} if y else None})
    side = lambda x: {"id": x["id"], "disk_name": x["disk_name"], "kind": x["kind"], "path": x["path"], "name": x["name"]}
    return {"a": side(a), "b": side(b), "count": count, "size": size, "rows": rows, "truncated": ta or tb}


# ---------------------------------------------------------------- kaart controleren (Mac-app)
def card_check(con, files):
    """Voor elk bestand van een geheugenkaart: op welke schijven staat hetzelfde bestand (naam + grootte)?
    files: [{"name", "size", "mtime"}]. Geeft per bestand een lijst plaatsen."""
    out = []
    for f in files[:5000]:
        name = str(f.get("name") or "")
        size = int(f.get("size") or 0)
        mt = float(f.get("mtime") or 0)
        rows = con.execute(
            "SELECT e.mtime, e.path, d.name AS disk, d.kind FROM entries e JOIN disks d ON d.id=e.disk_id "
            "WHERE e.name_lc=? AND e.size=? AND e.is_dir=0 AND IFNULL(d.kind,'')!='kaart' LIMIT 20",
            (name.lower(), size)).fetchall()
        out.append([{"disk": r["disk"], "kind": r["kind"], "path": r["path"],
                     "same_time": bool(mt and r["mtime"] and abs((r["mtime"] or 0) - mt) < 3)} for r in rows])
    return out


def nowhere_files(con, disk_id, limit=20000):
    """Bestanden van een schijf of kaart die nog nergens anders staan (voor 'selecteer alles wat nog nergens staat')."""
    rows = con.execute("SELECT path, size, mtime FROM entries WHERE disk_id=? AND is_dir=0 AND IFNULL(elsewhere_files,0)=0 "
                       "ORDER BY mtime LIMIT ?", (disk_id, limit)).fetchall()
    return [dict(r) for r in rows]


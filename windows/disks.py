# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Schijven in de Windows-app: welke hangen eraan, welke schijf uit de catalogus is dat, en inlezen.
Inlezen volgt dezelfde regels als Indexer.swift. Er wordt alleen gelezen, nooit iets op een schijf gezet.

De Mac kent een schijf aan haar volume-UUID ("vol:..."), Windows aan een serienummer: die twee zijn niet gelijk.
Daarom vraagt de app één keer of het dezelfde schijf is, onthoudt dat op deze pc, en laat de ID in de catalogus
zoals ze is. Een schijf die hier voor het eerst ingelezen wordt, krijgt "web:<naam>": de Mac-app koppelt die zelf
aan de echte ID."""
import ctypes
import gzip
import json
import os
import stat
import time
import urllib.error
import urllib.request

import catalogs

SKIP = {".Spotlight-V100", ".fseventsd", ".Trashes", ".DocumentRevisions-V100", ".TemporaryItems", "$RECYCLE.BIN",
        "System Volume Information", ".DS_Store", ".apdisk", ".VolumeIcon.icns", ".freespace-kopie"}
BUNDLES = set(("fcpbundle app photoslibrary imovielibrary lrlibrary lrdata bundle framework plugin pkg mpkg rtfd "
               "pages numbers key xcodeproj xcworkspace tvlibrary musiclibrary aplibrary dvdmedia rdc band logicx "
               "motn moef moti fcarch prproj-bundle photolibrary migratedphotolibrary sparsebundle kext qlgenerator "
               "prefpane saver mdimporter").split())
CHUNK = 20000


# ---------------------------------------------------------------- wat hangt eraan
def mounted():
    """Aangesloten schijven, behalve die van Windows zelf en netwerkschijven."""
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.SetThreadErrorMode(1, None)                       # geen venster "plaats een schijf" bij een lege kaartlezer
    system = os.environ.get("SystemDrive", "C:")[0].upper()
    mask, out = k.GetLogicalDrives(), []
    for i in range(26):
        letter = chr(65 + i)
        if mask >> i & 1 and letter != system:
            root = letter + ":\\"
            if k.GetDriveTypeW(root) in (2, 3):         # verwisselbaar of vast
                v = volume(root)
                if v:
                    out.append(v)
    return out


def volume(root):
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    name, fs = ctypes.create_unicode_buffer(261), ctypes.create_unicode_buffer(261)
    serial = ctypes.c_uint32()
    free, total = ctypes.c_uint64(), ctypes.c_uint64()
    if not k.GetVolumeInformationW(root, name, 261, ctypes.byref(serial), None, None, fs, 261):
        return None                                     # leeg, vergrendeld, of een bestandssysteem dat Windows niet kent
    if not k.GetDiskFreeSpaceExW(root, None, ctypes.byref(total), ctypes.byref(free)):
        return None
    return {"root": root, "letter": root[:2], "name": name.value.strip(), "fs": fs.value, "capacity": total.value, "free": free.value,
            "id": f"{serial.value:08X}-{total.value}"}


def is_card(v):
    try:
        return any(n.upper() in ("DCIM", "PRIVATE") or n.upper().endswith(".RDM") for n in os.listdir(v["root"]))
    except OSError:
        return False


# ---------------------------------------------------------------- welke schijf uit de catalogus is dit
def remembered(links, v, disks):
    """links = {serienummer: {"uuid", "id"}} van deze catalogus."""
    k = links.get(v["id"])
    if not k:
        return None
    d = next((d for d in disks if d["uuid"] == k["uuid"]), None)
    if not d and k["uuid"].startswith("web:"):          # de Mac heeft er intussen de echte ID aan gekoppeld
        d = next((d for d in disks if d["id"] == k["id"]), None)
    return d


def inside(v, path):
    """Pad uit de catalogus > pad op de schijf, of None als het er niet (meer) is. Een pad kan van een server van het team
    komen: het mag nooit buiten deze schijf uitkomen, ook niet via een koppeling."""
    parts = str(path).strip("/").split("/")
    if any(p in ("", ".", "..") or "\\" in p or ":" in p for p in parts):
        return None
    top = os.path.realpath(v["root"])
    full = os.path.realpath(os.path.join(top, *parts))
    try:
        return full if os.path.exists(full) and full != top and os.path.commonpath([top, full]) == top else None
    except ValueError:
        return None


def visible(names):
    return {n.casefold() for n in names if n not in SKIP and not n.startswith("._")}


def candidates(base, v, disks, taken=()):
    """Schijven uit de catalogus die dit kunnen zijn, de beste eerst. Kijkt naar naam, grootte en de mappen bovenaan."""
    try:
        here = visible(os.listdir(v["root"]))
    except OSError:
        here = set()
    out = []
    for d in disks:
        if d.get("kind") in ("intern", "kaart") or not d.get("root_id") or d["id"] in taken:
            continue
        same_name = bool(v["name"]) and d["name"].casefold() == v["name"].casefold()
        cap = d.get("capacity") or 0
        same_size = bool(cap) and abs(cap - v["capacity"]) <= .08 * max(cap, v["capacity"])
        if cap and not same_size and not same_name:
            continue
        try:
            there = visible(e["name"] for e in catalogs.api(base, f"api/list?parent={d['root_id']}", 20))
        except (OSError, ValueError):
            there = set()
        both = len(here & there)
        share = both / max(len(here | there), 1)
        if same_name or (both >= 2 and share >= .5) or (both and share == 1 and same_size):
            out.append({"id": d["id"], "uuid": d["uuid"], "name": d["name"], "capacity": cap, "last_indexed": d.get("last_indexed"),
                        "indexed_by": d.get("indexed_by"), "both": both, "there": len(there), "score": share + .3 * same_name + .2 * same_size})
    return sorted(out, key=lambda c: -c["score"])[:4]


def new_uuid(name, v, disks):
    u = "web:" + name
    return u if all(d["uuid"] != u for d in disks) else f"{u}#{v['id']}"


# ---------------------------------------------------------------- inlezen
class Cancelled(Exception):
    pass


def ext_of(name):
    i = name.rfind(".")
    return name[i + 1:].lower() if i > 0 else ""


def link(st):
    return bool(st.st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT) and st.st_reparse_tag in (
        stat.IO_REPARSE_TAG_SYMLINK, stat.IO_REPARSE_TAG_MOUNT_POINT)


def hidden(st):
    return bool(st.st_file_attributes & (stat.FILE_ATTRIBUTE_HIDDEN | stat.FILE_ATTRIBUTE_SYSTEM))


def full(path):
    """Ook paden langer dan 260 tekens."""
    path = os.path.abspath(path)
    return "\\\\?\\UNC" + path[1:] if path.startswith("\\\\") else "\\\\?\\" + path


def scan(root, progress=lambda files, size, where: None, cancelled=lambda: False, hide=False):
    """Geeft (rijen, mappen die niet te lezen waren). Een rij: tmp, parent, name, rel, is_dir, size, mtime, ext, children, en vijf keer leeg."""
    top = full(root)                                    # hide: verborgen bestanden overslaan (op de pc zelf)
    rows = [[0, None, "", "/", 1, 0, 0, "", 0] + [None] * 5]
    stack, unread, files, size, last = [(top, 0)], [], 0, 0, time.time()

    def read(path):
        try:
            with os.scandir(path) as it:
                return [(e, e.stat(follow_symlinks=False)) for e in it]
        except OSError:
            if path == top or not os.path.isdir(top):
                raise OSError("De schijf is niet meer te lezen. Er is niets gewijzigd in de catalogus.")
            return None

    def bundle_size(path):
        total, todo = 0, [path]
        while todo:
            for e, st in read(todo.pop()) or ():
                if stat.S_ISDIR(st.st_mode):
                    if not link(st):
                        todo.append(e.path)
                else:
                    total += st.st_size
        return total

    while stack:
        path, did = stack.pop()
        if cancelled():
            raise Cancelled
        rel = rows[did][3]
        items = read(path)
        if items is None:
            unread.append(rel)
            continue
        for e, st in items:
            if e.name in SKIP or e.name.startswith("._") or link(st) or hide and hidden(st):
                continue
            r, i, is_dir = ("" if rel == "/" else rel) + "/" + e.name, len(rows), stat.S_ISDIR(st.st_mode)
            rows[did][8] += 1
            if is_dir and ext_of(e.name) not in BUNDLES:
                rows.append([i, did, e.name, r, 1, 0, 0, "", 0] + [None] * 5)
                stack.append((e.path, i))
                continue
            n = bundle_size(e.path) if is_dir else st.st_size
            rows.append([i, did, e.name, r, 0, n, st.st_mtime, ext_of(e.name), 0] + [None] * 5)
            files, size = files + 1, size + n
        if time.time() - last > .25:
            last = time.time()
            progress(files, size, rel)
    progress(files, size, "")
    for r in reversed(rows[1:]):                        # mappen: som van de inhoud en datum van het nieuwste bestand
        p = rows[r[1]]
        p[5] += r[5]
        p[6] = max(p[6], r[6])
    rows[0][6] = rows[0][6] or time.time()
    return rows, unread


def post(base, path, body, timeout=300):
    data = gzip.compress(json.dumps(body).encode(), 5)
    req = urllib.request.Request(base.rstrip("/") + "/" + path, data, {"Content-Type": "application/octet-stream"})
    try:
        with catalogs.api_open(req, timeout) as r:
            out = json.loads(r.read())
    except urllib.error.HTTPError as e:
        try:
            out = json.loads(e.read())
        except ValueError:
            out = {"error": f"De catalogus antwoordt met fout {e.code}."}
    if isinstance(out, dict) and out.get("error"):
        raise OSError(out["error"])
    return out


def upload(base, info, user, decision, rows, progress=lambda sent, total: None, cancelled=lambda: False):
    """Pas bij de laatste stap verandert er iets in de catalogus."""
    token = post(base, "api/upload_start", {"info": info, "user": user, "decision": decision, "sync": None, "append": False})["token"]
    for i in range(0, len(rows), CHUNK):
        if cancelled():
            raise Cancelled
        post(base, "api/upload_chunk", {"token": token, "entries": rows[i:i + CHUNK]})
        progress(min(i + CHUNK, len(rows)), len(rows))
    if cancelled():
        raise Cancelled
    return post(base, "api/upload_finish", {"token": token})

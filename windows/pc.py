# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""De eigen mappen van deze pc: live tonen en, als de catalogus dat toelaat, inlezen. Zelfde regels als bij de Mac.
In de catalogus begint elk pad met de naam van een map uit de lijst ("/Documenten/..."). Waar die map echt staat, weet
alleen deze pc. Er wordt nooit een bestand geopend, dus wat alleen in OneDrive staat wordt niet gedownload."""
import ctypes
import os
import stat

import disks

KNOWN = (("Bureaublad", "B4BFCC3A-DB2C-424C-B029-7FE99A87C641"), ("Documenten", "FDD39AD0-238F-46AF-ADB4-6C85480369C7"),
         ("Downloads", "374DE290-123F-4565-9164-39C4925E467B"), ("Afbeeldingen", "33E28130-4E1E-4676-835A-98395C3BC3BB"),
         ("Video's", "18989B1D-99B5-455B-841C-AB7C74E4DDFC"))
MOST = 5000                                             # zoveel tonen we hoogstens in een map


def known_path(guid):
    """Waar Windows deze map bewaart, ook als ze naar OneDrive of een andere schijf verplaatst is."""
    raw, out = (ctypes.c_byte * 16)(), ctypes.c_wchar_p()
    try:
        ctypes.OleDLL("ole32").CLSIDFromString(ctypes.c_wchar_p("{" + guid + "}"), raw)
        ctypes.OleDLL("shell32").SHGetKnownFolderPath(raw, 0, None, ctypes.byref(out))
        return out.value
    except OSError:
        return None


def folders(own):
    """own = {"add": [{"name", "path"}], "off": [namen]} uit app.json."""
    out = [{"name": n, "path": known_path(g), "known": True} for n, g in KNOWN if n not in (own.get("off") or [])]
    out = [f for f in out if f["path"] and os.path.isdir(f["path"])]
    return out + [dict(f, known=False) for f in own.get("add") or []]


def _in(path, top):
    a, b = os.path.normcase(os.path.realpath(path)), os.path.normcase(os.path.realpath(top))
    try:
        return os.path.commonpath([a, b]) == b
    except ValueError:                                  # een andere schijf
        return False


def add(own, path, external):
    """Een map erbij. Geeft de nieuwe lijst, of gooit OSError met de reden. external(letter) = losse schijf?"""
    path = os.path.abspath(path)
    for n, g in KNOWN:                                  # een weggehaalde gewone map terugzetten
        k = known_path(g)
        if k and os.path.normcase(k) == os.path.normcase(path) and n in (own.get("off") or []):
            return dict(own, off=[x for x in own["off"] if x != n])
    drive = os.path.splitdrive(path)[0]
    if path.startswith("\\\\"):
        raise OSError("Een map op het netwerk hoort niet bij deze pc.")
    if os.path.dirname(path) == path:
        raise OSError("Kies een map, niet de hele schijf.")
    if external(drive):
        raise OSError("Deze map staat op een losse schijf. Lees die in met Schijf indexeren.")
    for v in ("SystemRoot", "ProgramFiles", "ProgramFiles(x86)", "ProgramData"):
        top = os.environ.get(v)
        if top and (_in(path, top) or _in(top, path)):
            raise OSError("Mappen van Windows en van programma's worden niet ingelezen.")
    if _in(os.environ.get("APPDATA") or path + "x", path) or _in(path, os.path.dirname(os.environ.get("APPDATA") or path + "x")):
        raise OSError("In deze map staan gegevens van programma's. Kies een map met je eigen bestanden.")
    now = folders(own)
    for f in now:
        if _in(path, f["path"]):
            raise OSError(f"Deze map zit al in {f['name']}.")
        if _in(f["path"], path):
            raise OSError(f"{f['name']} zit in deze map en zou dan dubbel tellen. Kies een andere map, of haal {f['name']} eerst weg.")
    base = name = os.path.basename(path)
    used, i = {f["name"].casefold() for f in now} | {n.casefold() for n, _ in KNOWN}, 2
    while name.casefold() in used:
        name, i = f"{base} ({i})", i + 1
    return dict(own, add=(own.get("add") or []) + [{"name": name, "path": path}])


def remove(own, name):
    if any(n == name for n, _ in KNOWN):
        return dict(own, off=sorted(set(own.get("off") or []) | {name}))
    return dict(own, add=[f for f in own.get("add") or [] if f["name"] != name])


def resolve(fl, path):
    """Pad uit de catalogus > pad op deze pc, of None. Nooit buiten de mappen op de lijst."""
    top, _, rest = str(path).strip("/").partition("/")
    f = next((f for f in fl if f["name"] == top), None)
    if not f or not os.path.isdir(f["path"]):
        return None
    return disks.inside({"root": f["path"]}, rest) if rest else f["path"]


def cloud_only(path):
    """Hoeveel bestanden hierin staan alleen in OneDrive? Ze lezen zou ze downloaden."""
    def away(st):                                       # RECALL_ON_DATA_ACCESS, RECALL_ON_OPEN, OFFLINE
        return not stat.S_ISDIR(st.st_mode) and bool(st.st_file_attributes & (0x400000 | 0x40000 | 0x1000))
    st = os.stat(disks.full(path), follow_symlinks=False)
    if not stat.S_ISDIR(st.st_mode):
        return int(away(st))
    n, todo = 0, [disks.full(path)]
    while todo:
        try:
            with os.scandir(todo.pop()) as it:
                for e in it:
                    s = e.stat(follow_symlinks=False)
                    if stat.S_ISDIR(s.st_mode) and not disks.link(s):
                        todo.append(e.path)
                    n += away(s)
        except OSError:
            continue
    return n


def _visible(e, st):
    if e.name in disks.SKIP or e.name.startswith("._") or disks.hidden(st):
        return False
    return not disks.link(st)


def listing(fl, path):
    """Wat er nu in een map staat, rechtstreeks van de schijf."""
    if not str(path).strip("/"):
        return [_item(f["name"], "/" + f["name"], f["path"], os.stat(f["path"])) for f in fl if os.path.isdir(f["path"])]
    real, out = resolve(fl, path), []
    if not real:
        return out
    with os.scandir(disks.full(real)) as it:
        for e in it:
            try:
                st = e.stat(follow_symlinks=False)
            except OSError:
                continue
            if _visible(e, st):
                out.append(_item(e.name, "/" + str(path).strip("/") + "/" + e.name, e.path, st))
                if len(out) == MOST:
                    break
    return out


def _item(name, path, real, st):
    is_dir = stat.S_ISDIR(st.st_mode) and disks.ext_of(name) not in disks.BUNDLES
    d = {"name": name, "path": path, "is_dir": int(is_dir), "size": 0 if is_dir else st.st_size, "mtime": st.st_mtime}
    if is_dir:
        try:
            with os.scandir(real) as it:
                d["child_count"] = sum(_visible(e, e.stat(follow_symlinks=False)) for e in it)
        except OSError:
            d["child_count"] = 0
    return d


def scan(fl, progress, cancelled):
    """Alle mappen samen als één schijf. Zelfde vorm als disks.scan."""
    rows, unread = [[0, None, "", "/", 1, 0, 0, "", 0] + [None] * 5], []
    n = size = 0
    for f in fl:
        # is een eigen map er even niet, dan zou alles erin als verwijderd in de catalogus komen
        if not os.path.isdir(f["path"]):
            raise OSError(f"De map {f['name']} is er nu niet ({f['path']}). Haal ze weg uit de lijst als dat klopt. Er is niets gewijzigd.")
        part, bad = disks.scan(f["path"], lambda a, b, where: progress(n + a, size + b, f["name"] + where), cancelled, hide=True)
        unread += ["/" + f["name"] + x for x in bad]
        base = len(rows)
        for r in part:
            r = list(r)
            if r[1] is None:
                r[1], r[2], r[3] = 0, f["name"], "/" + f["name"]
            else:
                r[1], r[3] = base + r[1], "/" + f["name"] + r[3]
            r[0] += base
            n, size = n + (not r[4]), size + (0 if r[4] else r[5])
            rows.append(r)
        top = rows[base]
        rows[0][5], rows[0][6], rows[0][8] = rows[0][5] + top[5], max(rows[0][6], top[6]), rows[0][8] + 1
    return rows, unread

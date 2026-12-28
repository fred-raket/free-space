# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Miniaturen in de Windows-app, met dezelfde regels als Thumbs.swift en Card.swift op de Mac.

Een beeldje komt van de camera zelf (THM, Sony-JPG), uit de foto, uit het voorbeeld in een RAW, of van Windows
(wat Verkenner toont: H.264, HEIC, en meer als de codec op de pc staat). Er wordt alleen gelezen op de schijf.
Het maken gebeurt in een eigen proces (FreeSpace.exe --miniaturen): loopt een bestand vast, dan sneuvelt alleen dat."""
import base64
import ctypes
import io
import json
import os
import queue
import struct
import subprocess
import sys
import threading

VIDEO = {"mp4", "mov", "mxf", "mts", "m2ts", "avi", "braw", "r3d", "crm", "nev", "mkv", "insv", "360", "m4v"}
RAW = {"cr2", "cr3", "nef", "nrw", "arw", "raf", "dng", "orf", "rw2", "gpr", "srw", "pef"}
PHOTO = RAW | {"jpg", "jpeg", "heic", "heif", "hif", "png", "tif", "tiff", "insp", "psd", "psb"}
SYSTEM_DIRS = {"THMBNL", "MISC", "AVF_INFO", "SUB", "GENERAL", "CANONMSC", "EOSMISC", "ML", "UTILITY"}
SKIP_INSIDE = (".fcpbundle/", ".lrdata/", ".photoslibrary/", ".app/", ".lrlibrary/", ".dvr/", ".cosessiondb/")
SIDE = 240


def media(rows):
    """[(sleutel, pad)] van alle foto's en clips uit disks.scan, elke sleutel één keer, oudste eerst."""
    out = {}
    for r in sorted((r for r in rows if not r[4] and r[7] in VIDEO | PHOTO), key=lambda r: r[6]):
        rel = r[3]
        if any(p.upper() in SYSTEM_DIRS for p in rel.split("/")[:-1]) or any(s in rel.lower() for s in SKIP_INSIDE):
            continue
        out.setdefault(f"{r[2].lower()}|{r[5]}", rel)
    return list(out.items())


# ---------------------------------------------------------------- een beeldje maken (in het aparte proces)
def _finish(im, turn=1):
    from PIL import Image, ImageOps
    im = ImageOps.exif_transpose(im) if turn == 1 else im
    how = {2: 0, 3: 3, 4: 1, 5: 5, 6: 4, 7: 6, 8: 2}.get(turn)          # EXIF-stand > Image.Transpose
    im.thumbnail((SIDE, SIDE), Image.Resampling.BILINEAR, reducing_gap=2)
    if how is not None:
        im = im.transpose(Image.Transpose(how))
    out = io.BytesIO()
    im.convert("RGB").save(out, "JPEG", quality=70)
    return out.getvalue()


def from_image(path):
    from PIL import Image
    try:
        with Image.open(path) as im:
            im.draft("RGB", (SIDE * 2, SIDE * 2))                       # JPEG: meteen klein uitpakken
            return _finish(im)
    except Exception:
        return None


def _turn(buf):
    """Hoe de camera gehouden werd, uit de kop van een RAW (TIFF, of CMT1 in een CR3)."""
    i = buf.find(b"CMT1", 0, 1 << 20) + 4 if buf[4:8] == b"ftyp" else 0
    end = {b"II": "<", b"MM": ">"}.get(buf[i:i + 2])
    if not end:
        return 1
    try:
        at = i + struct.unpack_from(end + "I", buf, i + 4)[0]
        for n in range(struct.unpack_from(end + "H", buf, at)[0]):
            tag, kind, _, value = struct.unpack_from(end + "HHIH", buf, at + 2 + n * 12)
            if tag == 0x112 and kind == 3:
                return value if 1 <= value <= 8 else 1
    except struct.error:
        pass
    return 1


def embedded(buf, turn=1):
    """De JPG die de camera in het bestand stopte. Liefst minstens 300 breed: de kleinste hebben vaak zwarte randen."""
    from PIL import Image
    small, at = None, buf.find(b"\xff\xd8\xff")
    for _ in range(16):
        if at < 0:
            break
        try:
            im = Image.open(io.BytesIO(buf[at:]))
            big = max(im.size)
            if big >= 150 and (big >= 300 or small is None):
                im.draft("RGB", (SIDE * 2, SIDE * 2))
                im.load()
                data = _finish(im, turn)
                if big >= 300:
                    return data
                small = data
        except Exception:
            pass
        at = buf.find(b"\xff\xd8\xff", at + 3)
    return small


def from_raw(path):
    try:
        with open(path, "rb") as f:
            buf = f.read(8 << 20)
    except OSError:
        return None
    return embedded(buf, _turn(buf))


def from_moov(path):
    """MP4/MOV: camera's zetten vaak een beeldje bij de beschrijving van de clip (moov). Nuttig als Windows de codec mist."""
    try:
        with open(path, "rb") as f:
            size, at = os.path.getsize(path), 0
            for _ in range(64):
                f.seek(at)
                head = f.read(16)
                if len(head) < 8:
                    return None
                n, kind = struct.unpack(">I4s", head[:8])
                if n == 1 and len(head) == 16:
                    n = struct.unpack(">Q", head[8:])[0]
                elif n == 0:
                    n = size - at
                if n < 8:
                    return None
                if kind in (b"moov", b"uuid", b"meta") and n < 64 << 20:
                    f.seek(at)
                    data = embedded(f.read(n))
                    if data:
                        return data
                at += n
    except (OSError, struct.error):
        pass
    return None


class _Bitmap(ctypes.Structure):
    _fields_ = [("type", ctypes.c_long), ("w", ctypes.c_long), ("h", ctypes.c_long), ("row", ctypes.c_long),
                ("planes", ctypes.c_ushort), ("bits", ctypes.c_ushort), ("data", ctypes.c_void_p)]


def from_windows(path):
    """Wat Verkenner als miniatuur toont."""
    if len(path) >= 260:
        return None
    from PIL import Image
    ole, shell, gdi = ctypes.OleDLL("ole32"), ctypes.OleDLL("shell32"), ctypes.WinDLL("gdi32")
    ctypes.WinDLL("ole32").CoInitializeEx(None, 2)
    iid = (ctypes.c_byte * 16)()
    ole.CLSIDFromString(ctypes.c_wchar_p("{BCC18B79-BA16-442F-80C4-8A59C30C463B}"), iid)          # IShellItemImageFactory
    item, bmp = ctypes.c_void_p(), ctypes.c_void_p()
    shell.SHCreateItemFromParsingName.argtypes = [ctypes.c_wchar_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
    try:
        shell.SHCreateItemFromParsingName(path, None, iid, ctypes.byref(item))
    except OSError:
        return None
    table = ctypes.cast(ctypes.cast(item, ctypes.POINTER(ctypes.c_void_p))[0], ctypes.POINTER(ctypes.c_void_p))
    size = ctypes.c_uint64(SIDE | SIDE << 32)                           # SIZE {breed, hoog}, als waarde doorgegeven
    get = ctypes.WINFUNCTYPE(ctypes.c_long, ctypes.c_void_p, ctypes.c_uint64, ctypes.c_int, ctypes.c_void_p)(table[3])
    free = ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(table[2])
    try:
        if get(item, size, 8, ctypes.byref(bmp)) != 0 or not bmp:       # SIIGBF_THUMBNAILONLY: geen icoon van het programma
            return None
        b = _Bitmap()
        gdi.GetObjectW.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
        gdi.DeleteObject.argtypes = [ctypes.c_void_p]
        user = ctypes.WinDLL("user32")
        user.GetDC.restype = ctypes.c_void_p
        user.ReleaseDC.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
        gdi.GetDIBits.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint, ctypes.c_uint, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint]
        dc = user.GetDC(None)
        try:
            if not gdi.GetObjectW(bmp, ctypes.sizeof(b), ctypes.byref(b)):
                return None
            head = ctypes.create_string_buffer(struct.pack("<IiiHHIIiiII", 40, b.w, -abs(b.h), 1, 32, 0, 0, 0, 0, 0, 0), 64)
            raw = ctypes.create_string_buffer(b.w * abs(b.h) * 4)
            if not gdi.GetDIBits(dc, bmp, 0, abs(b.h), raw, head, 0):
                return None
        finally:
            user.ReleaseDC(None, dc)
            gdi.DeleteObject(bmp)
        return _finish(Image.frombuffer("RGB", (b.w, abs(b.h)), raw.raw, "raw", "BGRX", 0, 1))
    finally:
        free(item)


def make(path):
    folder, name = os.path.split(path)
    base, ext = os.path.splitext(name)
    ext = ext[1:].lower()
    for side in (os.path.join(folder, base + ".THM"), os.path.join(os.path.dirname(folder), "THMBNL", base + "T01.JPG")):
        if os.path.exists(side):
            data = from_image(side)
            if data:
                return data
    long = "\\\\?\\" + os.path.abspath(path)
    if ext in RAW:
        return from_raw(long) or from_windows(path)
    if ext in PHOTO:
        return from_image(long) or from_windows(path)
    return from_windows(path) or from_moov(long)


def worker():
    """FreeSpace.exe --miniaturen: per regel een pad (JSON) erin, een beeldje (base64, of leeg) eruit. Stopt als de invoer stopt."""
    ctypes.windll.kernel32.SetErrorMode(0x8007)                         # geen foutvensters
    out = os.fdopen(os.dup(1), "wb", 0)
    for line in os.fdopen(os.dup(0), "rb"):
        try:
            data = make(json.loads(line))
        except Exception:
            data = None
        out.write((base64.b64encode(data) if data and len(data) >= 300 else b"") + b"\n")


class Maker:
    """Praat met het aparte proces. Antwoordt een bestand niet op tijd, dan begint er een nieuw proces."""
    def __init__(self, command, seconds=30):
        self.command, self.seconds, self.proc = command, seconds, None

    def ask(self, path):
        """Tekst (base64), "" als er geen beeldje te maken is, of None als het vastliep of crashte."""
        if not self.proc:
            self.proc = subprocess.Popen(self.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                         env=dict(os.environ, PYTHONPATH=os.pathsep.join(sys.path)),
                                         creationflags=0x08000000 | 0x4000)          # geen venster, lage voorrang
            self.lines = queue.Queue()

            def read(p, q):
                for line in p.stdout:
                    q.put(line)
                q.put(None)
            threading.Thread(target=read, args=(self.proc, self.lines), daemon=True).start()
        try:
            self.proc.stdin.write(json.dumps(path).encode() + b"\n")
            self.proc.stdin.flush()
            line = self.lines.get(timeout=self.seconds)
        except (OSError, queue.Empty):
            line = None
        if line is None:
            self.close()
            return None
        return line.strip().decode()

    def close(self):
        if self.proc:
            self.proc.kill()
            self.proc.wait()
            self.proc = None


def command(bundled, launcher):
    return ([sys.executable] if bundled else [getattr(sys, "_base_executable", sys.executable), launcher]) + ["--miniaturen"]

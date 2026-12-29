# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Sturen vanuit Verkenner: een snelkoppeling in Kopiëren naar, en de gekozen bestanden doorgeven aan het programma dat al draait.
Doorgeven gaat met een bestandje in onze eigen map in %APPDATA% (alleen deze gebruiker kan erbij), nooit via het netwerk."""
import ctypes
import json
import os
import time
import uuid

import pc

SENDTO = "8983036C-27C0-404B-8F08-102D10DCFD74"
OLD = 300                                               # seconden: wat zo lang blijft liggen, was van een start die mislukte


def link_path(name):
    d = pc.known_path(SENDTO)
    return os.path.join(d, name + ".lnk") if d else None


def _guid(text):
    raw = (ctypes.c_byte * 16)()
    ctypes.OleDLL("ole32").CLSIDFromString(ctypes.c_wchar_p("{" + text + "}"), raw)
    return raw


def _call(obj, n, *args):
    """Methode n van een COM-object."""
    table = ctypes.cast(ctypes.cast(obj, ctypes.POINTER(ctypes.c_void_p))[0], ctypes.POINTER(ctypes.c_void_p))
    kinds = [ctypes.c_wchar_p if isinstance(a, str) else ctypes.c_int if isinstance(a, int) else ctypes.c_void_p for a in args]
    return ctypes.WINFUNCTYPE(ctypes.HRESULT, ctypes.c_void_p, *kinds)(table[n])(obj, *args)


def make_link(path, target, arguments, icon, about):
    ole = ctypes.OleDLL("ole32")
    ole.CoInitializeEx.restype = ctypes.c_long          # al gestart in deze draad is ook goed
    started = ole.CoInitializeEx(None, 2) >= 0
    link, file = ctypes.c_void_p(), ctypes.c_void_p()
    try:
        ole.CoCreateInstance(_guid("00021401-0000-0000-C000-000000000046"), None, 1, _guid("000214F9-0000-0000-C000-000000000046"), ctypes.byref(link))
        _call(link, 20, target)                         # IShellLinkW: SetPath, SetArguments, SetDescription, SetIconLocation
        _call(link, 11, arguments)
        _call(link, 7, about)
        _call(link, 17, icon, 0)
        _call(link, 0, ctypes.cast(_guid("0000010B-0000-0000-C000-000000000046"), ctypes.c_void_p), ctypes.cast(ctypes.byref(file), ctypes.c_void_p))
        _call(file, 6, path, 1)                         # IPersistFile: Save
    finally:
        for o in (file, link):
            if o:
                ctypes.WINFUNCTYPE(ctypes.c_ulong, ctypes.c_void_p)(ctypes.cast(ctypes.cast(o, ctypes.POINTER(ctypes.c_void_p))[0], ctypes.POINTER(ctypes.c_void_p))[2])(o)
        if started:
            ole.CoUninitialize()


def switch(name, on=None, command=None):
    """Staat Free Space in Kopiëren naar? on = aan- of uitzetten; command = (programma, argumenten, icoon)."""
    p = link_path(name)
    if not p:
        return False
    if on:
        make_link(p, *command, "Stuur naar een ander toestel met Free Space")
    elif on is False and os.path.exists(p):
        os.remove(p)
    return os.path.exists(p)


# ---------------------------------------------------------------- doorgeven aan het programma dat al draait
def leave(folder, paths):
    os.makedirs(folder, exist_ok=True)
    p = os.path.join(folder, uuid.uuid4().hex)
    with open(p + ".nieuw", "w", encoding="utf-8", errors="surrogatepass") as f:
        json.dump([os.path.abspath(x.strip('"')) for x in paths if x.strip('"')], f)
    os.replace(p + ".nieuw", p + ".json")


def collect(folder):
    """Wat er klaarligt, één keer."""
    out = []
    for n in sorted(os.listdir(folder)) if os.path.isdir(folder) else []:
        p = os.path.join(folder, n)
        try:
            fresh = time.time() - os.path.getmtime(p) < OLD
            if n.endswith(".json") and fresh:
                with open(p, encoding="utf-8") as f:
                    out += [x for x in json.load(f) if isinstance(x, str) and x not in out]
            if n.endswith(".json") or not fresh:
                os.remove(p)
        except (OSError, ValueError) as e:
            print("Uit Verkenner:", e)
    return out

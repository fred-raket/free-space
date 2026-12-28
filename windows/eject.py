# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Een schijf veilig uitwerpen op Windows, zoals "Hardware veilig verwijderen". Windows beslist: staat er nog iets open op de
schijf, dan weigert het en blijft ze gewoon aangesloten. Nooit forceren."""
import ctypes
import time
from ctypes import wintypes as w

EXTERNAL = (4, 7, 12, 13)                               # FireWire, USB, SD, MMC
NONE = ctypes.c_void_p(-1).value


class GUID(ctypes.Structure):
    _fields_ = [("a", w.DWORD), ("b", w.WORD), ("c", w.WORD), ("d", ctypes.c_ubyte * 8)]


class Interface(ctypes.Structure):
    _fields_ = [("size", w.DWORD), ("guid", GUID), ("flags", w.DWORD), ("reserved", ctypes.c_void_p)]


class Info(ctypes.Structure):
    _fields_ = [("size", w.DWORD), ("guid", GUID), ("inst", w.DWORD), ("reserved", ctypes.c_void_p)]


DISK = GUID(0x53F56307, 0xB6BF, 0x11D0, (ctypes.c_ubyte * 8)(0x94, 0xF2, 0x00, 0xA0, 0xC9, 0x1E, 0xFB, 0x8B))
k = ctypes.WinDLL("kernel32", use_last_error=True)
k.CreateFileW.restype = ctypes.c_void_p
k.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, ctypes.c_void_p, w.DWORD, w.DWORD, ctypes.c_void_p]
k.DeviceIoControl.argtypes = [ctypes.c_void_p, w.DWORD, ctypes.c_void_p, w.DWORD, ctypes.c_void_p, w.DWORD, ctypes.POINTER(w.DWORD), ctypes.c_void_p]
k.CloseHandle.argtypes = [ctypes.c_void_p]


class Handle:
    """access 0 = alleen eigenschappen opvragen: dat leest niets van de schijf en vraagt geen beheerder."""
    def __init__(self, path, access=0):
        self.h = k.CreateFileW(path, access, 3, None, 3, 0, None)
        if self.h == NONE:
            raise ctypes.WinError(ctypes.get_last_error())

    def __enter__(self):
        return self

    def __exit__(self, *_):
        k.CloseHandle(self.h)

    def ask(self, code, data=b"", size=1024):
        out, n = ctypes.create_string_buffer(size), w.DWORD()
        if not k.DeviceIoControl(self.h, code, data, len(data), out, size, ctypes.byref(n), None):
            raise ctypes.WinError(ctypes.get_last_error())
        return out.raw[:n.value]


def number(path):
    """(soort toestel, nummer): gelijk voor een schijf en al haar stationsletters."""
    with Handle(path) as h:
        r = h.ask(0x2D1080)                             # IOCTL_STORAGE_GET_DEVICE_NUMBER
    return int.from_bytes(r[:4], "little"), int.from_bytes(r[4:8], "little")


def external(letter):
    """Kan deze schijf uitgeworpen worden? Een tweede schijf in de pc zelf niet."""
    try:
        with Handle("\\\\.\\" + letter) as h:
            r = h.ask(0x2D1400, bytes(12))              # IOCTL_STORAGE_QUERY_PROPERTY
        return int.from_bytes(r[28:32], "little") in EXTERNAL
    except OSError:
        return False


def device(letter):
    """Het toestel om uit te werpen: het eerste losneembare boven de schijf (het kastje aan de kabel, niet de hub)."""
    s, c = ctypes.WinDLL("setupapi", use_last_error=True), ctypes.WinDLL("cfgmgr32")
    s.SetupDiGetClassDevsW.restype = ctypes.c_void_p
    s.SetupDiGetClassDevsW.argtypes = [ctypes.c_void_p, w.LPCWSTR, ctypes.c_void_p, w.DWORD]
    s.SetupDiEnumDeviceInterfaces.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, w.DWORD, ctypes.c_void_p]
    s.SetupDiGetDeviceInterfaceDetailW.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, w.DWORD, ctypes.c_void_p, ctypes.c_void_p]
    s.SetupDiDestroyDeviceInfoList.argtypes = [ctypes.c_void_p]
    want, inst = number("\\\\.\\" + letter), None
    found = s.SetupDiGetClassDevsW(ctypes.byref(DISK), None, None, 0x12)      # aanwezig, met interface
    if found == NONE:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        i, face = 0, Interface(size=ctypes.sizeof(Interface))
        while inst is None and s.SetupDiEnumDeviceInterfaces(found, None, ctypes.byref(DISK), i, ctypes.byref(face)):
            i += 1
            buf, info = ctypes.create_string_buffer(2048), Info(size=ctypes.sizeof(Info))
            ctypes.memmove(buf, ctypes.byref(w.DWORD(8 if ctypes.sizeof(ctypes.c_void_p) == 8 else 6)), 4)
            if s.SetupDiGetDeviceInterfaceDetailW(found, ctypes.byref(face), buf, 2048, None, ctypes.byref(info)):
                try:
                    if number(ctypes.wstring_at(ctypes.addressof(buf) + 4)) == want:
                        inst = info.inst
                except OSError:
                    pass
    finally:
        s.SetupDiDestroyDeviceInfoList(found)
    node = w.DWORD(inst or 0)
    for _ in range(3):
        up, caps, n = w.DWORD(), w.DWORD(), w.DWORD(4)
        if not node.value or c.CM_Get_Parent(ctypes.byref(up), node, 0):
            break
        node = up
        if not c.CM_Get_DevNode_Registry_PropertyW(node, 0x10, None, ctypes.byref(caps), ctypes.byref(n), 0) and caps.value & 4:
            return node.value
    raise OSError("Windows kan deze schijf niet uitwerpen.")


BUSY = "Er staat nog iets open op deze schijf. Sluit programma's en mappen die ze gebruiken en probeer opnieuw."


def eject(letter):
    """Gooit OSError met de reden als het niet kan."""
    if k.GetDriveTypeW(letter + "\\") == 2:             # kaart of stick: alleen de kaart eruit, niet de kaartlezer
        with Handle("\\\\.\\" + letter, 0xC0000000) as h:
            _tries(lambda: h.ask(0x90018))              # FSCTL_LOCK_VOLUME: lukt alleen als niemand ze gebruikt
            h.ask(0x90020)                              # FSCTL_DISMOUNT_VOLUME: alles is weggeschreven
            try:
                h.ask(0x2D4804, b"\0")                  # IOCTL_STORAGE_MEDIA_REMOVAL: niet vergrendelen
                h.ask(0x2D4808)                         # IOCTL_STORAGE_EJECT_MEDIA
            except OSError:
                pass                                    # niet elke lezer kan dit, ze mag er nu toch uit
        return
    node, c = device(letter), ctypes.WinDLL("cfgmgr32")

    def go():
        why, name = w.DWORD(), ctypes.create_unicode_buffer(260)
        if c.CM_Request_Device_EjectW(w.DWORD(node), ctypes.byref(why), name, 260, 0) or why.value:
            raise OSError(BUSY)
    _tries(go)


def _tries(f):
    for i in range(4):
        try:
            return f()
        except OSError:
            if i == 3:
                raise OSError(BUSY)
            time.sleep(.7)

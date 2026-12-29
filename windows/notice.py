# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Melding rechtsonder met Aannemen en Weigeren. Een echte Windows-melding met knoppen vraagt een geïnstalleerd programma met
een eigen registratie; dit is een klein eigen venster. Het neemt de toetsen nooit over: wat je aan het typen bent, loopt door."""
import ctypes
import threading
from ctypes import wintypes as w

u, g, k = ctypes.WinDLL("user32", use_last_error=True), ctypes.WinDLL("gdi32"), ctypes.WinDLL("kernel32")
LRESULT = ctypes.c_ssize_t
PROC = ctypes.WINFUNCTYPE(LRESULT, w.HWND, w.UINT, w.WPARAM, w.LPARAM)
WIDTH, HEIGHT, EDGE = 380, 148, 12
BACK, TEXT, SOFT, LINE, ACCENT, DARK = 0x1E1C1C, 0xF7F5F5, 0xB2AEAE, 0x3C3A3A, 0xD8CD2E, 0x201A08       # kleuren als BGR
NO, YES = 1, 2


class Class(ctypes.Structure):
    _fields_ = [("style", w.UINT), ("proc", PROC), ("a", ctypes.c_int), ("b", ctypes.c_int), ("inst", w.HINSTANCE), ("icon", w.HICON),
                ("cursor", w.HANDLE), ("brush", w.HBRUSH), ("menu", w.LPCWSTR), ("name", w.LPCWSTR)]


class Paint(ctypes.Structure):
    _fields_ = [("dc", w.HDC), ("erase", w.BOOL), ("rect", w.RECT), ("a", w.BOOL), ("b", w.BOOL), ("c", ctypes.c_ubyte * 32)]


class Draw(ctypes.Structure):
    _fields_ = [("type", w.UINT), ("id", w.UINT), ("item", w.UINT), ("action", w.UINT), ("state", w.UINT), ("hwnd", w.HWND), ("dc", w.HDC),
                ("rect", w.RECT), ("data", ctypes.c_void_p)]


for f, res, args in ((u.DefWindowProcW, LRESULT, [w.HWND, w.UINT, w.WPARAM, w.LPARAM]), (u.PostMessageW, w.BOOL, [w.HWND, w.UINT, w.WPARAM, w.LPARAM]),
                     (u.CreateWindowExW, w.HWND, [w.DWORD, w.LPCWSTR, w.LPCWSTR, w.DWORD] + [ctypes.c_int] * 4 + [w.HWND, w.HMENU, w.HINSTANCE, w.LPVOID]),
                     (u.BeginPaint, w.HDC, [w.HWND, ctypes.POINTER(Paint)]), (u.EndPaint, w.BOOL, [w.HWND, ctypes.POINTER(Paint)]),
                     (u.FillRect, ctypes.c_int, [w.HDC, ctypes.POINTER(w.RECT), w.HBRUSH]), (u.LoadCursorW, w.HANDLE, [w.HINSTANCE, w.LPVOID]),
                     (u.DrawTextW, ctypes.c_int, [w.HDC, w.LPCWSTR, ctypes.c_int, ctypes.POINTER(w.RECT), w.UINT]), (u.DestroyWindow, w.BOOL, [w.HWND]),
                     (u.SetWindowPos, w.BOOL, [w.HWND, w.HWND] + [ctypes.c_int] * 4 + [w.UINT]), (u.SetWindowRgn, ctypes.c_int, [w.HWND, w.HRGN, w.BOOL]),
                     (u.GetDC, w.HDC, [w.HWND]), (u.ReleaseDC, ctypes.c_int, [w.HWND, w.HDC]), (g.GetDeviceCaps, ctypes.c_int, [w.HDC, ctypes.c_int]),
                     (g.CreateSolidBrush, w.HBRUSH, [w.COLORREF]), (g.CreateRoundRectRgn, w.HRGN, [ctypes.c_int] * 6), (g.SelectObject, w.HGDIOBJ, [w.HDC, w.HGDIOBJ]),
                     (g.DeleteObject, w.BOOL, [w.HGDIOBJ]), (g.SetTextColor, w.COLORREF, [w.HDC, w.COLORREF]), (g.SetBkMode, ctypes.c_int, [w.HDC, ctypes.c_int]),
                     (g.CreateFontW, w.HFONT, [ctypes.c_int] * 5 + [w.DWORD] * 8 + [w.LPCWSTR]), (k.GetModuleHandleW, w.HMODULE, [w.LPCWSTR])):
    f.restype, f.argtypes = res, args


def clean(text):
    """De naam komt van een ander toestel: geen regeleindes of tekens die de leesrichting omkeren."""
    return "".join(c if c.isprintable() else " " for c in str(text))


class Notice:
    """Eén vraag tegelijk. done(True), done(False), of done(None) bij een klik op de melding zelf; niets bij close()."""
    def __init__(self):
        self.lock, self.hwnd, self.turn = threading.Lock(), None, 0
        self.proc = PROC(self._proc)                    # moet blijven bestaan zolang er vensters zijn
        self.name = f"FreeSpaceMelding{id(self)}"
        self.registered = False

    def ask(self, title, body, done):
        """True als de melding er staat."""
        self.close()
        up, ok = threading.Event(), []
        with self.lock:
            self.turn += 1
            turn = self.turn
        threading.Thread(target=self._run, args=(turn, clean(title), clean(body), done, up, ok), daemon=True).start()
        up.wait(5)
        return bool(ok)

    def close(self):
        with self.lock:
            self.turn += 1
            if self.hwnd:
                u.PostMessageW(self.hwnd, 0x10, 0, 0)   # WM_CLOSE

    def _run(self, turn, title, body, done, up, ok):
        fonts = []
        try:
            inst = k.GetModuleHandleW(None)
            if not self.registered:
                c = Class(0x20000, self.proc, 0, 0, inst, None, u.LoadCursorW(None, 32512), None, None, self.name)      # CS_DROPSHADOW
                self.registered = bool(u.RegisterClassW(ctypes.byref(c)))
            dc = u.GetDC(None)
            z = g.GetDeviceCaps(dc, 88) / 96            # schaal van het scherm
            u.ReleaseDC(None, dc)
            px = lambda n: round(n * z)
            area = w.RECT()
            u.SystemParametersInfoW(0x30, 0, ctypes.byref(area), 0)                 # zonder de taakbalk
            fonts = [g.CreateFontW(-px(n), 0, 0, 0, weight, 0, 0, 0, 1, 0, 0, 5, 0, "Segoe UI") for n, weight in ((12, 400), (15, 600), (13, 400))]
            # TOPMOST, TOOLWINDOW (niet in de taakbalk), NOACTIVATE (pakt de toetsen niet af)
            h = u.CreateWindowExW(0x08000088, self.name, title, 0x82000000, area.right - px(WIDTH + EDGE), area.bottom - px(HEIGHT + EDGE),
                                  px(WIDTH), px(HEIGHT), None, None, inst, None)
            if not h:
                return
            self.look = (title, body, fonts, px)
            self.answer, self.chosen = None, False
            for n, text, x in ((NO, "Weigeren", WIDTH - 236), (YES, "Aannemen", WIDTH - 124)):
                u.CreateWindowExW(0, "BUTTON", text, 0x5000000B, px(x), px(HEIGHT - 46), px(108), px(32), h, n, inst, None)      # zelf getekend
            u.SetWindowRgn(h, g.CreateRoundRectRgn(0, 0, px(WIDTH) + 1, px(HEIGHT) + 1, px(14), px(14)), False)
            with self.lock:
                if turn != self.turn:                   # intussen al niet meer nodig
                    u.DestroyWindow(h)
                    ok.append(1)
                    return
                self.hwnd = h
            u.SetWindowPos(h, w.HWND(-1), 0, 0, 0, 0, 0x53)                         # tonen zonder te activeren
            u.MessageBeep(0x40)
            ok.append(1)
            up.set()
            m = w.MSG()
            while u.GetMessageW(ctypes.byref(m), None, 0, 0) > 0:
                u.TranslateMessage(ctypes.byref(m))
                u.DispatchMessageW(ctypes.byref(m))
            if self.chosen:
                threading.Thread(target=done, args=(self.answer,), daemon=True).start()
        except Exception as e:                          # dan toont het programma gewoon zijn venster
            print("Melding:", e)
        finally:
            for f in fonts:
                g.DeleteObject(f)
            up.set()

    def _text(self, dc, font, color, box, text, how):
        old = g.SelectObject(dc, font)
        g.SetTextColor(dc, color)
        g.SetBkMode(dc, 1)
        u.DrawTextW(dc, text, -1, ctypes.byref(box), how | 0x800)                   # NOPREFIX: een & is een &
        g.SelectObject(dc, old)

    def _fill(self, dc, box, color):
        b = g.CreateSolidBrush(color)
        u.FillRect(dc, ctypes.byref(box), b)
        g.DeleteObject(b)

    def _proc(self, h, msg, a, b):
        if msg == 0x21:                                 # WM_MOUSEACTIVATE: klikken zonder het venster actief te maken
            return 3
        if msg == 0x0F:
            title, body, fonts, px = self.look
            p = Paint()
            dc = u.BeginPaint(h, ctypes.byref(p))
            self._fill(dc, w.RECT(0, 0, px(WIDTH), px(HEIGHT)), LINE)
            self._fill(dc, w.RECT(1, 1, px(WIDTH) - 1, px(HEIGHT) - 1), BACK)
            self._text(dc, fonts[0], ACCENT, w.RECT(px(16), px(11), px(WIDTH - 16), px(28)), "Free Space", 0)
            self._text(dc, fonts[1], TEXT, w.RECT(px(16), px(29), px(WIDTH - 16), px(52)), title, 0x8020)                 # één regel, … als het te lang is
            self._text(dc, fonts[2], SOFT, w.RECT(px(16), px(54), px(WIDTH - 16), px(94)), body, 0xA010)
            u.EndPaint(h, ctypes.byref(p))
            return 0
        if msg == 0x2B:                                 # WM_DRAWITEM
            d = ctypes.cast(b, ctypes.POINTER(Draw)).contents
            yes = d.id == YES
            self._fill(d.dc, d.rect, (0xB0A625 if d.state & 1 else ACCENT) if yes else (0x2C2A2A if d.state & 1 else LINE))
            self._text(d.dc, self.look[2][2], DARK if yes else TEXT, d.rect, "Aannemen" if yes else "Weigeren", 0x25)
            return 1
        if msg == 0x111 and a & 0xFFFF in (NO, YES) or msg == 0x202:                # een knop, of ernaast geklikt
            if not self.chosen:
                self.answer, self.chosen = (None if msg == 0x202 else a & 0xFFFF == YES), True
                u.DestroyWindow(h)
            return 0
        if msg == 2:                                    # WM_DESTROY
            with self.lock:
                if self.hwnd == h:
                    self.hwnd = None
            u.PostQuitMessage(0)
            return 0
        return u.DefWindowProcW(h, msg, a, b)

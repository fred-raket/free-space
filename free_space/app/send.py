# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Bestanden sturen naar een ander toestel op hetzelfde netwerk, volgens het LocalSend-protocol v2
(https://github.com/localsend/protocol). Werkt met Free Space en met LocalSend.

- Alleen de Python-standaardbibliotheek, dus ook in FreeSpace.exe.
- Altijd versleuteld (TLS, eigen certificaat). Een toestel dat niet versleutelt, weigeren we.
- Ontvangen: eerst naar een verborgen map op dezelfde schijf, teruglezen en vergelijken, dan pas op zijn plek.
  Er wordt nooit iets overschreven.
- Tussen twee Free Spaces stuurt de ontvanger het controlegetal van wat op zijn schijf staat terug, en vergelijkt
  de verzender dat met wat hij gelezen heeft. Zo moet een bestand maar één keer gelezen worden.
"""
import base64
import datetime
import hashlib
import hmac
import http.client
import json
import mmap
import os
import re
import secrets
import select
import shutil
import socket
import ssl
import struct
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlparse

GROUP, PORT = "224.0.0.167", 53317
API = "/api/localsend/v2/"
BLOCK = 1 << 20
SMALL, TOGETHER = 4 << 20, 8            # bestanden kleiner dan 4 MB gaan met acht tegelijk
MAX_JSON = 64 << 20
TMP = ".freespace-ontvangst"
SKIP = {".ds_store", "thumbs.db", "desktop.ini", ".localized"}


# ---------------------------------------------------------------- certificaat (P-256, zelf ondertekend)
_P = 0xffffffff00000001000000000000000000000000ffffffffffffffffffffffff
_N = 0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551
_G = (0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296,
      0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5)


def _add(a, b):
    if a is None or b is None:
        return b if a is None else a
    if a[0] == b[0]:
        if (a[1] + b[1]) % _P == 0:
            return None
        m = (3 * a[0] * a[0] - 3) * pow(2 * a[1], -1, _P)
    else:
        m = (b[1] - a[1]) * pow(b[0] - a[0], -1, _P)
    x = (m * m - a[0] - b[0]) % _P
    return x, (m * (a[0] - x) - a[1]) % _P


def _mul(k):
    r, q = None, _G
    while k:
        if k & 1:
            r = _add(r, q)
        q, k = _add(q, q), k >> 1
    return r


def _der(tag, *parts):
    b = b"".join(parts)
    n = len(b)
    size = bytes([n]) if n < 128 else (lambda s: bytes([128 | len(s)]) + s)(n.to_bytes((n.bit_length() + 7) // 8, "big"))
    return bytes([tag]) + size + b


def _int(v):
    return _der(2, v.to_bytes(v.bit_length() // 8 + 1, "big"))


def _pem(kind, der):
    b = base64.b64encode(der).decode()
    return f"-----BEGIN {kind}-----\n" + "\n".join(b[i:i + 64] for i in range(0, len(b), 64)) + f"\n-----END {kind}-----\n"


def make_cert():
    """(sleutel, certificaat) als PEM. De sleutel wordt één keer gemaakt en ondertekent alleen haar eigen certificaat."""
    curve, sig_alg = bytes.fromhex("06082a8648ce3d030107"), _der(0x30, bytes.fromhex("06082a8648ce3d040302"))
    d = secrets.randbelow(_N - 1) + 1
    x, y = _mul(d)
    pub = _der(3, b"\0\4" + x.to_bytes(32, "big") + y.to_bytes(32, "big"))
    name = _der(0x30, _der(0x31, _der(0x30, bytes.fromhex("0603550403"), _der(12, b"Free Space User"))))
    now = datetime.datetime.now(datetime.timezone.utc)
    when = [_der(0x17, (now + datetime.timedelta(days=n)).strftime("%y%m%d%H%M%SZ").encode()) for n in (-1, 3650)]
    tbs = _der(0x30, _der(0xa0, _int(2)), _int(secrets.randbits(120) | 1), sig_alg, name, _der(0x30, *when), name,
               _der(0x30, _der(0x30, bytes.fromhex("06072a8648ce3d0201"), curve), pub))
    z = int.from_bytes(hashlib.sha256(tbs).digest(), "big")
    r = s = 0
    while not r or not s:
        k = secrets.randbelow(_N - 1) + 1
        r = _mul(k)[0] % _N
        s = pow(k, -1, _N) * (z + r * d) % _N
    cert = _der(0x30, tbs, sig_alg, _der(3, b"\0" + _der(0x30, _int(r), _int(s))))
    key = _der(0x30, _int(1), _der(4, d.to_bytes(32, "big")), _der(0xa0, curve), _der(0xa1, pub))
    return _pem("EC PRIVATE KEY", key), _pem("CERTIFICATE", cert)


# ---------------------------------------------------------------- namen en schijf
_RESERVED = re.compile(r"^(con|prn|aux|nul|conin\$|conout\$|com[\d¹²³]|lpt[\d¹²³]) *(\.|$)", re.I)


def long_path(path):
    """Windows weigert paden vanaf 260 tekens, behalve met \\\\?\\ ervoor. Elders verandert er niets."""
    if sys.platform != "win32" or path.startswith("\\\\?\\"):
        return path
    path = os.path.abspath(path)
    return "\\\\?\\UNC" + path[1:] if path.startswith("\\\\") else "\\\\?\\" + path


def _short(path):
    """Zonder dat voorvoegsel, om te tonen."""
    if sys.platform != "win32" or not path.startswith("\\\\?\\"):
        return path
    return "\\" + path[7:] if path.startswith("\\\\?\\UNC\\") else path[4:]


def safe_parts(name, windows=sys.platform == "win32"):
    """Naam van de verzender > veilige delen van een pad. Kan nooit buiten de gekozen map uitkomen.
    Namen die Windows niet aankan, worden alleen op Windows aangepast."""
    out = []
    for p in str(name).replace("\\", "/").split("/"):
        p = re.sub(r"[\x00-\x1f]", "_", p.encode("utf-8", "replace").decode())
        if windows:
            p = re.sub(r'[<>:"|?*]', "_", p).rstrip(". ")
        if p.strip(". ") == "" or p in ("", ".", ".."):
            continue
        if windows and _RESERVED.match(p):
            p = "_" + p
        while len(p.encode()) > 240:
            stem, ext = os.path.splitext(p)
            p = stem[:-1] + ext if len(stem) > 1 else p[:60]
        out.append(p)
    return out or ["bestand"]


def _numbered(path):
    yield path
    stem, ext = os.path.splitext(path)
    for n in range(2, 10000):
        yield f"{stem} {n}{ext}"


def new_folder(path):
    for p in _numbered(path):
        try:
            os.mkdir(p)
            return p
        except FileExistsError:
            continue
    raise OSError("geen vrije naam")


def place(tmp, path):
    """Zet een gecontroleerd bestand op zijn plek. Bestaat de naam al, dan komt er een nummer achter."""
    for p in _numbered(path):
        try:
            os.close(os.open(p, os.O_CREAT | os.O_EXCL | os.O_WRONLY))      # de naam is nu van ons
        except FileExistsError:
            continue
        except PermissionError:
            if os.path.isdir(p):                        # Windows zegt dit als er een map met die naam staat
                continue
            raise
        try:
            os.replace(tmp, p)
        except OSError:
            os.unlink(p)
            raise
        return p
    raise OSError("geen vrije naam")


def _no_cache(f):
    """Van de schijf zelf lezen, niet uit het geheugen."""
    try:
        if sys.platform == "darwin":
            import fcntl
            fcntl.fcntl(f.fileno(), 48, 1)               # F_NOCACHE
        elif hasattr(os, "posix_fadvise"):
            os.posix_fadvise(f.fileno(), 0, 0, os.POSIX_FADV_DONTNEED)
    except OSError:
        pass


def _open_unbuffered(path):
    """Windows: openen met FILE_FLAG_NO_BUFFERING, dan komt elke byte van de schijf. None als de schijf dat niet kan."""
    import ctypes
    import msvcrt
    from ctypes import wintypes as w
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.CreateFileW.argtypes = [w.LPCWSTR, w.DWORD, w.DWORD, w.LPVOID, w.DWORD, w.DWORD, w.HANDLE]
    k.CreateFileW.restype = w.HANDLE
    # lezen, delen met iedereen, moet bestaan, NO_BUFFERING | SEQUENTIAL_SCAN
    hd = k.CreateFileW(long_path(path), 0x80000000, 7, None, 3, 0x20000000 | 0x08000000, None)
    if hd == w.HANDLE(-1).value:
        if ctypes.get_last_error() == 87:               # ERROR_INVALID_PARAMETER: niet ondersteund
            return None
        raise ctypes.WinError(ctypes.get_last_error())
    return os.fdopen(msvcrt.open_osfhandle(hd, os.O_RDONLY | os.O_BINARY), "rb", buffering=0)


def disk_hash(path):
    h = hashlib.sha256()
    f = _open_unbuffered(path) if sys.platform == "win32" else None
    if f:
        with f, mmap.mmap(-1, BLOCK) as m, memoryview(m) as v:      # mmap: het geheugen moet op een sectorgrens beginnen
            done = 0
            while True:
                n = f.readinto(m)
                h.update(v[:n])
                done += n
                if n < BLOCK:                           # einde; verder lezen mag niet meer vanaf hier
                    if done != os.fstat(f.fileno()).st_size:
                        raise OSError("bestand niet volledig teruggelezen")
                    return h.hexdigest()
    with open(path, "rb", buffering=0) as f:
        _no_cache(f)
        while True:
            b = f.read(BLOCK)
            if not b:
                return h.hexdigest()
            h.update(b)


def collect(paths):
    """Bestanden en mappen > [(pad, naam bij de ontvanger, grootte, datum)]. Koppelingen worden niet gevolgd."""
    out = []
    for top in paths:
        top = long_path(os.path.abspath(top))
        base = os.path.dirname(top)
        if os.path.isdir(top):
            for d, dirs, files in os.walk(top):
                dirs.sort()
                out += [os.path.join(d, f) for f in sorted(files)]
        else:
            out.append(top)
        out = [o if isinstance(o, tuple) else (o, os.path.relpath(o, base).replace(os.sep, "/")) for o in out]
    res = []
    for p, n in out:
        low = os.path.basename(p).lower()
        if low in SKIP or low.startswith("._") or os.path.islink(p) or not os.path.isfile(p):
            continue
        st = os.stat(p)
        res.append((p, n, st.st_size, st.st_mtime))
    return res


# ---------------------------------------------------------------- het toestel zelf
class SendError(Exception):
    pass


def _plain(text, most):
    """Een naam van een ander toestel: één gewone regel, zonder tekens die de leesrichting omkeren."""
    return "".join(c if c.isprintable() else " " for c in str(text or "")).strip()[:most]


class Node:
    """Eén toestel op het netwerk.
    ask(verzoek) wordt gevraagd bij elk binnenkomend verzoek en geeft de map terug, of None om te weigeren.
    verzoek = {alias, model, ip, files: [{name, size}], total}"""

    def __init__(self, folder, alias, ask=None, port=PORT, multicast_port=PORT, on_done=None):
        self.alias, self.ask, self.on_done = alias, ask, on_done
        self.multicast_port = multicast_port
        self._lock = threading.Lock()
        self._peers = {}
        self._session = None
        self._busy = threading.Lock()
        self._stop = threading.Event()
        self._answered = {}
        os.makedirs(folder, exist_ok=True)
        self.keyfile = os.path.join(folder, "toestel.pem")
        if not os.path.exists(self.keyfile):
            key, cert = make_cert()
            tmp = self.keyfile + ".nieuw"
            with os.fdopen(os.open(tmp, os.O_CREAT | os.O_TRUNC | os.O_WRONLY, 0o600), "w") as f:
                f.write(key + cert)
            os.replace(tmp, self.keyfile)
        with open(self.keyfile, encoding="ascii") as f:
            pem = f.read()
        self.fingerprint = hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem[pem.index("-----BEGIN CERT"):])).hexdigest()
        self._tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self._tls.minimum_version = ssl.TLSVersion.TLSv1_2
        self._tls.load_cert_chain(self.keyfile)
        self._out = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        self._out.check_hostname = False
        self._out.verify_mode = ssl.CERT_NONE           # eigen certificaten: we vergelijken zelf de vingerafdruk
        self._out.minimum_version = ssl.TLSVersion.TLSv1_2
        self._out.load_cert_chain(self.keyfile)
        # draait LocalSend al op dit toestel, dan is de gewone poort bezet: een andere mag ook, we melden ze zelf
        for p in [port] + ([0] if port else []):
            try:
                self._srv = _Server(("0.0.0.0", p), self)
                break
            except OSError:
                if not p:
                    raise
        self.port = self._srv.server_address[1]
        self._srv.socket.setblocking(False)
        self._udp = None
        self._known = None
        self._poke, self._poked = socket.socketpair()   # om het luisteren te laten stoppen

    def info(self, **more):
        model = {"darwin": "Mac", "win32": "Windows"}.get(sys.platform, "Linux")
        return dict({"alias": self.alias, "version": "2.0", "deviceModel": model, "deviceType": "desktop",
                     "fingerprint": self.fingerprint, "port": self.port, "protocol": "https", "download": False,
                     "freeSpace": True}, **more)

    def start(self):
        try:
            u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if hasattr(socket, "SO_REUSEPORT"):
                u.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
            u.bind(("", self.multicast_port))
            u.setblocking(False)
            self._udp = u
            self._join()
        except OSError:
            self._udp = None                            # zonder: andere toestellen kunnen ons nog via hun adres vinden
        self._thread = threading.Thread(target=self._listen, daemon=True)
        self._thread.start()
        self.announce()
        return self

    def stop(self):
        self._stop.set()
        self._poke.send(b"x")
        self._thread.join(5)
        for s in (self._srv, self._udp, self._poke, self._poked):
            if s:
                s.server_close() if s is self._srv else s.close()

    # -------------------------------------------------------- toestellen vinden
    @staticmethod
    def addresses():
        found = set()
        try:
            found.update(socket.gethostbyname_ex(socket.gethostname())[2])
        except OSError:
            pass
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            try:
                s.connect(("192.0.2.1", 9))             # verstuurt niets, toont alleen langs welk adres we buitengaan
                found.add(s.getsockname()[0])
            except OSError:
                pass
        return sorted(a for a in found if not a.startswith("127.")) or ["127.0.0.1"]

    def refresh(self):
        """Af en toe, als er niets te doen is: is het netwerk veranderd? Verstuurt anders niets. Wie zoekt, meldt zichzelf en krijgt antwoord."""
        if self.addresses() != self._known:
            self.announce()
        elif self._udp:
            self._join()

    def _join(self):
        self._known = self.addresses()
        for a in self._known:
            try:
                self._udp.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, struct.pack("4s4s", socket.inet_aton(GROUP), socket.inet_aton(a)))
            except OSError:
                pass                                    # al lid

    def announce(self, answer=False):
        msg = json.dumps(self.info(announce=not answer)).encode()
        if self._udp and not answer:
            self._join()                                # na een ander netwerk (wifi > kabel) opnieuw lid worden
        for a in self.addresses():
            try:
                with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(a))
                    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 1)
                    s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_LOOP, 1)
                    s.sendto(msg, (GROUP, self.multicast_port))
            except OSError:
                pass

    def _listen(self):
        """Slaapt tot er echt iets binnenkomt, zonder klok: zo kost het geen batterij om altijd bereikbaar te zijn."""
        while not self._stop.is_set():
            try:
                ready = select.select([s for s in (self._srv, self._udp, self._poked) if s], [], [])[0]
                if self._srv in ready:
                    self._srv._handle_request_noblock()     # elke verbinding krijgt haar eigen draad
                if self._udp not in ready:
                    continue
                data, (ip, _) = self._udp.recvfrom(65535)
                d = json.loads(data)
            except BlockingIOError:
                continue
            except OSError:
                if self._stop.is_set():
                    return
                time.sleep(.2)
                continue
            except ValueError:
                continue
            if not self.seen(ip, d) or not d.get("announce", d.get("announcement")):
                continue
            now = time.time()
            if now - self._answered.get(ip, 0) < 1 or len(self._answered) > 500:
                self._answered = {k: v for k, v in self._answered.items() if now - v < 5}
                continue
            self._answered[ip] = now
            threading.Thread(target=self._reply, args=(ip, d), daemon=True).start()

    def _reply(self, ip, d):
        try:
            self._call({"ip": ip, "port": int(d["port"]), "fingerprint": d["fingerprint"]}, "register", self.info(), timeout=4)
        except (OSError, SendError, ValueError, KeyError, http.client.HTTPException):
            self.announce(answer=True)

    def seen(self, ip, d):
        """Een toestel onthouden. False als het onszelf is of niet versleutelt."""
        if not isinstance(d, dict):
            return False
        fp = str(d.get("fingerprint") or "").lower()
        if not fp or fp == self.fingerprint or d.get("protocol", "https") != "https":
            return False
        try:
            port = int(d.get("port") or PORT)
        except (TypeError, ValueError):
            return False
        with self._lock:
            if len(self._peers) > 500:
                self._peers.clear()
            self._peers[fp] = {"id": fp, "alias": _plain(d.get("alias"), 80) or "Onbekend", "model": _plain(d.get("deviceModel"), 40),
                               "type": str(d.get("deviceType") or "")[:20], "ip": ip, "port": port, "fingerprint": fp,
                               "freeSpace": d.get("freeSpace") is True, "seen": time.time()}
        return True

    def peers(self, max_age=300):
        with self._lock:
            return sorted((dict(p) for p in self._peers.values() if time.time() - p["seen"] < max_age), key=lambda p: p["alias"].lower())

    def find(self, ip, port=PORT):
        """Een toestel rechtstreeks via zijn adres zoeken (als het netwerk zoeken tegenhoudt)."""
        conn = http.client.HTTPSConnection(ip, port, timeout=5, context=self._out)
        try:
            conn.connect()
            fp = hashlib.sha256(conn.sock.getpeercert(True)).hexdigest()
            conn.request("POST", API + "register", json.dumps(self.info()), {"Content-Type": "application/json"})
            r = conn.getresponse()
            d = json.loads(r.read(MAX_JSON))
        finally:
            conn.close()
        d.update(fingerprint=fp, port=port, protocol="https")
        self.seen(ip, d)
        return self._peers.get(fp)

    # -------------------------------------------------------- versturen
    def _connect(self, peer, timeout):
        c = http.client.HTTPSConnection(peer["ip"], peer["port"], timeout=timeout, context=self._out, blocksize=BLOCK)
        c.connect()
        fp = hashlib.sha256(c.sock.getpeercert(True) or b"").hexdigest()
        if not hmac.compare_digest(fp, str(peer["fingerprint"]).lower()):
            c.close()
            raise SendError("Op dit adres zit een ander toestel dan verwacht")
        return c

    def _call(self, peer, path, body=None, timeout=10):
        c = self._connect(peer, timeout)
        try:
            c.request("POST", API + path, json.dumps(body) if body is not None else b"", {"Content-Type": "application/json"})
            r = c.getresponse()
            raw = r.read(MAX_JSON)
            return r.status, (json.loads(raw) if raw[:1] in (b"{", b"[") else {})
        finally:
            c.close()

    def send(self, peer, paths, progress=None, cancelled=lambda: False, wait=180, project=None):
        """Stuurt bestanden en mappen. Geeft {sent, failed: [(naam, reden)], checked} terug.
        checked = elk bestand is bij de ontvanger van de schijf teruggelezen en gelijk.
        project = {name, folder}: uit welk project het komt, alleen voor een andere Free Space."""
        items = collect(paths)
        if not items:
            raise SendError("Er is niets om te sturen")
        files, by = {}, {}
        for i, (p, n, size, mt) in enumerate(items):
            f = {"id": str(i), "fileName": n, "size": size, "fileType": "application/octet-stream",
                 "metadata": {"modified": datetime.datetime.fromtimestamp(mt, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")}}
            if not peer.get("freeSpace"):               # LocalSend kijkt na met een controlegetal vooraf
                if cancelled():
                    raise SendError("Gestopt")
                f["sha256"] = disk_hash(p)
            files[str(i)], by[str(i)] = f, (p, n, size)
        body = {"info": self.info(), "files": files}
        if project and peer.get("freeSpace"):
            body["freeSpaceProject"] = project
        code, r = self._call(peer, "prepare-upload", body, timeout=wait)
        if code == 204:
            return {"sent": 0, "failed": [], "checked": False}
        if code != 200:
            raise SendError({403: "Geweigerd door de ontvanger", 409: "De ontvanger is al iets aan het ontvangen",
                             401: "De ontvanger vraagt een pincode", 507: "Te weinig plaats bij de ontvanger"}.get(code, f"De ontvanger antwoordt met fout {code}"))
        sid, tokens = r["sessionId"], r["files"]
        total, passed, lock = sum(by[k][2] for k in tokens), {}, threading.Lock()
        stop = threading.Event()
        halted = lambda: stop.is_set() or cancelled()

        def one(k):
            """(reden van mislukken of None, teruggelezen en gelijk)"""
            p, n, size = by[k]

            def step(b):
                with lock:
                    passed[k] = b
                    if progress:
                        progress(sum(passed.values()) + before[0], total, n)
            err = None
            for attempt in range(2):
                if halted():
                    return "Gestopt", False
                try:
                    return None, self._put(peer, sid, k, tokens[k], p, size, step, halted)
                except (OSError, http.client.HTTPException, SendError) as e:
                    err = str(e) or type(e).__name__
            return err, False

        # Elk bestand is een eigen verzoek, en op wifi duurt een antwoord al snel 100 ms: kleine bestanden gaan samen.
        # Grote één voor één, zodat een harde schijf niet heen en weer moet springen.
        before, sent, failed, checked = [0], 0, [], True
        groups, small = [], []
        for k in tokens:
            if by[k][2] < SMALL:
                small.append(k)
            if by[k][2] >= SMALL or len(small) == 64:
                groups += [small] * bool(small) + [[k]] * (by[k][2] >= SMALL)
                small = []
        groups += [small] * bool(small)
        with ThreadPoolExecutor(TOGETHER) as pool:
            for g in groups:
                try:
                    for k, (err, ok) in zip(g, pool.map(one, g)):
                        checked = checked and ok
                        if err:
                            failed.append((by[k][1], err))
                        else:
                            sent += 1
                except BaseException:                   # bv. een fout in progress: de andere niet laten doorlopen
                    stop.set()
                    raise
                if cancelled():
                    try:
                        self._call(peer, "cancel?" + urlencode({"sessionId": sid}), timeout=5)
                    except (OSError, SendError, ValueError, http.client.HTTPException):
                        pass
                    raise SendError("Gestopt")
                with lock:
                    before[0] += sum(by[k][2] for k in g)
                    passed.clear()
        failed += [(by[k][1], "niet aangenomen door de ontvanger") for k in by if k not in tokens]
        if failed:                                      # de ontvanger wacht anders op de rest
            try:
                self._call(peer, "cancel?" + urlencode({"sessionId": sid}), timeout=5)
            except (OSError, SendError, ValueError, http.client.HTTPException):
                pass
        return {"sent": sent, "failed": failed, "checked": checked and not failed}

    def _put(self, peer, sid, fid, token, path, size, progress, cancelled):
        h = hashlib.sha256()
        with open(path, "rb", buffering=0) as f:
            c = self._connect(peer, 60)
            try:
                c.putrequest("POST", API + "upload?" + urlencode({"sessionId": sid, "fileId": fid, "token": token}))
                c.putheader("Content-Type", "application/octet-stream")
                c.putheader("Content-Length", str(size))
                c.endheaders()
                left = size
                while left:
                    if cancelled():
                        raise SendError("Gestopt")
                    b = f.read(min(BLOCK, left))
                    if not b:
                        raise SendError("Het bestand is korter geworden tijdens het sturen")
                    h.update(b)
                    c.sock.sendall(b)
                    left -= len(b)
                    progress(size - left)
                c.sock.settimeout(600)                  # de ontvanger leest een groot bestand eerst nog terug
                r = c.getresponse()
                raw = r.read(MAX_JSON)
                if r.status != 200:
                    raise SendError("De kopie is niet gelijk aan het origineel" if r.status == 422 else f"De ontvanger antwoordt met fout {r.status}")
                got = json.loads(raw).get("sha256") if raw[:1] == b"{" else None
                if got and got != h.hexdigest():
                    raise SendError("De kopie is niet gelijk aan het origineel")
                return bool(got)
            finally:
                c.close()

    # -------------------------------------------------------- ontvangen
    def prepare(self, ip, body):
        """(code, antwoord) voor een nieuw verzoek. Blijft wachten tot de gebruiker kiest."""
        info, files = body.get("info"), body.get("files")
        if not isinstance(info, dict) or not isinstance(files, dict) or not files or len(files) > 200000:
            return 400, None
        todo = {}
        for k, f in files.items():
            if not isinstance(f, dict) or type(f.get("size")) is not int or f["size"] < 0:
                return 400, None
            todo[str(k)] = {"parts": safe_parts(f.get("fileName")), "size": f["size"], "sha256": str(f.get("sha256") or "").lower(),
                            "mtime": _when(f.get("metadata")), "token": secrets.token_urlsafe(18), "state": "wacht"}
        if not self._busy.acquire(blocking=False):
            return 409, None
        try:
            if self._session and not self._session.over():
                return 409, None
            total = sum(f["size"] for f in todo.values())
            dest = self.ask and self.ask({"alias": _plain(info.get("alias"), 80) or "Onbekend", "model": _plain(info.get("deviceModel"), 40), "ip": ip,
                                          "files": [{"name": "/".join(f["parts"]), "size": f["size"]} for f in todo.values()], "total": total, "project": _project(body.get("freeSpaceProject"))})
            if not dest:
                return 403, None
            if shutil.disk_usage(dest).free < total + (200 << 20):
                return 507, None
            self._session = _Session(ip, dest, todo, self.on_done)
        finally:
            self._busy.release()
        return 200, {"sessionId": self._session.id, "files": {k: f["token"] for k, f in todo.items()}}


def _project(d):
    """Projectnaam en map van de verzender. Alleen om mee te zoeken, nooit om een pad van te maken."""
    if not isinstance(d, dict) or not isinstance(d.get("name"), str) or not isinstance(d.get("folder"), str) or not 0 < len(d["name"]) <= 255:
        return None
    return {"name": d["name"], "folder": d["folder"][:1000]}


def _when(meta):
    try:
        t = datetime.datetime.fromisoformat(re.sub(r"\.\d+", "", str(meta["modified"])).replace("Z", "+00:00"))
        return min(max(t.timestamp(), 0), time.time() + 86400)
    except (TypeError, KeyError, ValueError, OverflowError):
        return None


class _Session:
    def __init__(self, ip, dest, files, on_done):
        self.id, self.ip, self.dest, self.files, self.on_done = secrets.token_urlsafe(18), ip, long_path(dest), files, on_done
        self.lock, self.active, self.last, self.ended = threading.Lock(), 0, time.time(), False
        self.tops, self.placed = {}, []
        self.tmp = os.path.join(self.dest, TMP, self.id)
        os.makedirs(self.tmp)

    def over(self):
        with self.lock:
            idle = not self.active and time.time() - self.last > 120
        if idle:
            self.end()
        return self.ended

    def end(self):
        with self.lock:
            if self.ended:
                return
            self.ended = True
            left = [("/".join(f["parts"])) for f in self.files.values() if f["state"] != "klaar"]
        self.clean()
        if self.on_done:
            self.on_done({"placed": list(self.placed), "missing": left})

    def clean(self):
        """Alleen onze eigen halve bestanden."""
        shutil.rmtree(self.tmp, ignore_errors=True)
        try:
            os.rmdir(os.path.dirname(self.tmp))
        except OSError:
            pass

    def target(self, parts):
        """Plek van een bestand. De bovenste map is per verzending altijd nieuw, dus nooit door elkaar met wat er al staat."""
        if len(parts) == 1:
            return os.path.join(self.dest, parts[0])
        with self.lock:
            if parts[0] not in self.tops:
                self.tops[parts[0]] = new_folder(os.path.join(self.dest, parts[0]))
            d = os.path.join(self.tops[parts[0]], *parts[1:-1])
            os.makedirs(d, exist_ok=True)
        return os.path.join(d, parts[-1])

    def receive(self, fid, token, read):
        """read(n) geeft de volgende bytes. Geeft (code, controlegetal) terug."""
        f = self.files.get(fid)
        with self.lock:
            if self.ended or not f or not hmac.compare_digest(f["token"].encode(), str(token).encode()):
                return 403, None
            if f["state"] != "wacht":
                return 409, None
            f["state"] = "bezig"
            self.active += 1
        tmp = os.path.join(self.tmp, secrets.token_hex(8))
        ok = False
        try:
            h, n = hashlib.sha256(), 0
            with open(tmp, "wb", buffering=0) as o:
                while True:
                    b = read(BLOCK)
                    if not b:
                        break
                    n += len(b)
                    if n > f["size"] or self.ended:
                        return 400, None
                    h.update(b)
                    v = memoryview(b)
                    while v:
                        v = v[o.write(v):]
                os.fsync(o.fileno())
            if n != f["size"]:
                return 400, None
            got = disk_hash(tmp)
            if got != h.hexdigest() or (f["sha256"] and f["sha256"] != got):
                return 422, None
            if f["mtime"]:
                os.utime(tmp, (f["mtime"], f["mtime"]))
            with self.lock:
                if self.ended:
                    return 403, None
            self.placed.append(_short(place(tmp, self.target(f["parts"]))))
            ok = True
            return 200, got
        finally:
            with self.lock:
                f["state"] = "klaar" if ok else "wacht"
                self.active -= 1
                self.last = time.time()
                all_done = all(x["state"] == "klaar" for x in self.files.values())
            if not ok:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass
                if self.ended:                          # op Windows kan een open bestand bij het stoppen nog niet weg
                    self.clean()
            if all_done:
                self.end()


class _Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = sys.platform != "win32"       # op Windows zou een tweede programma de poort dan kunnen delen

    def __init__(self, addr, node):
        self.node = node
        super().__init__(addr, _Handler)

    def handle_error(self, request, client_address):
        pass                                            # verbroken verbindingen zijn gewoon


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    _read = None

    def setup(self):
        self.request.settimeout(60)
        self.request = self.server.node._tls.wrap_socket(self.request, server_side=True)     # hier, zodat een trage verbinding niemand ophoudt
        super().setup()

    def finish(self):
        """De server sluit alleen de verbinding van voor wrap_socket. Zonder dit blijft elke afgewerkte verbinding open staan."""
        try:
            super().finish()
        finally:
            try:
                self.request.shutdown(socket.SHUT_WR)   # eerst zeggen dat we klaar zijn: ons antwoord moet nog aankomen
            except OSError:
                pass
            self.request.close()

    def log_message(self, *a):
        pass

    def answer(self, code, body=None):
        raw = b"" if body is None else json.dumps(body).encode()
        self.send_response(code)
        if raw:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        if code >= 400:
            self.send_header("Connection", "close")
            self.close_connection = True
        self.end_headers()
        self.wfile.write(raw)
        if code >= 400:
            self.drain()

    def drain(self):
        """Een korte rest van het verzoek nog lezen. Anders breekt Windows de verbinding af en komt ons antwoord niet aan."""
        try:
            self.request.settimeout(2)
            read, n = self._read or self.reader(), 0
            while n < BLOCK:
                b = read(BLOCK - n)
                if not b:
                    break
                n += len(b)
        except (OSError, ValueError):
            pass

    def reader(self):
        """read(n) voor de inhoud, met Content-Length of in stukken (chunked)."""
        if "chunked" in (self.headers.get("Transfer-Encoding") or "").lower():
            st = {"left": 0, "end": False}

            def read(n):
                if st["end"]:
                    return b""
                if not st["left"]:
                    st["left"] = int(self.rfile.readline(1000).split(b";")[0].strip() or b"0", 16)
                    if not st["left"]:
                        while self.rfile.readline(65536).strip():
                            pass
                        st["end"] = True
                        return b""
                b = self.rfile.read(min(n, st["left"]))
                st["left"] -= len(b)
                if not b:
                    raise ConnectionError("verbinding verbroken")
                if not st["left"]:
                    self.rfile.readline(10)
                return b
            self._read = read
            return read
        st = {"left": max(0, int(self.headers.get("Content-Length") or 0))}

        def read(n):
            if not st["left"]:
                return b""
            b = self.rfile.read(min(n, st["left"]))
            if not b:
                raise ConnectionError("verbinding verbroken")
            st["left"] -= len(b)
            return b
        self._read = read
        return read

    def json_body(self):
        read, out, n = self.reader(), [], 0
        while True:
            b = read(BLOCK)
            if not b:
                break
            n += len(b)
            if n > MAX_JSON:
                raise ValueError("te groot")
            out.append(b)
        d = json.loads(b"".join(out) or b"{}")
        if not isinstance(d, dict):
            raise ValueError("geen object")
        return d

    def do_GET(self):
        if urlparse(self.path).path == API + "info":
            return self.answer(200, self.server.node.info())
        self.answer(404)

    def do_POST(self):
        self._read = None                               # een verbinding kan meer dan één verzoek dragen
        node, u = self.server.node, urlparse(self.path)
        ip, q = self.client_address[0], {k: v[0] for k, v in parse_qs(u.query).items()}
        if not u.path.startswith(API):
            return self.answer(404)
        what = u.path[len(API):]
        try:
            if what == "register":
                node.seen(ip, self.json_body())
                return self.answer(200, node.info())
            if what == "prepare-upload":
                code, body = node.prepare(ip, self.json_body())
                return self.answer(code, body)
            s = node._session
            if what in ("upload", "cancel"):
                if not s or s.ip != ip or not hmac.compare_digest(s.id.encode(), q.get("sessionId", "").encode()):
                    return self.answer(403)
                if what == "cancel":
                    s.end()
                    return self.answer(200)
                code, got = s.receive(q.get("fileId", ""), q.get("token", ""), self.reader())
                return self.answer(code, {"sha256": got} if got else None)
        except ValueError:
            return self.answer(400)
        except ConnectionError:
            self.close_connection = True
            return
        except OSError:
            return self.answer(500)
        self.answer(404)

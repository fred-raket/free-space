# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Maakt het Windows-programma:  python windows/build.py
Resultaat: windows/build/FreeSpace/FreeSpace.exe en windows/build/FreeSpace-windows.zip"""
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
APP = os.path.join(ROOT, "free_space", "app")
VENV = os.path.join(HERE, ".venv")
OUT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.join(HERE, "build")
PY = os.path.join(VENV, "Scripts", "python.exe")

LEESMIJ = """Free Space voor Windows

1. Zet de hele map FreeSpace op een vaste plek, bv. in Documenten. Haal FreeSpace.exe er niet uit.
2. Dubbelklik op FreeSpace.exe.

Krijg je een blauwe melding van Windows: klik op "Meer informatie" en dan op "Toch uitvoeren".
Sluit je het venster, dan blijft Free Space klaarstaan bij de klok. Helemaal stoppen: rechtse klik op het icoon.

Free Space gebruikt pywebview (BSD), Python.NET (MIT), Bottle (MIT), Pillow (MIT-CMU), pystray (LGPL-3.0)
en Microsoft WebView2.
"""


def main():
    if not os.path.exists(PY):
        subprocess.check_call([sys.executable, "-m", "venv", VENV])
    subprocess.check_call([PY, "-m", "pip", "install", "--disable-pip-version-check", "-q", "-r", os.path.join(HERE, "requirements.txt")])
    with open(os.path.join(APP, "server.py"), encoding="utf-8") as f:
        version = re.search(r'^VERSION = "([\d.]+)"', f.read(), re.M)[1]
    folder = os.path.join(OUT, "FreeSpace")
    if os.path.exists(folder):
        try:
            os.rename(folder, folder + ".oud")          # lukt niet zolang het programma draait
        except OSError:
            sys.exit("Free Space draait nog. Stop het eerst: rechtse klik op het icoon bij de klok, Helemaal stoppen.")
        shutil.rmtree(folder + ".oud", ignore_errors=True)
    os.makedirs(OUT, exist_ok=True)
    nums = tuple((list(map(int, version.split("."))) + [0] * 4)[:4])
    info = os.path.join(OUT, "versie.txt")
    with open(info, "w", encoding="utf-8") as f:
        f.write(f"""VSVersionInfo(ffi=FixedFileInfo(filevers={nums}, prodvers={nums}), kids=[
StringFileInfo([StringTable('041304B0', [StringStruct('FileDescription', 'Free Space'), StringStruct('ProductName', 'Free Space'),
StringStruct('FileVersion', '{version}'), StringStruct('ProductVersion', '{version}'), StringStruct('LegalCopyright', 'Fred Raket, GPL-3.0')])]),
VarFileInfo([VarStruct('Translation', [0x0413, 1200])])])""")
    icon = os.path.join(ROOT, "free_space", "icon.png")
    # server en catalog als module, zodat PyInstaller ook alles meeneemt wat zij gebruiken (sqlite3, http.server...)
    subprocess.check_call([PY, "-m", "PyInstaller", "--noconfirm", "--clean", "--log-level", "WARN", "--windowed", "--onedir", "--name", "FreeSpace",
                           "--icon", icon, "--version-file", info, "--paths", APP, "--hidden-import", "server", "--hidden-import", "catalog", "--hidden-import", "send",
                           "--add-data", os.path.join(APP, "static") + ";static", "--add-data", icon + ";.",
                           "--distpath", OUT, "--workpath", os.path.join(OUT, "werk"), "--specpath", os.path.join(OUT, "werk"),
                           os.path.join(HERE, "launcher.py")])
    shutil.copy(os.path.join(ROOT, "LICENSE"), os.path.join(folder, "LICENSE.txt"))
    with open(os.path.join(folder, "LEESMIJ.txt"), "w", encoding="utf-8-sig", newline="\r\n") as f:
        f.write(LEESMIJ)
    shutil.make_archive(os.path.join(OUT, "FreeSpace-windows"), "zip", OUT, "FreeSpace")
    print(f"Klaar: Free Space {version} in {folder}")


if __name__ == "__main__":
    main()

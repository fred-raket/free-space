#!/bin/bash
# Bouwt Free Space.app. Gebruik: open Terminal in deze map en typ  bash build.sh
cd "$(dirname "$0")"
LOG="$PWD/build.log"
exec > >(tee "$LOG") 2>&1
echo "Bouwen gestart: $(date)"
sw_vers 2>/dev/null | tr '\n' ' '; echo
SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)"
if [ -z "$SDK" ]; then
  echo "FOUT: geen macOS SDK gevonden. Installeer de Command Line Tools: xcode-select --install"
  echo "BUILD MISLUKT"; exit 1
fi
xcrun swiftc --version 2>&1 | head -1
rm -rf build && mkdir -p build
echo "Compileren..."
# Apple Silicon (M1 en nieuwer) en Intel: allebei bouwen en samenvoegen
if ! xcrun swiftc -O -swift-version 5 -target arm64-apple-macos12.0 -sdk "$SDK" Sources/*.swift -o build/fs-arm64; then
  echo "BUILD MISLUKT"; exit 1
fi
if xcrun swiftc -O -swift-version 5 -target x86_64-apple-macos12.0 -sdk "$SDK" Sources/*.swift -o build/fs-x86_64 2>/dev/null; then
  lipo -create build/fs-arm64 build/fs-x86_64 -output build/Schijfcatalogus
else
  echo "(Intel-versie overgeslagen, alleen Apple Silicon)"; cp build/fs-arm64 build/Schijfcatalogus
fi
APP="build/Free Space.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/Schijfcatalogus "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
# plaatsenlijst voor zoeken op plaats (GeoNames, CC BY 4.0)
cp plaatsen/plaatsen.xz Resources/plaatsen-NOTICE.txt "$APP/Contents/Resources/"
# de catalogus-server (Python): naast de app, of uit de add-on-map in de repository
if [ -d server ]; then SRV=server; else SRV=../free_space/app; fi
cp -R "$SRV" "$APP/Contents/Resources/server"
rm -rf "$APP/Contents/Resources/server/__pycache__"
# Wrangle meeleveren (van Joenne Spreuwers, MPL-2.0): een map met wrangle en wrangled (op GitHub de officiële versie van Joenne).
# Zelf:  WRANGLE_DIR=~/.cargo/bin bash build.sh   (dan alleen voor de eigen soort Mac)
if [ -n "$WRANGLE_DIR" ] && [ -x "$WRANGLE_DIR/wrangle" ] && [ -x "$WRANGLE_DIR/wrangled" ]; then
  mkdir -p "$APP/Contents/Resources/wrangle"
  cp "$WRANGLE_DIR/wrangle" "$WRANGLE_DIR/wrangled" "$APP/Contents/Resources/wrangle/"
  [ -f "$WRANGLE_DIR/LICENSE" ] && cp "$WRANGLE_DIR/LICENSE" "$APP/Contents/Resources/wrangle/LICENSE"
  cp Resources/wrangle-NOTICE.txt "$APP/Contents/Resources/wrangle/NOTICE.txt"
  codesign --force --sign - "$APP/Contents/Resources/wrangle/wrangle" "$APP/Contents/Resources/wrangle/wrangled" 2>&1
  echo "  Wrangle meegeleverd: $("$APP/Contents/Resources/wrangle/wrangle" --version 2>/dev/null)"
fi
# Python meeleveren, zodat Free Space ook werkt op een Mac zonder Command Line Tools.
# Gebeurt altijd op GitHub; zelf bouwen met Python erbij:  BUNDLE_PYTHON=1 bash build.sh
if [ -n "$GITHUB_ACTIONS" ] || [ -n "$BUNDLE_PYTHON" ]; then
  echo "Python ophalen..."
  # op GitHub met het token van de workflow: zonder aanmelding weigert de API (403) als de gedeelde runners te veel vragen
  AUTH=()
  if [ -n "$GITHUB_TOKEN" ]; then AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN"); fi
  JSON=""
  for i in 1 2 3; do
    JSON="$(curl -fsSL "${AUTH[@]}" https://api.github.com/repos/astral-sh/python-build-standalone/releases/latest)" && break
    echo "  nog eens proberen ($i)..."; sleep 10
  done
  [ -n "$JSON" ] || { echo "FOUT: lijst met Python-versies niet gevonden"; echo "BUILD MISLUKT"; exit 1; }
  for A in aarch64:arm64 x86_64:x86_64; do
    SRC="${A%%:*}"; DST="${A##*:}"
    URL="$(printf '%s' "$JSON" | grep -oE "https://[^\"]*cpython-3\.12\.[0-9]+(%2B|\+)[0-9]+-${SRC}-apple-darwin-install_only_stripped\.tar\.gz" | head -1)"
    if [ -z "$URL" ]; then echo "FOUT: geen Python voor $SRC"; echo "BUILD MISLUKT"; exit 1; fi
    echo "  $URL"
    mkdir -p "$APP/Contents/Resources/python/$DST"
    curl -fsSL "$URL" | tar -xz -C "$APP/Contents/Resources/python/$DST" --strip-components 1 || { echo "BUILD MISLUKT"; exit 1; }
    # wat de catalogus niet nodig heeft
    L="$APP/Contents/Resources/python/$DST/lib/python3.12"
    rm -rf "$L/test" "$L/idlelib" "$L/tkinter" "$L/turtledemo" "$L/ensurepip" "$L/lib2to3" "$APP/Contents/Resources/python/$DST/include" "$APP/Contents/Resources/python/$DST/share"
    rm -f "$APP/Contents/Resources/python/$DST/lib/"libtcl* "$APP/Contents/Resources/python/$DST/lib/"libtk*
    # alleen testen als het de eigen architectuur is (de Intel-versie starten op een M-Mac zou Rosetta oproepen)
    if [ "$(uname -m)" = "$DST" ]; then
      "$APP/Contents/Resources/python/$DST/bin/python3" -c "import sqlite3, json, http.server; print('  Python', '$DST', 'werkt')" 2>/dev/null || echo "  (Python $DST werkt niet)"
    else
      echo "  (Python $DST niet getest op deze Mac)"
    fi
  done
fi
# icoon
ICONSET="build/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null 2>&1
  d=$((s*2)); sips -z $d $d Resources/icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null 2>&1
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null || echo "(icoon overgeslagen)"
codesign --force --deep --sign - "$APP" 2>&1
echo "BUILD OK: $PWD/$APP"
echo "Openen met:  open \"$PWD/$APP\""

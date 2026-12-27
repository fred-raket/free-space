#!/bin/bash
# Maakt FreeSpace-mac.dmg van de gebouwde app, met het installatievenster (pijl en uitleg over macOS).
# Gebruik: bash mac/dmg.sh [uitvoerbestand]     eerst bouwen: BUNDLE_PYTHON=1 bash mac/build.sh
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/build/Free Space.app"
OUT="${1:-$HOME/Desktop/FreeSpace-mac.dmg}"
[ -d "$APP" ] || { echo "Bouw eerst de app: BUNDLE_PYTHON=1 bash mac/build.sh"; exit 1; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
rm -f "$OUT"

mooi() {
  xcrun swiftc "$HERE/dmg/achtergrond.swift" -o "$T/teken" &&
  "$T/teken" "$HERE/dmg" 1 "$T/a.png" && "$T/teken" "$HERE/dmg" 2 "$T/a@2x.png" &&
  tiffutil -cathidpicheck "$T/a.png" "$T/a@2x.png" -out "$T/a.tiff" >/dev/null &&
  python3 -m venv "$T/venv" &&
  "$T/venv/bin/pip" -q --disable-pip-version-check install dmgbuild==1.6.5 ds_store==1.3.1 mac_alias==2.2.2 &&
  "$T/venv/bin/dmgbuild" -s "$HERE/dmg/instellingen.py" -D app="$APP" -D achtergrond="$T/a.tiff" "Free Space" "$OUT" >/dev/null
}
if ! mooi || [ ! -f "$OUT" ]; then
  # lukt de opmaak niet (bv. geen internet), dan een gewone dmg: een release mag hier niet op vastlopen
  echo "LET OP: installatievenster niet gelukt, gewone dmg gemaakt"
  mkdir "$T/dmg"; ditto "$APP" "$T/dmg/Free Space.app"; ln -s /Applications "$T/dmg/Applications"
  hdiutil create -quiet -volname "Free Space" -srcfolder "$T/dmg" -ov -format UDZO "$OUT"
fi
echo "DMG OK: $OUT"

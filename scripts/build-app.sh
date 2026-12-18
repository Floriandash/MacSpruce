#!/bin/bash
# Construit « build/MacSpruce.app » (universel arm64 + x86_64) puis, avec --zip, « build/MacSpruce-<version>.zip ».
# Signature : ad hoc par défaut ; définir SIGN_IDENTITY="Developer ID Application: …" pour une signature Developer ID.
set -euo pipefail

cd "$(dirname "$0")/.."
VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

APP="build/MacSpruce.app"
rm -rf "$APP" build/iconset build/AppIcon.icns
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/iconset

echo "› Compilation (release, universel)…"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/MacSpruce"
cp "$BIN" "$APP/Contents/MacOS/MacSpruce"

# Assistant d'administration (démon launchd, activé une fois par l'utilisateur dans Réglages Système).
HELPER_BIN="$(dirname "$BIN")/MacSpruceHelper"
mkdir -p "$APP/Contents/Library/LaunchDaemons"
cp "$HELPER_BIN" "$APP/Contents/MacOS/MacSpruceHelper"
cat > "$APP/Contents/Library/LaunchDaemons/io.github.floriandash.MacSpruce.helper.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>io.github.floriandash.MacSpruce.helper</string>
  <key>BundleProgram</key><string>Contents/MacOS/MacSpruceHelper</string>
  <key>MachServices</key><dict><key>io.github.floriandash.MacSpruce.helper</key><true/></dict>
  <key>AssociatedBundleIdentifiers</key><array><string>io.github.floriandash.MacSpruce</string></array>
</dict></plist>
PLIST

# Extension Finder (menu contextuel) : à activer par l'utilisateur dans Réglages Système › Extensions.
FINDER_BIN="$(dirname "$BIN")/MacSpruceFinder"
APPEX="$APP/Contents/PlugIns/MacSpruceFinder.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp "$FINDER_BIN" "$APPEX/Contents/MacOS/MacSpruceFinder"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/FinderInfo.plist > "$APPEX/Contents/Info.plist"

sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "› Icône…"
"$BIN" --render-icon build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "build/iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d build/icon-1024.png --out "build/iconset/icon_${s}x${s}@2x.png" >/dev/null
done
mv build/iconset build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset

echo "› Signature…"
# Par défaut : identité stable « MacSpruce Local Signing », créée automatiquement au premier build
# (désactivable avec NO_SIGNING_SETUP=1 → signature ad hoc).
if [[ -z "${SIGN_IDENTITY:-}" && "${NO_SIGNING_SETUP:-0}" != "1" ]]; then
  if ! security find-identity -p codesigning 2>/dev/null | grep -q "MacSpruce Local Signing"; then
    ./scripts/setup-signing.sh || echo "⚠︎ Création du certificat impossible : signature ad hoc."
  fi
  if security find-identity -p codesigning 2>/dev/null | grep -q "MacSpruce Local Signing"; then SIGN_IDENTITY="MacSpruce Local Signing"; fi
fi
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --identifier io.github.floriandash.MacSpruce.helper "$APP/Contents/MacOS/MacSpruceHelper"
  codesign --force --sign "$SIGN_IDENTITY" --entitlements Resources/Finder.entitlements "$APPEX"
  codesign --force --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - --entitlements Resources/Finder.entitlements "$APPEX"
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

if [[ "${1:-}" == "--zip" ]]; then
  echo "› Archive…"
  ZIP="build/MacSpruce-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$APP" "$ZIP"
  ( cd build && shasum -a 256 "MacSpruce-$VERSION.zip" > "MacSpruce-$VERSION.zip.sha256" )
  echo "✓ $ZIP (+ .sha256 à publier avec la release)"
fi
echo "✓ $APP"

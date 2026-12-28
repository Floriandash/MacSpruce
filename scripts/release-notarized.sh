#!/bin/bash
# Construit, signe (Developer ID), notarise et agrafe MacSpruce, puis crée le DMG et le zip à publier.
# Usage : ./scripts/release-notarized.sh 1.0.1 [--reprendre]
# Prérequis (une seule fois) : un certificat « Developer ID Application » et le profil notarytool « MacSpruce ».
# Ne publie rien sur GitHub.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?Indiquez la version, par exemple : ./scripts/release-notarized.sh 1.0.1}"
PROFILE="${NOTARY_PROFILE:-MacSpruce}"
IDENTITY="Developer ID Application"
APP="build/MacSpruce.app"
ZIP="build/MacSpruce-$VERSION.zip"
DMG="build/MacSpruce-$VERSION.dmg"

notarize() {
  local out
  out="$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait 2>&1)" || { echo "$out" >&2; exit 1; }
  echo "$out"
  grep -q "status: Accepted" <<<"$out" || { echo "Apple a refusé $1. Détail : xcrun notarytool log <id> --keychain-profile $PROFILE" >&2; exit 1; }
}

# « --reprendre » : Apple a accepté l'application après une attente interrompue. Ne pas reconstruire,
# sinon la validation reçue ne correspondrait plus.
if [[ "${2:-}" != "--reprendre" ]]; then
  SIGN_IDENTITY="$IDENTITY" VERSION="$VERSION" ./scripts/build-app.sh --zip
  echo "› Notarisation de l'application…"
  notarize "$ZIP"
fi
xcrun stapler staple "$APP"
# Le zip est refait pour contenir la validation agrafée.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "› DMG…"
STAGE="build/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/MacSpruce.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname MacSpruce -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --sign "$IDENTITY" --timestamp "$DMG"

echo "› Notarisation du DMG…"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "› Vérification…"
xcrun stapler validate "$APP"
xcrun stapler validate "$DMG"
spctl --assess --type execute --verbose "$APP"

( cd build && for f in "MacSpruce-$VERSION.zip" "MacSpruce-$VERSION.dmg"; do shasum -a 256 "$f" > "$f.sha256"; done )
echo "✓ $DMG et $ZIP notarisés (empreintes .sha256 à côté). Rien n'a été publié."

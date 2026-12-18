#!/bin/bash
# Installe la dernière version de MacSpruce depuis les releases GitHub (dépôt public requis).
# Usage : curl -fsSL https://raw.githubusercontent.com/Floriandash/MacSpruce/main/scripts/install.sh | bash
set -euo pipefail
REPO="Floriandash/MacSpruce"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

echo "› Recherche de la dernière version…"
URL="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | grep -o '"browser_download_url": *"[^"]*\.zip"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/')"
[[ -n "$URL" ]] || { echo "Aucune release avec une archive .zip n'a été trouvée sur $REPO." >&2; exit 1; }

echo "› Téléchargement : $URL"
curl -fL --progress-bar "$URL" -o "$TMP/MacSpruce.zip"
# Vérification d'intégrité : empreinte SHA-256 publiée avec la release.
if curl -fsSL "$URL.sha256" -o "$TMP/MacSpruce.zip.sha256" 2>/dev/null; then
  EXPECTED="$(awk '{print $1}' "$TMP/MacSpruce.zip.sha256")"
  ACTUAL="$(shasum -a 256 "$TMP/MacSpruce.zip" | awk '{print $1}')"
  [[ -n "$EXPECTED" && "$EXPECTED" == "$ACTUAL" ]] || { echo "Empreinte SHA-256 incorrecte : téléchargement corrompu ou modifié, installation annulée." >&2; exit 1; }
  echo "✓ Empreinte SHA-256 vérifiée."
else
  echo "Aucune empreinte SHA-256 publiée pour cette version : installation annulée par prudence." >&2; exit 1
fi
mkdir "$TMP/out"
ditto -x -k "$TMP/MacSpruce.zip" "$TMP/out"
[[ -d "$TMP/out/MacSpruce.app" ]] || { echo "L'archive ne contient pas MacSpruce.app." >&2; exit 1; }
osascript -e 'tell application "MacSpruce" to quit' 2>/dev/null || true
rm -rf /Applications/MacSpruce.app
ditto "$TMP/out/MacSpruce.app" /Applications/MacSpruce.app
# L'application n'est pas notariée (pas de compte développeur Apple) : on retire la quarantaine du téléchargement.
xattr -dr com.apple.quarantine /Applications/MacSpruce.app
echo "✓ MacSpruce est installé dans /Applications."
open /Applications/MacSpruce.app

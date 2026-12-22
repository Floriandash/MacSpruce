#!/bin/bash
# Installe la dernière version de MacSpruce depuis les releases GitHub (dépôt public requis).
# Usage : curl -fsSL https://raw.githubusercontent.com/Floriandash/MacSpruce/main/scripts/install.sh | bash
set -euo pipefail
# Outils de macOS uniquement : un « xattr » ou autre installé par Python ou Homebrew peut se comporter différemment.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
REPO="Floriandash/MacSpruce"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

[[ "$(uname -s)" == "Darwin" && "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]] || { echo "MacSpruce nécessite macOS 14 ou plus récent." >&2; exit 1; }
[[ -w /Applications ]] || { echo "Ce compte ne peut pas écrire dans /Applications : utilisez un compte administrateur." >&2; exit 1; }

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
codesign --verify --deep --strict "$TMP/out/MacSpruce.app" || { echo "Signature de l'application invalide : installation annulée." >&2; exit 1; }

# « Quitter » laisse MacSpruce dans la barre des menus : le fichier « allow-quit » demande un arrêt réel.
running() { pgrep -f '^/Applications/MacSpruce\.app/Contents/MacOS/MacSpruce$' >/dev/null; }
if running; then
  echo "› Fermeture de la version en cours…"
  ALLOW="$HOME/Library/Application Support/MacSpruce/allow-quit"
  touch "$ALLOW" 2>/dev/null || true
  osascript -e 'tell application id "io.github.floriandash.MacSpruce" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do running || break; sleep 0.5; done
  rm -f "$ALLOW"
  if running; then echo "MacSpruce est encore ouvert : fermez-le puis relancez cette commande." >&2; exit 1; fi
fi

# Copie d'abord à côté, puis échange : l'ancienne version n'est retirée que si la copie a réussi.
NEW="/Applications/.MacSpruce-new.app"
rm -rf "$NEW"
ditto "$TMP/out/MacSpruce.app" "$NEW"
rm -rf /Applications/MacSpruce.app
mv "$NEW" /Applications/MacSpruce.app
# L'application n'est pas notariée (pas de compte développeur Apple) : on retire la quarantaine du téléchargement.
xattr -dr com.apple.quarantine /Applications/MacSpruce.app
echo "✓ MacSpruce est installé dans /Applications."
open /Applications/MacSpruce.app

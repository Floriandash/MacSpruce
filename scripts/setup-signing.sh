#!/bin/bash
# Crée (une seule fois) l'identité de signature « MacSpruce Local Signing » : un certificat de signature de code
# AUTO-SIGNÉ, gratuit, sans compte Apple Developer.
#
# Pourquoi : macOS rattache les autorisations (accès complet au disque…) à la signature de l'application.
# Une signature « ad hoc » change à chaque compilation, donc les autorisations sont perdues à chaque mise à jour.
# Avec une identité stable, elles sont conservées d'une version à l'autre.
#
# Usage :
#   ./scripts/setup-signing.sh            # crée le certificat dans votre trousseau (pour compiler vous-même)
#   ./scripts/setup-signing.sh --github   # en plus, l'enregistre dans les secrets GitHub du dépôt (pour les releases)
#                                         #   (nécessite la commande « gh » connectée à GitHub)
set -euo pipefail

NAME="MacSpruce Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$NAME"; then
  echo "✓ Le certificat « $NAME » existe déjà dans votre trousseau."
else
  WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
  PASS="$(uuidgen)"
  cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF
  # LibreSSL (macOS) et OpenSSL 3 : on force un PKCS#12 lisible par « security » (3DES/SHA1 hérités).
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
    -out "$WORK/cert.p12" -passout "pass:$PASS"
  security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
  echo "✓ Certificat « $NAME » créé dans votre trousseau (valable 10 ans)."

  if [[ "${1:-}" == "--github" ]]; then
    base64 < "$WORK/cert.p12" | gh secret set SIGNING_P12_BASE64
    printf '%s' "$PASS" | gh secret set SIGNING_P12_PASSWORD
    echo "✓ Secrets GitHub SIGNING_P12_BASE64 et SIGNING_P12_PASSWORD enregistrés : les releases seront signées avec cette identité."
  fi
fi

echo "Compilez ensuite avec : ./scripts/build-app.sh   (l'identité est détectée automatiquement)"

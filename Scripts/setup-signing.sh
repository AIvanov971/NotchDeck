#!/usr/bin/env bash
# One-time setup: a self-signed certificate that gives every local build the same signature.
#
# Why: ad-hoc signed apps are identified only by the hash of their exact files, so every
# rebuild looks like a new app to macOS, and permissions such as Accessibility have to be
# granted again. With a fixed certificate, macOS recognises each new build as the same app.
#
# What it creates (nothing else is touched; your login keychain and system trust settings stay as they are):
#   ~/Library/Keychains/notchdeck-signing.keychain-db       a keychain holding only this key
#   ~/Library/Application Support/NotchDeck-dev/signing.env  tells Scripts/bundle.sh to use it
#
# The keychain has an empty password so builds never stop to ask for one. Anyone who can use
# your user account could sign apps with this key, so don't use it for anything else.
#
#   Scripts/setup-signing.sh            # create (does nothing if already set up)
#   Scripts/setup-signing.sh --remove   # delete the keychain and settings again
set -euo pipefail

NAME="NotchDeck Local Signing"
KEYCHAIN="$HOME/Library/Keychains/notchdeck-signing.keychain-db"
CONFIG_DIR="$HOME/Library/Application Support/NotchDeck-dev"
ENV_FILE="$CONFIG_DIR/signing.env"

if [[ "${1:-}" == "--remove" ]]; then
    security delete-keychain "$KEYCHAIN" 2>/dev/null || true
    rm -f "$ENV_FILE"
    echo "Removed. Builds are signed ad hoc again."
    exit 0
fi

if [[ -f "$ENV_FILE" && -f "$KEYCHAIN" ]]; then
    echo "Already set up ($ENV_FILE)."
    exit 0
fi

command -v openssl >/dev/null || { echo "openssl is needed"; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/notchdeck-signing.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "==> Creating certificate \"$NAME\" (valid 10 years)"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

# The .p12 only carries the key into the keychain; its passphrase is random and thrown away.
P12_PASS="$(openssl rand -hex 16)"
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
    -out "$WORK/identity.p12" -passout "pass:$P12_PASS"

echo "==> Creating keychain $KEYCHAIN"
[[ -f "$KEYCHAIN" ]] && security delete-keychain "$KEYCHAIN"
security create-keychain -p "" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"          # never auto-lock
security unlock-keychain -p "" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign >/dev/null
# Let codesign use the key without a confirmation dialog.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$KEYCHAIN" >/dev/null

HASH="$(openssl x509 -in "$WORK/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')"
mkdir -p "$CONFIG_DIR"
cat > "$ENV_FILE" <<EOF
NOTCHDECK_SIGN_IDENTITY=$HASH
NOTCHDECK_SIGN_KEYCHAIN=$KEYCHAIN
EOF
chmod 600 "$ENV_FILE"

echo "==> Done. Certificate SHA-1: $HASH"
echo "    Scripts/bundle.sh (and make app / make run) will now sign with it."
echo "    Grant NotchDeck its permissions once more; after that they survive rebuilds."

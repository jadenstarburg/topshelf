#!/bin/bash
# Creates a self-signed code-signing certificate for TopShelf.
#
# macOS remembers privacy permissions (Full Disk Access, Calendar, ...) for
# "TopShelf signed by this certificate". Every build signed with the same
# certificate keeps them; a build signed any other way is treated as a new app.
#
#   ./scripts/make-signing-cert.sh --install
#       Run this on your Mac. Puts the certificate in your login keychain so
#       ./scripts/build-app.sh signs local builds with it, and copies the value
#       for the SIGNING_P12 GitHub secret to the clipboard so GitHub's builds
#       use the same one.
#
#   ./scripts/make-signing-cert.sh
#       Only prints the SIGNING_P12 value (works on Linux too).
#
# A new certificate is a new identity: macOS asks for TopShelf's permissions
# once more after the first build signed with it. Update the GitHub secret at
# the same time, or local and downloaded builds will keep resetting each other.
set -euo pipefail

INSTALL=0
[ "${1:-}" = "--install" ] && INSTALL=1
NAME="TopShelf Local Signing"
# Tests point this at a throwaway keychain.
KEYCHAIN="${TOPSHELF_KEYCHAIN:-$HOME/Library/Keychains/login.keychain-db}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
# The older 3DES/SHA1 packaging is what macOS's `security import` reads reliably.
# The password is fixed ("topshelf"): the keychain and the secret store protect the key.
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "$NAME" -out "$WORK/signing.p12" -passout pass:topshelf \
    -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1
SECRET="$(base64 < "$WORK/signing.p12" | tr -d '\n')"

if [ "$INSTALL" = 1 ]; then
    if security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$NAME"; then
        echo "A \"$NAME\" certificate is already in your keychain. Nothing changed." >&2
        echo "To replace it, delete it in Keychain Access first, then run this again." >&2
        exit 1
    fi
    security import "$WORK/signing.p12" -k "$KEYCHAIN" -P topshelf -T /usr/bin/codesign >&2
    printf '%s' "$SECRET" | pbcopy 2>/dev/null || true
    cat >&2 <<DONE

Installed "$NAME" in your keychain. Local builds will now use it.
The first time you build, macOS asks whether codesign may use the key:
choose "Always Allow".

One more step so GitHub's builds match: the secret value is on your clipboard.
  1. Open https://github.com/jadenstarburg/topshelf/settings/secrets/actions
  2. Click SIGNING_P12 > Update, paste, and save.
DONE
else
    echo "Paste the line below as the SIGNING_P12 secret:" >&2
    echo "$SECRET"
fi

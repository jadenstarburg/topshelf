#!/bin/bash
# Creates a new self-signed code-signing certificate for TopShelf and prints the
# value to store as the SIGNING_P12 repository secret
# (GitHub > Settings > Secrets and variables > Actions).
#
# You only need this if the current certificate expires (2036) or leaks.
# A new certificate is a new identity: macOS will ask for TopShelf's
# permissions once more after the first build signed with it.
#
# Needs openssl 3 (macOS: `brew install openssl`, Linux: preinstalled).
set -euo pipefail

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.cnf" <<'CNF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = TopShelf Local Signing
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" -config "$WORK/cert.cnf" 2>/dev/null
# The older 3DES/SHA1 packaging is what macOS's `security import` reads reliably.
# The password is fixed ("topshelf") because the secret store is what protects the file.
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "TopShelf Local Signing" -out "$WORK/signing.p12" -passout pass:topshelf \
    -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1

echo "Certificate fingerprint: $(openssl x509 -in "$WORK/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2)" >&2
echo "Paste the line below as the SIGNING_P12 secret:" >&2
base64 < "$WORK/signing.p12" | tr -d '\n'
echo

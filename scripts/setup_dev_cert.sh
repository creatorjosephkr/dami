#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="ShotCraft Local Dev"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

# Check if certificate already exists
if security find-certificate -c "${CERT_NAME}" "${KEYCHAIN}" >/dev/null 2>&1; then
    echo "Certificate '${CERT_NAME}' already exists in login keychain."
    exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

cat > "${TMP_DIR}/cert.conf" << EOF
[ req ]
distinguished_name = req_distinguished_name
prompt = no
x509_extensions = v3_codesign

[ req_distinguished_name ]
CN = ${CERT_NAME}

[ v3_codesign ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "${TMP_DIR}/key.pem" \
    -out "${TMP_DIR}/cert.pem" \
    -days 3650 \
    -config "${TMP_DIR}/cert.conf" >/dev/null 2>&1

P12_PASS="$(openssl rand -hex 24)"
P12_PASS_FILE="${TMP_DIR}/p12.pass"
umask 077
printf '%s' "${P12_PASS}" > "${P12_PASS_FILE}"

openssl pkcs12 -export \
    -inkey "${TMP_DIR}/key.pem" \
    -in "${TMP_DIR}/cert.pem" \
    -out "${TMP_DIR}/cert.p12" \
    -name "${CERT_NAME}" \
    -passout "file:${P12_PASS_FILE}" >/dev/null 2>&1 || \
openssl pkcs12 -export -legacy \
    -inkey "${TMP_DIR}/key.pem" \
    -in "${TMP_DIR}/cert.pem" \
    -out "${TMP_DIR}/cert.p12" \
    -name "${CERT_NAME}" \
    -passout "file:${P12_PASS_FILE}" >/dev/null 2>&1

security import "${TMP_DIR}/cert.p12" \
    -k "${KEYCHAIN}" \
    -P "${P12_PASS}" \
    -T /usr/bin/codesign \
    -T /usr/bin/security >/dev/null

echo "Created and imported '${CERT_NAME}' into login keychain."
echo "Note: For macOS to treat it as trusted, run once if prompted:"
echo "  security add-trusted-cert -d -r trustRoot -p codeSign -k \"${KEYCHAIN}\" <cert>"

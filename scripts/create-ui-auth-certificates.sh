#!/usr/bin/env bash
# Ephemeral CA trusted only by the disposable UI-test simulator.
set -euo pipefail
umask 077
certificate_directory=${1:?Pass a private temporary certificate directory}
mkdir -p "$certificate_directory"
cat >"$certificate_directory/root.cnf" <<'EOF'
[req]
distinguished_name = subject
x509_extensions = root_extensions
prompt = no
[subject]
CN = Hark UI Test Temporary Root
[root_extensions]
basicConstraints = critical,CA:true
keyUsage = critical,keyCertSign,cRLSign
subjectKeyIdentifier = hash
EOF
cat >"$certificate_directory/server.cnf" <<'EOF'
[req]
distinguished_name = subject
prompt = no
[subject]
CN = localhost
[server_extensions]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,IP:127.0.0.1
authorityKeyIdentifier = keyid,issuer
EOF
openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 1 \
  -config "$certificate_directory/root.cnf" \
  -keyout "$certificate_directory/root.key" -out "$certificate_directory/root.pem" \
  2>"$certificate_directory/openssl.log"
openssl req -new -newkey rsa:2048 -nodes -sha256 \
  -config "$certificate_directory/server.cnf" \
  -keyout "$certificate_directory/server.key" -out "$certificate_directory/server.csr" \
  2>>"$certificate_directory/openssl.log"
openssl x509 -req -sha256 -days 1 \
  -in "$certificate_directory/server.csr" \
  -CA "$certificate_directory/root.pem" -CAkey "$certificate_directory/root.key" -CAcreateserial \
  -extfile "$certificate_directory/server.cnf" -extensions server_extensions \
  -out "$certificate_directory/server.pem" 2>>"$certificate_directory/openssl.log"
openssl verify -CAfile "$certificate_directory/root.pem" "$certificate_directory/server.pem"

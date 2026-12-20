#!/bin/bash
set -euo pipefail
umask 077
state_dir=${MINI_TEST_STATE:-"$HOME/.local/share/mini-test"}
mkdir -p "$state_dir/tls" "$state_dir/ca/newcerts"
cd "$state_dir/ca"
if [[ ! -s ca.key ]]; then
    openssl req -x509 -newkey rsa:3072 -nodes -days 365 -keyout ca.key -out ca.crt \
        -subj '/CN=Mini Test Local CA' -addext 'basicConstraints=critical,CA:TRUE' \
        -addext 'keyUsage=critical,keyCertSign,cRLSign'
    touch index
    echo 1000 > serial
fi
cat > ca.cnf <<'CONFIG'
[ca]
default_ca = local
[local]
database = index
certificate = ca.crt
private_key = ca.key
serial = serial
new_certs_dir = newcerts
default_md = sha256
default_days = 45
default_crl_days = 30
unique_subject = no
policy = names
[names]
commonName = supplied
[server]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:localhost,IP:127.0.0.1
CONFIG
if [[ ${1:-} == rotate ]]; then
    openssl ca -config ca.cnf -revoke ../tls/server.crt -crl_reason superseded
    openssl ca -config ca.cnf -gencrl -out ca.crl
elif openssl x509 -in ../tls/server.crt -checkend 86400 -noout 2>/dev/null; then
    exit 0
fi
openssl req -new -newkey rsa:2048 -nodes -keyout next.key -out next.csr -subj /CN=localhost
openssl ca -batch -notext -config ca.cnf -extensions server -in next.csr -out next.crt
openssl verify -CAfile ca.crt next.crt
chmod 644 next.crt
mv next.key ../tls/server.key
mv next.crt ../tls/server.crt

#!/usr/bin/env bash
# Generates a throw-away test PKI for the mTLS Browser:
#   ca.pem                 Root CA (trust this in the app as "Trusted CA")
#   intermediate.pem       Intermediate CA (signed by root)
#   server.pem/-key.pem    Server certificate for the given host names / IPs
#   client.p12             Client identity signed by the root     (password: test)
#   client-legacy.p12      Same identity, legacy PKCS#12 encryption (password: test)
#   chain-client.p12       Client identity signed by the intermediate, chain included (password: test)
#   other-ca.pem           Unrelated CA (for negative tests)
#
# Usage: tools/make-test-certs.sh [out-dir] [server-names]
#   server-names: comma separated, e.g. "localhost,mymac.local,192.168.1.20"
# NEVER use these keys for anything real.
set -euo pipefail

OUT="${1:-tools/out}"
NAMES="${2:-localhost,127.0.0.1}"
PASS="test"
mkdir -p "$OUT"
cd "$OUT"

san=""
IFS=',' read -ra parts <<< "$NAMES"
for n in "${parts[@]}"; do
  if [[ "$n" =~ ^[0-9.]+$ || "$n" == *:* ]]; then san+="IP:$n,"; else san+="DNS:$n,"; fi
done
san="${san%,}"

cat > ca.ext <<'X'
basicConstraints=critical,CA:true
keyUsage=critical,keyCertSign,cRLSign
subjectKeyIdentifier=hash
X
cat > client.ext <<'X'
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=clientAuth
subjectAltName=email:alice@example.test
X
cat > server.ext <<X
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=$san
X

# Root CA, valid 30 years (notAfter > 2049 → GeneralizedTime)
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca-key.pem -out ca.pem -days 10950 \
  -subj "/C=DE/O=mTLS Browser Test/CN=mTLS Browser Test Root CA" -addext "basicConstraints=critical,CA:true" \
  -addext "keyUsage=critical,keyCertSign,cRLSign" 2>/dev/null

# Unrelated CA
openssl req -x509 -newkey rsa:2048 -nodes -keyout other-ca-key.pem -out other-ca.pem -days 3650 \
  -subj "/C=DE/O=Somebody Else/CN=Unrelated Test CA" -addext "basicConstraints=critical,CA:true" 2>/dev/null

# Intermediate CA (EC P-256)
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout intermediate-key.pem \
  -out intermediate.csr -subj "/C=DE/O=mTLS Browser Test/CN=mTLS Browser Test Intermediate CA" 2>/dev/null
openssl x509 -req -in intermediate.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial -days 3650 \
  -extfile ca.ext -out intermediate.pem 2>/dev/null

# Client signed by root (RSA)
openssl req -newkey rsa:2048 -nodes -keyout client-key.pem -out client.csr \
  -subj "/C=DE/O=mTLS Browser Test/CN=Alice Example" 2>/dev/null
openssl x509 -req -in client.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial -days 825 \
  -extfile client.ext -out client.pem 2>/dev/null
openssl pkcs12 -export -inkey client-key.pem -in client.pem -name "Alice Example" \
  -passout "pass:$PASS" -out client.p12
openssl pkcs12 -export -legacy -inkey client-key.pem -in client.pem -name "Alice Example" \
  -passout "pass:$PASS" -out client-legacy.p12 2>/dev/null || \
  openssl pkcs12 -export -inkey client-key.pem -in client.pem -name "Alice Example" \
    -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 -passout "pass:$PASS" -out client-legacy.p12

# Client signed by intermediate (EC), chain included
openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -keyout chain-client-key.pem \
  -out chain-client.csr -subj "/C=DE/O=mTLS Browser Test/CN=Bob Chain" 2>/dev/null
openssl x509 -req -in chain-client.csr -CA intermediate.pem -CAkey intermediate-key.pem -CAcreateserial \
  -days 825 -extfile client.ext -out chain-client.pem 2>/dev/null
cat intermediate.pem ca.pem > chain.pem
openssl pkcs12 -export -inkey chain-client-key.pem -in chain-client.pem -certfile chain.pem \
  -name "Bob Chain" -passout "pass:$PASS" -out chain-client.p12

# Server certificate
openssl req -newkey rsa:2048 -nodes -keyout server-key.pem -out server.csr \
  -subj "/C=DE/O=mTLS Browser Test/CN=${parts[0]}" 2>/dev/null
openssl x509 -req -in server.csr -CA ca.pem -CAkey ca-key.pem -CAcreateserial -days 825 \
  -extfile server.ext -out server.pem 2>/dev/null

openssl x509 -in ca.pem -outform der -out ca.der
rm -f ./*.csr ./*.ext ./*.srl
echo "Test PKI written to $(pwd) (p12 password: $PASS)"

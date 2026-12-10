#!/usr/bin/env bash
# HTTPS for the local stack (Phase 5 G7 option B; docs/ops/ios-development.md).
#
# Makes a development root and a server certificate in dev/tls/ (ignored by git).
# The local TLS proxy (`docker compose --profile tls`) presents the server
# certificate; the Simulator or the test phone trusts the root.
#
# The root is name-constrained to localhost and *.local, so even where it is
# trusted it cannot vouch for any real site. It is still a trust anchor: keep
# dev/tls/ on this Mac, and remove the root from devices when you stop using it.
#
# Re-running keeps the root (devices that trust it keep working) and issues a
# fresh server certificate. Delete dev/tls/ to start over with a new root.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
out="$repo/dev/tls"
host="$(scutil --get LocalHostName 2>/dev/null || hostname -s).local"
umask 077
mkdir -p "$out"

if [[ ! -f "$out/dev-root.pem" ]]; then
  openssl req -x509 -new -newkey rsa:2048 -nodes -sha256 -days 825 \
    -subj "/CN=ER Note local development root" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" \
    -addext "keyUsage=critical,keyCertSign,cRLSign" \
    -addext "nameConstraints=critical,permitted;DNS:localhost,permitted;DNS:local,permitted;IP:127.0.0.1/255.255.255.255" \
    -keyout "$out/dev-root-key.pem" -out "$out/dev-root.pem" 2>/dev/null
  # DER copy for the phone: AirDrop it, install the profile, then turn on full
  # trust under Settings > General > About > Certificate Trust Settings.
  openssl x509 -in "$out/dev-root.pem" -outform der -out "$out/dev-root.cer"
  echo "Created a new development root: $out/dev-root.pem"
fi

# 397 days keeps the server certificate inside Apple's TLS validity limit.
openssl req -new -newkey rsa:2048 -nodes -sha256 -subj "/CN=$host" \
  -keyout "$out/server-key.pem" -out "$out/server.csr" 2>/dev/null
openssl x509 -req -in "$out/server.csr" -CA "$out/dev-root.pem" -CAkey "$out/dev-root-key.pem" \
  -set_serial "0x$(openssl rand -hex 16)" -days 397 -sha256 \
  -extfile <(printf '%s\n' \
    "basicConstraints=critical,CA:FALSE" \
    "keyUsage=critical,digitalSignature,keyEncipherment" \
    "extendedKeyUsage=serverAuth" \
    "subjectAltName=DNS:localhost,DNS:$host") \
  -out "$out/server.pem" 2>/dev/null
rm -f "$out/server.csr"
openssl verify -CAfile "$out/dev-root.pem" "$out/server.pem" >/dev/null

cat <<EOF
Server certificate for localhost and $host: $out/server.pem

Next:
  docker compose --profile tls up -d          # API on https://localhost:8443, RustFS on :9443
  xcrun simctl keychain booted add-root-cert "$out/dev-root.pem"
Server environment for presigned uploads through the proxy:
  S3_PRESIGN_ENDPOINT_URL=https://localhost:9443      # Simulator
  S3_PRESIGN_ENDPOINT_URL=https://$host:9443   # phone (T15; also set DEV_TLS_BIND=0.0.0.0)
EOF

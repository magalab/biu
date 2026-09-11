#!/bin/sh
set -eu

output_directory="${1:-certs}"
hostname="${2:-localhost}"
ip_address="${3:-127.0.0.1}"

mkdir -p "$output_directory"

openssl genrsa -out "$output_directory/ca.key" 2048
openssl req -x509 -new -nodes -key "$output_directory/ca.key" \
  -sha256 -days 30 -out "$output_directory/ca.crt" \
  -subj "/CN=Biu gRPC TLS Auth Test CA"

openssl genrsa -out "$output_directory/server.key" 2048
openssl req -new -key "$output_directory/server.key" \
  -out "$output_directory/server.csr" -subj "/CN=$hostname"

printf '%s\n' \
  "authorityKeyIdentifier=keyid,issuer" \
  "basicConstraints=CA:FALSE" \
  "keyUsage=digitalSignature,keyEncipherment" \
  "extendedKeyUsage=serverAuth" \
  "subjectAltName=DNS:$hostname,IP:$ip_address" \
  > "$output_directory/server.ext"

openssl x509 -req -in "$output_directory/server.csr" \
  -CA "$output_directory/ca.crt" -CAkey "$output_directory/ca.key" \
  -CAcreateserial -out "$output_directory/server.crt" \
  -days 30 -sha256 -extfile "$output_directory/server.ext"

chmod 600 "$output_directory/ca.key" "$output_directory/server.key"
chmod 644 "$output_directory/ca.crt" "$output_directory/server.crt"

#!/usr/bin/env bash
set -euo pipefail

manifest=$1
key_file=$2

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
umask 077

seed_hex=$(cut -d: -f2 "$key_file" | openssl base64 -d -A | head -c 32 | xxd -p -c 64)
printf '302e020100300506032b657004220420%s' "$seed_hex" | xxd -r -p | openssl pkey -inform DER -outform PEM -out "$work/signing.pem"
openssl pkeyutl -sign -inkey "$work/signing.pem" -rawin -in "$manifest" -out "$work/manifest.sig"
openssl base64 -A -in "$work/manifest.sig" >> "${manifest}.sig"
printf '\n' >> "${manifest}.sig"

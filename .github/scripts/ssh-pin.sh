#!/bin/sh
# Writes a known_hosts file for github.com that holds only GitHub's documented
# host keys, checked by SHA256 fingerprint (see the GitHub docs page
# "GitHub's SSH key fingerprints", read 2026-12-14).
#
#   ssh-pin.sh <known_hosts-file>
#
# Fails unless each of the three documented fingerprints (ED25519, ECDSA, RSA)
# is among the scanned keys. Keys with other fingerprints are dropped.
set -eu

OUT=$1
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

expected='SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU (ED25519)
SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM (ECDSA)
SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s (RSA)'

ssh-keyscan -t ed25519,ecdsa,rsa github.com > "$TMP/scanned" 2>/dev/null
: > "$OUT"
found=""
while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '%s\n' "$line" > "$TMP/one"
    fp=$(ssh-keygen -lf "$TMP/one" | awk '{print $2, $4}')
    if printf '%s\n' "$expected" | grep -qxF "$fp"; then
        printf '%s\n' "$line" >> "$OUT"
        found="$found $fp"
    else
        echo "ignored host key: $fp" >&2
    fi
done < "$TMP/scanned"

for want in ED25519 ECDSA RSA; do
    printf '%s\n' "$found" | grep -q "($want)" \
        || { echo "::error::no $want host key matched a documented GitHub fingerprint" >&2; exit 1; }
done
echo "known_hosts: $(wc -l < "$OUT") documented GitHub host key(s)"

#!/bin/bash
# Build-time step for the mail-tier images: lead the system OpenSSL group
# list with X25519MLKEM768, the hybrid post-quantum key exchange group,
# so every OpenSSL user in the image (sendmail as server and as client,
# Dovecot, the AWS CLI) offers and accepts it ahead of the classical
# groups. A peer without it negotiates X25519 or P-256 as before.
#
# Why this file and not an environment variable: AL2023's DEFAULT
# crypto-policy omits the ML-KEM groups, and sendmail is setgid, so
# OpenSSL ignores OPENSSL_CONF for it. The system policy file is the only
# route that reaches every daemon.
#
# The policy alone does not change sendmail's server side: AL2023 builds
# sendmail with -DTLS_EC, which pins incoming TLS to P-256 unless the tier
# template sets confDH_PARAMETERS to `none' (in-sendmail.mc and
# imap-sendmail.mc do; out-sendmail.mc listens on loopback only).
#
# The back-end file is a symlink into /usr/share/crypto-policies; it is
# replaced with an edited copy. The `?' keeps the list parsing on an
# OpenSSL without the group. The script fails the build if a
# crypto-policies update changes the line's shape, or if openssl-libs
# does not provide the group.
set -euo pipefail

GROUP="X25519MLKEM768"
POLICY="/etc/crypto-policies/back-ends/opensslcnf.config"

if ! openssl list -kem-algorithms | grep -q "$GROUP"; then
  echo "[enable-hybrid-kex] this OpenSSL has no $GROUP" >&2
  exit 1
fi

if [ "$(grep -c '^Groups = ' "$POLICY")" != "1" ]; then
  echo "[enable-hybrid-kex] expected exactly one Groups line in $POLICY" >&2
  exit 1
fi

edited="$(mktemp)"
sed "s/^Groups = /Groups = ?*${GROUP}:/" "$(readlink -f "$POLICY")" > "$edited"
rm "$POLICY"
install -m 0644 "$edited" "$POLICY"
rm "$edited"

grep -q "^Groups = ?\*${GROUP}:" "$POLICY"
echo "[enable-hybrid-kex] $(grep '^Groups = ' "$POLICY")"

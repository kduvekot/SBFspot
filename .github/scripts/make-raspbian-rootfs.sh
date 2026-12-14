#!/bin/sh
# Create a Raspbian trixie armhf (ARMv6 + VFPv2) rootfs with debootstrap and
# qemu-arm-static, for use as a chroot on an x86-64 Ubuntu runner.
#
#   make-raspbian-rootfs.sh <rootfs-dir>
#
# The Raspbian archive key is pinned by fingerprint and the trixie Release
# file is checked with it before debootstrap runs. Run as root on the host.
#
# The keyring .deb itself is fetched over http from archive.raspbian.org (that
# is the only place it is published). Its fingerprint is pinned below; it was
# read from the .deb fetched on 2026-12-14 and must be confirmed independently.
set -eu

ROOTFS=$1
MIRROR=http://archive.raspbian.org/raspbian/
KEYRING_DEB_URL=http://archive.raspbian.org/raspbian/pool/main/r/raspbian-archive-keyring/raspbian-archive-keyring_20120528.4_all.deb
RASPBIAN_KEY_FPR=A0DA38D0D76E8B5D638872819165938D90FDDD2E

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# 1. Keyring: fetch, unpack, check the pinned fingerprint.
curl -fsSL -o "$TMP/keyring.deb" "$KEYRING_DEB_URL"
dpkg-deb -x "$TMP/keyring.deb" "$TMP/keyring"
KEYRING="$TMP/keyring/usr/share/keyrings/raspbian-archive-keyring.gpg"
# The keyring holds one primary key; its subkey fingerprints follow. Only the
# first fpr line (the primary key) is compared.
gpg --no-default-keyring --keyring "$KEYRING" --with-colons --list-keys > "$TMP/keys.txt"
test "$(grep -c '^pub:' "$TMP/keys.txt")" -eq 1 || { echo "::error::keyring does not hold exactly one primary key" >&2; exit 1; }
fpr=$(awk -F: '$1 == "fpr" { print $10; exit }' "$TMP/keys.txt")
if [ "$fpr" != "$RASPBIAN_KEY_FPR" ]; then
    echo "::error::keyring primary fingerprint is $fpr, expected $RASPBIAN_KEY_FPR" >&2
    exit 1
fi
echo "keyring fingerprint OK: $RASPBIAN_KEY_FPR"

# 2. The trixie Release file must verify with that key.
curl -fsSL -o "$TMP/Release" "${MIRROR}dists/trixie/Release"
curl -fsSL -o "$TMP/Release.gpg" "${MIRROR}dists/trixie/Release.gpg"
gpgv --keyring "$KEYRING" "$TMP/Release.gpg" "$TMP/Release"
echo "trixie Release signature OK"

# 3. debootstrap, first stage, then qemu for the second stage.
install -m 0644 "$KEYRING" /usr/share/keyrings/raspbian-archive-keyring.gpg
rm -rf "$ROOTFS"
debootstrap --variant=minbase --foreign --arch=armhf \
    --keyring=/usr/share/keyrings/raspbian-archive-keyring.gpg \
    trixie "$ROOTFS" "$MIRROR"
cp /usr/bin/qemu-arm-static "$ROOTFS/usr/bin/"
chroot "$ROOTFS" /debootstrap/debootstrap --second-stage
echo "rootfs ready: $(chroot "$ROOTFS" dpkg --print-architecture)"

#!/bin/sh
# Create a Debian or Raspbian trixie rootfs with debootstrap, for use as a chroot.
#
#   make-rootfs.sh debian   <amd64|arm64> <rootfs-dir>   native debootstrap (no emulation)
#   make-rootfs.sh raspbian <armhf>       <rootfs-dir>   debootstrap + qemu-arm-static
#
# No Docker and no container registry is used: the image comes from the archive
# mirror, and its signatures are checked before debootstrap runs.
#
# debian:   mirror http://deb.debian.org/debian, keyring from the archive's own
#           debian-archive-keyring package (pinned sha256 below). The trixie
#           signing keys are pinned by fingerprint. Release.gpg must verify with
#           them, otherwise nothing is built.
# raspbian: mirror http://archive.raspbian.org/raspbian, keyring from the
#           raspbian-archive-keyring package. Its primary key is pinned by
#           fingerprint; the trixie Release must verify with it.
#
# Run as root on the host (the runner). The pinned values were read on 2026-12-16
# from deb.debian.org (debian-archive-keyring_2025.1_all.deb) and from the
# trixie Release file, and must be confirmed against an independent source before
# any change to them.
set -eu

FLAVOUR=$1
ARCH=$2
ROOTFS=$3

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fail() { echo "::error::$*" >&2; exit 1; }

fpr_list() { # fpr_list <keyring>  -> the fingerprints of the keys in it
    gpg --batch --no-default-keyring --keyring "$1" --with-colons --list-keys 2>/dev/null \
        | awk -F: '$1 == "fpr" { print $10 }'
}

case "$FLAVOUR" in
debian)
    case "$ARCH" in amd64|arm64) ;; *) fail "debian: arch must be amd64 or arm64" ;; esac
    MIRROR=http://deb.debian.org/debian/
    KEYRING_DEB_URL=http://deb.debian.org/debian/pool/main/d/debian-archive-keyring/debian-archive-keyring_2025.1_all.deb
    KEYRING_DEB_SHA256=9ea7778e443144ca490668737a8ab22dd3e748bb99e805e22ec055abeb3c7fac
    # Signing keys of trixie: the automatic key (primary and signing subkey) and
    # the stable release key. Each must appear in the keyring.
    PINNED_FPRS="04B54C3CDCA79751B16BC6B5225629DF75B188BD B8E5F13176D2A7A75220028078DBA3BC47EF2265 41587F7DB8C774BCCF131416762F67A0B2C39DE4"
    KEYRINGS="debian-archive-trixie-automatic.gpg debian-archive-trixie-stable.gpg"
    ;;
raspbian)
    [ "$ARCH" = armhf ] || fail "raspbian: arch must be armhf"
    MIRROR=http://archive.raspbian.org/raspbian/
    KEYRING_DEB_URL=http://archive.raspbian.org/raspbian/pool/main/r/raspbian-archive-keyring/raspbian-archive-keyring_20120528.4_all.deb
    KEYRING_DEB_SHA256=eb2bc175ecfad128ece8222b42eefabd0a2846afd14f3af04364f4a047cbc88f
    PINNED_FPRS="A0DA38D0D76E8B5D638872819165938D90FDDD2E"
    KEYRINGS="raspbian-archive-keyring.gpg"
    ;;
*)
    fail "usage: make-rootfs.sh debian|raspbian <arch> <rootfs-dir>"
    ;;
esac

# 1. Keyring package: fetch, check its pinned sha256, unpack.
curl -fsSL -o "$TMP/keyring.deb" "$KEYRING_DEB_URL"
# The checksum is required for every flavour: the keyring package is what makes
# the rest of the chain trustworthy (the Raspbian mirror is reached over plain
# HTTP and may redirect, so the pin is the check).
[ -n "$KEYRING_DEB_SHA256" ] || fail "no sha256 pinned for $KEYRING_DEB_URL"
got=$(sha256sum "$TMP/keyring.deb" | cut -d' ' -f1)
[ "$got" = "$KEYRING_DEB_SHA256" ] || fail "keyring package sha256 is $got, expected $KEYRING_DEB_SHA256"
dpkg-deb -x "$TMP/keyring.deb" "$TMP/keyring"
KEYDIR="$TMP/keyring/usr/share/keyrings"

# 2. Every pinned fingerprint must be in the keyrings, and nothing else may be
#    trusted for this suite.
KR="$TMP/keys.gpg"
: > "$KR"
for k in $KEYRINGS; do
    [ -f "$KEYDIR/$k" ] || fail "keyring $k is missing from the package"
    cat "$KEYDIR/$k" >> "$KR"
done
present=$(for k in $KEYRINGS; do fpr_list "$KEYDIR/$k"; done | sort -u)
for want in $PINNED_FPRS; do
    printf '%s\n' "$present" | grep -qx "$want" || fail "pinned key $want is not in the keyring"
done
echo "keyring OK: $(echo $PINNED_FPRS | wc -w) pinned fingerprints present"

# 3. The suite's Release file must carry a good signature from a pinned key.
#    gpgv exits non-zero when ANY signature cannot be checked (a Release can carry
#    signatures from keys we do not pin), so the exit status is not used: the
#    fingerprint of each good signature is read and must be a pinned one.
curl -fsSL -o "$TMP/Release" "${MIRROR}dists/trixie/Release"
curl -fsSL -o "$TMP/Release.gpg" "${MIRROR}dists/trixie/Release.gpg"
good=""
for k in $KEYRINGS; do
    good="$good $(gpgv --keyring "$KEYDIR/$k" "$TMP/Release.gpg" "$TMP/Release" 2>&1 \
        | awk '/using .* key /{fp=$NF} /Good signature/{print fp}')"
done
good=$(printf '%s\n' $good | sort -u | grep -v '^$' || true)
[ -n "$good" ] || fail "trixie Release has no good signature from the pinned keys"
for fp in $good; do
    printf '%s\n' $PINNED_FPRS | grep -qx "$fp" || fail "Release is signed by $fp, which is not pinned"
done
echo "trixie Release good signatures from pinned keys: $(echo $good)"

# 4. debootstrap. For raspbian the second stage runs under qemu-arm-static.
rm -rf "$ROOTFS"
if [ "$FLAVOUR" = debian ]; then
    debootstrap --variant=minbase --arch="$ARCH" --keyring="$KR" trixie "$ROOTFS" "$MIRROR"
else
    install -m 0644 "$KEYDIR/$KEYRINGS" /usr/share/keyrings/raspbian-archive-keyring.gpg
    debootstrap --variant=minbase --foreign --arch=armhf \
        --keyring=/usr/share/keyrings/raspbian-archive-keyring.gpg trixie "$ROOTFS" "$MIRROR"
    cp /usr/bin/qemu-arm-static "$ROOTFS/usr/bin/"
    chroot "$ROOTFS" /debootstrap/debootstrap --second-stage
fi
echo "rootfs ready: $FLAVOUR $(chroot "$ROOTFS" dpkg --print-architecture)"

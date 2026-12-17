#!/bin/sh
# Build the sbfspot .deb from the pinned upstream tag plus debian/ of this
# checkout. Runs inside a Debian trixie chroot (see
# .github/workflows/build-deb.yml and make-rootfs.sh), as root.
#
#   build-deb.sh <workdir> <out-dir>
#
# <workdir> contains sbfspot_3.9.12.orig.tar.gz (git archive of the tag) and
# debian/ (copied from the checkout). <out-dir> receives the artifacts.
set -eu

WORK=$1
OUT=$2
PKG_DIR=sbfspot-3.9.12

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q --no-install-recommends \
    build-essential dpkg-dev debhelper fakeroot lintian ca-certificates \
    libboost-date-time-dev libboost-system-dev libbluetooth-dev libsqlite3-dev \
    ccache

mkdir -p "$OUT"

# Compiler cache. The workflow mounts a cache directory at /ccache (persisted
# with actions/cache). When it is there, the compiler calls of dpkg-buildpackage
# go through ccache. ccache returns the object file it stored, byte for byte, so
# the packages must not change: the second build below and the bytes-check in the
# workflow prove it. Settings:
#   CCACHE_BASEDIR: paths under the build tree are hashed relative to it
#   CCACHE_COMPILERCHECK=content: the compiler is identified by its contents
#   direct mode: the included headers are part of the lookup (the default; set
#   here so it cannot change silently)
CCACHE=0
if [ -d /ccache ] && command -v ccache >/dev/null 2>&1; then
    CCACHE=1
    export CCACHE_DIR=/ccache CCACHE_MAXSIZE=500M CCACHE_DIRECT=1
    export CCACHE_COMPILERCHECK=content CCACHE_BASEDIR="/build/$PKG_DIR"
    PATH="/usr/lib/ccache:$PATH"
    export PATH
    ccache -p | grep -E 'cache_dir|max_size|base_dir|direct_mode|compiler_check' || true
fi

# One unpack-build cycle. The build always happens in the same path
# (/build/sbfspot-3.9.12): the debug path map in the compiler flags depends
# on it, so both builds must use the same path to be comparable.
build_once() {
    n=$1
    rm -rf /build
    mkdir -p /build
    tar xzf "$WORK/sbfspot_3.9.12.orig.tar.gz" -C /build
    cp -a "$WORK/debian" "/build/$PKG_DIR/"
    [ "$CCACHE" = 1 ] && ccache -z >/dev/null
    t0=$(date +%s)
    (cd "/build/$PKG_DIR" && dpkg-buildpackage -us -uc -b -rfakeroot)
    echo "build $n: dpkg-buildpackage took $(( $(date +%s) - t0 )) s"
    if [ "$CCACHE" = 1 ]; then
        echo "ccache statistics, build $n:"
        ccache -s
    fi
    mkdir -p "$WORK/run$n"
    mv /build/sbfspot_3.9.12-1_*.deb /build/sbfspot_3.9.12-1_*.buildinfo \
       /build/sbfspot_3.9.12-1_*.changes "$WORK/run$n/"
}

build_once 1
build_once 2

ARCH=$(dpkg --print-architecture)
DEB=sbfspot_3.9.12-1_$ARCH.deb

# Reproducibility: the second build must be byte-identical.
sha1=$(sha256sum "$WORK/run1/$DEB" | cut -d' ' -f1)
sha2=$(sha256sum "$WORK/run2/$DEB" | cut -d' ' -f1)
echo "sha256 build 1: $sha1"
echo "sha256 build 2: $sha2"
if [ "$sha1" != "$sha2" ]; then
    echo "::error::the two builds differ (not reproducible)" >&2
    exit 1
fi

# Lintian: any tag line (E/W/I/P/X/C/O prefix) is a failure. Overrides in
# debian/ already hide the documented ones.
# lintian runs as an unprivileged user (it warns when run as root).
id builder >/dev/null 2>&1 || useradd -m builder
cd "$WORK/run1"
set +e
runuser -u builder -- lintian --pedantic --display-info --display-experimental \
    "sbfspot_3.9.12-1_$ARCH.changes" > "$WORK/lintian-$ARCH.txt" 2>&1
lrc=$?
set -e
cat "$WORK/lintian-$ARCH.txt"
if grep -E '^[EWIPXCO]: ' "$WORK/lintian-$ARCH.txt" >/dev/null; then
    echo "::error::lintian reported tags (see log above)" >&2
    exit 1
fi
echo "lintian exit code: $lrc (no tags reported)"

# Source package (amd64 job only; it does not depend on the architecture).
if [ "$ARCH" = amd64 ]; then
    rm -rf /build
    mkdir -p /build
    cp "$WORK/sbfspot_3.9.12.orig.tar.gz" /build/
    tar xzf /build/sbfspot_3.9.12.orig.tar.gz -C /build
    cp -a "$WORK/debian" "/build/$PKG_DIR/"
    (cd "/build/$PKG_DIR" && dpkg-buildpackage -S -us -uc -d)
    cp /build/sbfspot_3.9.12-1.dsc /build/sbfspot_3.9.12-1.debian.tar.xz \
       /build/sbfspot_3.9.12-1_source.changes "$WORK/run1/"
    cp "$WORK/sbfspot_3.9.12.orig.tar.gz" "$WORK/run1/"
    cd "$WORK/run1"
    set +e
    runuser -u builder -- lintian --pedantic --display-info --display-experimental \
        sbfspot_3.9.12-1.dsc > "$WORK/lintian-source.txt" 2>&1
    set -e
    cat "$WORK/lintian-source.txt"
    if grep -E '^[EWIPXCO]: ' "$WORK/lintian-source.txt" >/dev/null; then
        echo "::error::lintian reported tags on the source package" >&2
        exit 1
    fi
fi

cp "$WORK/run1/$DEB" "$WORK/run1/sbfspot_3.9.12-1_$ARCH.buildinfo" \
   "$WORK/run1/sbfspot_3.9.12-1_$ARCH.changes" "$OUT/"
if [ "$ARCH" = amd64 ]; then
    cp "$WORK/run1/sbfspot_3.9.12-1.dsc" "$WORK/run1/sbfspot_3.9.12-1.debian.tar.xz" \
       "$WORK/run1/sbfspot_3.9.12-1_source.changes" \
       "$WORK/run1/sbfspot_3.9.12.orig.tar.gz" "$OUT/"
fi
(cd "$OUT" && sha256sum -- * > SHA256SUMS)
cat "$OUT/SHA256SUMS"

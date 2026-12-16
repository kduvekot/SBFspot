#!/bin/sh
# Build the apt repository tree (reprepro) from scratch on every run.
#
#   publish-apt.sh <artifacts-dir> <published-dir> <out-dir>
#
# <artifacts-dir>: one subdirectory per architecture (amd64, arm64, armhf), each
#   the artifact of a build-deb run with its SHA256SUMS. The amd64 directory also
#   holds the source package. These are the NEW packages.
# <published-dir>: a checkout of the published gh-pages branch (may be empty
#   for a first publish). Its pool/ is re-added, so the tree keeps every package.
# <out-dir>: receives only dists/ and pool/ (the served tree). No database.
#
# reprepro's database lives in a temporary base directory that is deleted at
# the end, so it is never served. Signing: if SIGN_KEY_ID is set, the Release
# file is signed with that key (real publish). Without it the tree is UNSIGNED.
set -eu

ARTIFACTS=$1
PUBLISHED=$2
OUT=$3
ARCHES="amd64 arm64 armhf"
VERSION=3.9.12-1
CODENAME=trixie

fail() { echo "::error::$*" >&2; exit 1; }

# 1. Checksums of every new artifact file against the build's own SHA256SUMS.
for a in $ARCHES; do
    [ -f "$ARTIFACTS/$a/SHA256SUMS" ] || fail "no SHA256SUMS in $a"
    (cd "$ARTIFACTS/$a" && sha256sum -c --quiet SHA256SUMS) \
        || fail "sha256 mismatch in $a"
    echo "sha256 OK: $a ($(wc -l < "$ARTIFACTS/$a/SHA256SUMS") files)"
done

# 2. Each new .deb is the package we expect for its architecture.
for a in $ARCHES; do
    deb="$ARTIFACTS/$a/sbfspot_${VERSION}_$a.deb"
    [ -f "$deb" ] || fail "missing $deb"
    [ "$(dpkg-deb -f "$deb" Package)" = sbfspot ] || fail "$deb is not sbfspot"
    [ "$(dpkg-deb -f "$deb" Version)" = "$VERSION" ] || fail "$deb has the wrong version"
    [ "$(dpkg-deb -f "$deb" Architecture)" = "$a" ] || fail "$deb has the wrong architecture"
done
dsc="$ARTIFACTS/amd64/sbfspot_${VERSION}.dsc"
[ -f "$dsc" ] || fail "missing source package $dsc"

# 3. Temporary base directory with the configuration and reprepro's database.
BASE=$(mktemp -d)
trap 'rm -rf "$BASE"' EXIT
mkdir -p "$BASE/conf"
{
    echo "Origin: sbfspot (unofficial)"
    echo "Label: sbfspot"
    echo "Codename: $CODENAME"
    echo "Suite: $CODENAME"
    echo "Architectures: amd64 arm64 armhf source"
    echo "Components: main"
    echo "Description: Unofficial SBFspot packages (CC BY-NC-SA 3.0, not DFSG-free)"
    if [ -n "${SIGN_KEY_ID:-}" ]; then
        echo "SignWith: $SIGN_KEY_ID"
    fi
} > "$BASE/conf/distributions"

# 4a. Packages already published. Their files are in published pool/, next to
#     each other (a .dsc needs its .orig.tar.gz and .debian.tar.xz beside it).
#     A file that is also a new artifact is skipped here and added from the
#     artifacts below, so nothing is added twice.
if [ -d "$PUBLISHED/pool" ]; then
    find "$PUBLISHED/pool" -type f -name '*.deb' | sort | while read -r f; do
        name=$(basename "$f")
        case "$name" in
            sbfspot_${VERSION}_*.deb) continue ;;
        esac
        reprepro -b "$BASE" includedeb "$CODENAME" "$f"
    done
    find "$PUBLISHED/pool" -type f -name '*.dsc' | sort | while read -r f; do
        case "$(basename "$f")" in
            "sbfspot_${VERSION}.dsc") continue ;;
        esac
        reprepro -b "$BASE" includedsc "$CODENAME" "$f"
    done
fi

# 4b. The new, verified artifacts.
for a in $ARCHES; do
    reprepro -b "$BASE" includedeb "$CODENAME" "$ARTIFACTS/$a/sbfspot_${VERSION}_$a.deb"
done
reprepro -b "$BASE" includedsc "$CODENAME" "$dsc"

# 5. Copy only the served parts. The database stays in $BASE and is deleted.
rm -rf "$OUT"
mkdir -p "$OUT"
cp -a "$BASE/dists" "$BASE/pool" "$OUT/"

# 6. Report what the tree contains.
echo "== tree (served part)"
(cd "$OUT" && find . -type f | sort)
echo "== Release"
cat "$OUT/dists/$CODENAME/Release"
if [ -z "${SIGN_KEY_ID:-}" ]; then
    echo "UNSIGNED: no SIGN_KEY_ID set (dry run)."
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "## apt tree ($( [ -n "${SIGN_KEY_ID:-}" ] && echo signed || echo UNSIGNED dry run ))"
        echo
        echo "| File | sha256 |"
        echo "|---|---|"
        for f in $(cd "$OUT" && find "dists/$CODENAME" -type f \( -name Release -o -name Packages -o -name Packages.gz -o -name Sources.gz \) | sort); do
            echo "| $f | \`$(sha256sum "$OUT/$f" | cut -d' ' -f1)\` |"
        done
    } >> "$GITHUB_STEP_SUMMARY"
fi

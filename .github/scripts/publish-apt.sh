#!/bin/sh
# Build an apt repository tree (reprepro) from the verified sbfspot artifacts.
#
#   publish-apt.sh <artifacts-dir> <repo-dir>
#
# <artifacts-dir> holds one subdirectory per architecture (amd64, arm64, armhf),
# each the artifact of a build-deb run with its SHA256SUMS. The amd64 directory
# also holds the source package. <repo-dir> is created and receives the tree.
#
# Signing: if SIGN_KEY_ID is set in the environment, the Release file is signed
# with that key (real publish). Without it the tree is UNSIGNED (dry run).
set -eu

ARTIFACTS=$1
REPO=$2
ARCHES="amd64 arm64 armhf"
VERSION=3.9.12-1
CODENAME=trixie

fail() { echo "::error::$*" >&2; exit 1; }

# 1. Checksums of every artifact file against the build's own SHA256SUMS.
for a in $ARCHES; do
    [ -f "$ARTIFACTS/$a/SHA256SUMS" ] || fail "no SHA256SUMS in $a"
    (cd "$ARTIFACTS/$a" && sha256sum -c --quiet SHA256SUMS) \
        || fail "sha256 mismatch in $a"
    echo "sha256 OK: $a ($(wc -l < "$ARTIFACTS/$a/SHA256SUMS") files)"
done

# 2. Each .deb is the package we expect for its architecture.
for a in $ARCHES; do
    deb="$ARTIFACTS/$a/sbfspot_${VERSION}_$a.deb"
    [ -f "$deb" ] || fail "missing $deb"
    [ "$(dpkg-deb -f "$deb" Package)" = sbfspot ] || fail "$deb is not sbfspot"
    [ "$(dpkg-deb -f "$deb" Version)" = "$VERSION" ] || fail "$deb has the wrong version"
    [ "$(dpkg-deb -f "$deb" Architecture)" = "$a" ] || fail "$deb has the wrong architecture"
done
dsc="$ARTIFACTS/amd64/sbfspot_${VERSION}.dsc"
[ -f "$dsc" ] || fail "missing source package $dsc"

# 3. Repository configuration.
rm -rf "$REPO"
mkdir -p "$REPO/conf"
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
} > "$REPO/conf/distributions"

# 4. Add the packages. reprepro copies the files into the pool.
for a in $ARCHES; do
    reprepro -b "$REPO" includedeb "$CODENAME" "$ARTIFACTS/$a/sbfspot_${VERSION}_$a.deb"
done
reprepro -b "$REPO" includedsc "$CODENAME" "$dsc"

# 5. Report what the tree contains.
echo "== tree"
(cd "$REPO" && find . -type f | sort)
echo "== Release"
cat "$REPO/dists/$CODENAME/Release"
if [ -z "${SIGN_KEY_ID:-}" ]; then
    echo "UNSIGNED: no SIGN_KEY_ID set (dry run)."
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
        echo "## apt tree ($( [ -n "${SIGN_KEY_ID:-}" ] && echo signed || echo UNSIGNED dry run ))"
        echo
        echo "| File | sha256 |"
        echo "|---|---|"
        for f in $(cd "$REPO" && find "dists/$CODENAME" -type f \( -name Release -o -name Packages -o -name Packages.gz -o -name Sources.gz \) | sort); do
            echo "| $f | \`$(sha256sum "$REPO/$f" | cut -d' ' -f1)\` |"
        done
    } >> "$GITHUB_STEP_SUMMARY"
fi

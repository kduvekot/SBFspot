#!/bin/sh
# Replaces the served parts of the gh-pages branch with a freshly built tree and
# pushes it. The push uses the deploy key through GIT_SSH_COMMAND (set by the
# workflow); it is never a force push.
#
#   publish-gh-pages.sh <mode> <tree-dir> <readme-source> <run-id> <work-dir>
#
#   mode dry   : clone, replace, commit locally, then `git push --dry-run`
#                (checks the deploy key and the ruleset without writing).
#   mode real  : the same, then a real `git push` (no force).
#
# <tree-dir> holds dists/, pool/ and sbfspot-archive-keyring.asc (publish-apt.sh
# output). The whole tree is rebuilt from the published pool, so replacing
# dists/ and pool/ loses nothing.
set -eu

MODE=$1
TREE=$2
README_SRC=$3
RUN_ID=$4
WORK=$5
REPO=${REPO:?REPO must be set, e.g. kduvekot/SBFspot}
# GH_PAGES_URL overrides the remote (used to test locally with a file:// repository).
GH_PAGES_URL=${GH_PAGES_URL:-git@github.com:$REPO.git}
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

case "$MODE" in dry|real) ;; *) echo "::error::mode must be dry or real" >&2; exit 2 ;; esac
[ -d "$TREE/dists" ] && [ -d "$TREE/pool" ] || { echo "::error::tree $TREE has no dists/ or pool/" >&2; exit 1; }
[ -f "$TREE/sbfspot-archive-keyring.asc" ] || { echo "::error::tree has no public key" >&2; exit 1; }
[ -f "$README_SRC" ] || { echo "::error::no README source $README_SRC" >&2; exit 1; }
# Resolve the README path now: the script changes directory before it copies it.
README_SRC=$(cd "$(dirname "$README_SRC")" && pwd)/$(basename "$README_SRC")

rm -rf "$WORK/gh-pages"
git clone -q --depth 1 --branch gh-pages "$GH_PAGES_URL" "$WORK/gh-pages"
cd "$WORK/gh-pages"

git rm -r -q --ignore-unmatch -- dists pool >/dev/null 2>&1 || true
rm -rf dists pool
cp -a "$TREE/dists" "$TREE/pool" .
cp "$TREE/sbfspot-archive-keyring.asc" sbfspot-archive-keyring.asc
cp "$README_SRC" README.md
# The landing page is generated from the same text as README.md.
python3 "$SCRIPT_DIR/render-index.py" "$README_SRC" > index.html
git add -- dists pool sbfspot-archive-keyring.asc README.md index.html

if git diff --cached --quiet; then
    echo "gh-pages already has this tree; nothing to push"
    exit 0
fi

git -c user.name="apt publish" \
    -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    commit -q -m "apt repository: update from build run $RUN_ID"
echo "commit to push: $(git log -1 --format='%h %s')"

set +e
if [ "$MODE" = dry ]; then
    out=$(git push --dry-run origin gh-pages 2>&1)
else
    out=$(git push origin gh-pages 2>&1)
fi
rc=$?
set -e
echo "$out"
[ "$rc" -eq 0 ] || { echo "::error::push to gh-pages ($MODE) failed (rc=$rc)" >&2; exit 1; }
echo "gh-pages push ($MODE) OK"

#!/bin/sh
# Install the built sbfspot .deb into a clean debian:trixie container (no build
# dependencies) and check it. Any failed check exits non-zero.
#
#   verify-deb.sh <path-to-deb>
#
# Run as root inside debian:trixie, see .github/workflows/build-deb.yml.
set -eu

DEB=$1
ARCH=$(dpkg --print-architecture)
TMP=$(mktemp -d)
FAILS=0

pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*" >&2; FAILS=$((FAILS + 1)); }
check() { # check <description> <command...>
    desc=$1
    shift
    if "$@"; then pass "$desc"; else fail "$desc"; fi
}

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
# Runtime dependencies come from apt; the build dependencies are not installed.
# systemd gives systemd-analyze; sqlite3 is the CLI used for the schema check.
apt-get install -y -q --no-install-recommends "$DEB" \
    systemd sqlite3 binutils ca-certificates

BIN=/usr/libexec/sbfspot/SBFspot

# Evidence in the log: the package's Depends as built (not what apt resolved).
echo "--- Depends of the .deb:"
dpkg-deb -f "$DEB" Depends

# --- binary runs and reports SQLite support -------------------------------
check "SBFspot -version prints 3.9.12" \
    sh -c 'test "$(SBFspot -version)" = 3.9.12'
check "SBFspot -? reports SQLite support" \
    sh -c 'SBFspot -? 2>&1 | grep -q "with SQLite support"'
check "SBFspot links the SQLite library" \
    sh -c 'SBFspot -? 2>&1 | grep -q "SQLite V"'

# --- shared libraries -----------------------------------------------------
ldd "$BIN" > "$TMP/ldd.txt" 2>&1 || true
check "ldd: no library 'not found'" \
    sh -c "! grep -q 'not found' '$TMP/ldd.txt'"
# Boost is not a run-time dependency: the linker drops it (--as-needed), so
# it is not checked here.
check "ldd: libsqlite3 and libbluetooth resolved" \
    sh -c "grep -q libsqlite3 '$TMP/ldd.txt' && grep -q libbluetooth '$TMP/ldd.txt'"

# --- ELF class, machine and interpreter (per architecture) ----------------
readelf -h "$BIN" > "$TMP/elf-h.txt"
readelf -l "$BIN" > "$TMP/elf-l.txt"
# Evidence in the log for every run: the ELF header and attribute tags.
echo "--- readelf -h (class, machine):"
grep -E 'Class:|Machine:' "$TMP/elf-h.txt"
echo "--- readelf -A (ABI attributes):"
readelf -A "$BIN" | grep -E 'Tag_CPU|Tag_FP|Tag_ABI' || echo "(no ARM attributes: not an ARM binary)"
case $ARCH in
    amd64)
        want_class='ELF64'
        want_machine='X86-64'
        want_interp='/lib64/ld-linux-x86-64.so.2'
        ;;
    arm64)
        want_class='ELF64'
        want_machine='AArch64'
        want_interp='/lib/ld-linux-aarch64.so.1'
        ;;
    armhf)
        want_class='ELF32'
        want_machine='ARM'
        want_interp='/lib/ld-linux-armhf.so.3'
        ;;
    *)
        echo "FAIL: no expectations defined for architecture $ARCH" >&2
        exit 1
        ;;
esac
check "ELF class is $want_class on $ARCH" \
    sh -c "grep -q 'Class:.*$want_class' '$TMP/elf-h.txt'"
check "ELF machine is $want_machine" \
    sh -c "grep -q 'Machine:.*$want_machine' '$TMP/elf-h.txt'"
check "interpreter is $want_interp" \
    sh -c "grep -q 'Requesting program interpreter: $want_interp' '$TMP/elf-l.txt'"

# Architecture-specific ABI checks. armhf is built for ARMv6 + VFPv2 (the
# Raspberry Pi 1 / Zero CPU); a binary with other tags would crash there.
arch_specific_checks() {
    case $ARCH in
        armhf)
            readelf -A "$BIN" > "$TMP/elf-A.txt"
            check "ABI tag Tag_CPU_arch is v6" grep -q 'Tag_CPU_arch: v6$' "$TMP/elf-A.txt"
            check "ABI tag Tag_FP_arch is VFPv2" grep -q 'Tag_FP_arch: VFPv2$' "$TMP/elf-A.txt"
            ;;
    esac
}
arch_specific_checks

# --- system user from sysusers ---------------------------------------------
check "system user sbfspot exists" id sbfspot

# --- runner without inverter configs fails cleanly ---------------------------
set +e
sbfspot-run spot > "$TMP/run.txt" 2>&1
rc=$?
set -e
check "sbfspot-run spot without configs exits 1" test "$rc" -eq 1
check "sbfspot-run spot says 'no *.cfg files'" \
    grep -q 'no \*\.cfg files' "$TMP/run.txt"

# --- SQLite schema from the shipped example ----------------------------------
sqlite3 "$TMP/test.db" < /usr/share/doc/sbfspot/examples/CreateSQLiteDB.sql
tables=$(sqlite3 "$TMP/test.db" .tables)
echo "tables: $tables"
for t in Config Inverters SpotData DayData MonthData EventData Consumption SpotDataX; do
    check "schema has table $t" sh -c "echo '$tables' | tr -s ' ' '\n' | grep -qx '$t'"
done

# --- systemd units ---------------------------------------------------------
UNITS="/usr/lib/systemd/system/sbfspot-spot.service \
/usr/lib/systemd/system/sbfspot-spot.timer \
/usr/lib/systemd/system/sbfspot-archive.service \
/usr/lib/systemd/system/sbfspot-archive.timer"
# --man=no: the debian:trixie image excludes /usr/share/man, so the Documentation=
# man pages cannot be found there. The man pages are checked from the .deb below.
check "systemd-analyze verify on the installed units" \
    systemd-analyze verify --man=no $UNITS
check "man pages SBFspot.1 and sbfspot-run.8 are in the .deb" \
    sh -c "dpkg -c '$DEB' | grep -q 'usr/share/man/man1/SBFspot.1.gz' && dpkg -c '$DEB' | grep -q 'usr/share/man/man8/sbfspot-run.8.gz'"

# --- purge leaves no files behind ------------------------------------------
# Shared directories such as /usr/bin or /etc belong to other packages and are
# not checked; only files and sbfspot-specific directories must be gone.
: > "$TMP/files.txt"
: > "$TMP/sbdirs.txt"
dpkg -L sbfspot | while read -r p; do
    if [ -d "$p" ] && [ ! -L "$p" ]; then
        case $p in *sbfspot*) echo "$p" >> "$TMP/sbdirs.txt" ;; esac
    else
        echo "$p" >> "$TMP/files.txt"
    fi
done
apt-get purge -y -q sbfspot
left=""
while read -r f; do
    if [ -e "$f" ] || [ -L "$f" ]; then left="$left $f"; fi
done < "$TMP/files.txt"
while read -r d; do
    if [ -d "$d" ]; then left="$left $d/"; fi
done < "$TMP/sbdirs.txt"
check "purge removed every packaged file and sbfspot directory" test -z "$left"
if [ -n "$left" ]; then echo "left:$left"; fi
# Created by sysusers, not by the package; dpkg never removes system users.
if getent passwd sbfspot >/dev/null; then
    echo "NOTE: user sbfspot remains after purge (system users are not removed by dpkg)"
fi

rm -rf "$TMP"
if [ "$FAILS" -ne 0 ]; then
    echo "$FAILS check(s) failed" >&2
    exit 1
fi
echo "all checks passed on $ARCH"

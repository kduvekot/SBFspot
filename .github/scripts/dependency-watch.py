#!/usr/bin/env python3
"""Weekly dependency watch for the SBFspot packages (read-only towards the repo).

    dependency-watch.py --repo-root . --buildinfo-dir buildinfo \\
        --findings findings.json [--sync-issues]

Checks, each one a finding with status ok, info, warn or fail:
  upstream-release     newest SBFspot/SBFspot V* tag vs the pinned V3.9.12
  build-env-<arch>     the compiler and build libraries of the last green build
                       (its .buildinfo) vs today's trixie (Raspbian for armhf)
  runtime-<arch>       the runtime libraries are still in the trixie index
  archive-keys-<d>     today's trixie InRelease verifies with the pinned keys
  our-key-expiry       the repository signing key, 90 days before its expiry
  live-repo            the live InRelease verifies with keys/sbfspot-archive-keyring.asc

With --sync-issues, each finding gets one open issue labelled `maintenance`
(title "dependency-watch: <id>", updated in place); an ok finding closes its
issue. Only the stdlib, gpg, gpgv, dpkg-deb and git are used; no compilation.
Pins below must match .github/scripts/make-rootfs.sh (checked at run time).
"""
import argparse
import datetime
import io
import json
import lzma
import os
import re
import subprocess
import sys
import urllib.parse
import urllib.request

PINNED_UPSTREAM = (3, 9, 12)
UPSTREAM_URL = "https://github.com/SBFspot/SBFspot.git"

BUILD_PKGS = ["g++", "gcc", "libboost-date-time-dev", "libboost-system-dev",
              "libbluetooth-dev", "libsqlite3-dev"]
BOOST_PKGS = {"libboost-date-time-dev", "libboost-system-dev"}
RUNTIME_PKGS = ["libbluetooth3", "libsqlite3-0", "libstdc++6", "libgcc-s1", "libc6"]

INDEXES = {
    "amd64": "http://deb.debian.org/debian/dists/trixie/main/binary-amd64/Packages.xz",
    "arm64": "http://deb.debian.org/debian/dists/trixie/main/binary-arm64/Packages.xz",
    "armhf": "http://archive.raspbian.org/raspbian/dists/trixie/main/binary-armhf/Packages.xz",
}

# Must match make-rootfs.sh: the keyring packages and the fingerprints pinned there.
ARCHIVE_KEYS = {
    "debian": {
        "deb_url": "http://deb.debian.org/debian/pool/main/d/debian-archive-keyring/"
                   "debian-archive-keyring_2025.1_all.deb",
        "deb_sha256": "9ea7778e443144ca490668737a8ab22dd3e748bb99e805e22ec055abeb3c7fac",
        "release": "http://deb.debian.org/debian/dists/trixie/InRelease",
        "keyrings": ["debian-archive-trixie-automatic.gpg", "debian-archive-trixie-stable.gpg"],
        "fprs": {"04B54C3CDCA79751B16BC6B5225629DF75B188BD",
                 "B8E5F13176D2A7A75220028078DBA3BC47EF2265",
                 "41587F7DB8C774BCCF131416762F67A0B2C39DE4"},
    },
    "raspbian": {
        "deb_url": "http://archive.raspbian.org/raspbian/pool/main/r/raspbian-archive-keyring/"
                   "raspbian-archive-keyring_20120528.4_all.deb",
        "deb_sha256": "eb2bc175ecfad128ece8222b42eefabd0a2846afd14f3af04364f4a047cbc88f",
        "release": "http://archive.raspbian.org/raspbian/dists/trixie/InRelease",
        "keyrings": ["raspbian-archive-keyring.gpg"],
        "fprs": {"A0DA38D0D76E8B5D638872819165938D90FDDD2E"},
    },
}

OUR_KEY_FPR = "A22250E47B214006F8C6D0D98762A3DD461730BC"
LIVE_INRELEASE = "https://kduvekot.github.io/SBFspot/dists/trixie/InRelease"
KEY_EXPIRY = datetime.date(2030, 12, 31)
KEY_WARN_DAYS = 90

ISSUE_LABEL = "maintenance"
ISSUE_PREFIX = "dependency-watch: "


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "sbfspot-dependency-watch"})
    with urllib.request.urlopen(req, timeout=300) as r:
        return r.read()


def finding(fid, status, summary, details=()):
    return {"id": fid, "status": status, "summary": summary, "details": list(details)}


def check_makerootfs_pins(repo_root):
    """The pins here must be the ones make-rootfs.sh uses; a drift is a finding."""
    text = open(os.path.join(repo_root, ".github/scripts/make-rootfs.sh"), encoding="utf-8").read()
    problems = []
    for name, cfg in ARCHIVE_KEYS.items():
        if cfg["deb_url"] not in text:
            problems.append(f"{name}: keyring URL not in make-rootfs.sh")
        for fpr in cfg["fprs"]:
            if fpr not in text:
                problems.append(f"{name}: fingerprint {fpr} not in make-rootfs.sh")
        if cfg["deb_sha256"] not in text:
            problems.append(f"{name}: keyring sha256 not in make-rootfs.sh")
    if problems:
        return finding("pins-match-make-rootfs", "fail", "pins here differ from make-rootfs.sh", problems)
    return finding("pins-match-make-rootfs", "ok", "pins match make-rootfs.sh")


def check_upstream():
    out = subprocess.run(["git", "ls-remote", "--tags", UPSTREAM_URL],
                         capture_output=True, text=True, check=True).stdout
    versions = set()
    for line in out.splitlines():
        m = re.search(r"refs/tags/V(\d+\.\d+\.\d+)$", line)
        if m:
            versions.add(tuple(int(x) for x in m.group(1).split(".")))
    newest = max(versions)
    newest_s = ".".join(map(str, newest))
    pinned_s = ".".join(map(str, PINNED_UPSTREAM))
    if newest > PINNED_UPSTREAM:
        return finding("upstream-release", "info",
                       f"SBFspot {newest_s} is out; we build V{pinned_s}",
                       [f"newest tag V{newest_s}, pinned V{pinned_s}",
                        "Review the release notes; a new upstream version needs a new debian/ version."])
    return finding("upstream-release", "ok", f"no upstream release newer than V{pinned_s}")


def read_buildinfo(path):
    text = open(path, encoding="utf-8").read()
    m = re.search(r"^Installed-Build-Depends:\n((?:[ \t].*\n?)*)", text, re.M)
    deps = {}
    if m:
        for line in m.group(1).splitlines():
            mm = re.match(r"\s*([^\s(]+) \(= ([^)]+)\)", line)
            if mm:
                deps[mm.group(1)] = mm.group(2)
    return deps


def read_index(url, wanted):
    """Versions of the wanted packages in a Packages.xz index (streamed)."""
    data = fetch(url)
    found = {}
    name = None
    with lzma.open(io.BytesIO(data), "rt", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line:
                name = None
            elif line.startswith("Package: "):
                name = line[len("Package: "):].strip()
            elif line.startswith("Version: ") and name in wanted and name not in found:
                found[name] = line[len("Version: "):].strip()
    return found


def check_index_and_env(buildinfo_dir, indexes):
    """build-env-<arch> and runtime-<arch> findings; indexes[arch] is filled once."""
    out = []
    for arch in INDEXES:
        wanted = set(BUILD_PKGS) | set(RUNTIME_PKGS)
        if arch not in indexes:
            indexes[arch] = read_index(INDEXES[arch], wanted)
        idx = indexes[arch]

        # runtime: present in the index for this arch
        missing = [p for p in RUNTIME_PKGS if p not in idx]
        if missing:
            out.append(finding(f"runtime-{arch}", "fail",
                               f"runtime packages missing from trixie index ({arch})",
                               [f"missing: {', '.join(missing)}"]))
        else:
            out.append(finding(f"runtime-{arch}", "ok",
                               f"runtime packages present in trixie index ({arch})",
                               [f"{p} {idx[p]}" for p in RUNTIME_PKGS]))

        # build environment: versions compared with the last green build
        bi = os.path.join(buildinfo_dir, arch, f"sbfspot_3.9.12-1_{arch}.buildinfo")
        if not os.path.exists(bi):
            out.append(finding(f"build-env-{arch}", "fail",
                               f"no .buildinfo for {arch}", [f"expected {bi}"]))
            continue
        built = read_buildinfo(bi)
        diffs, boost, gone = [], [], []
        for p in BUILD_PKGS:
            if p not in idx:
                gone.append(p)
            elif built.get(p) != idx[p]:
                line = f"{p}: built with {built.get(p)}, index now {idx[p]}"
                diffs.append(line)
                if p in BOOST_PKGS:
                    boost.append(line)
        if gone:
            out.append(finding(f"build-env-{arch}", "fail",
                               f"build packages missing from index ({arch})", gone))
        elif boost:
            out.append(finding(f"build-env-{arch}", "warn",
                               f"Boost changed in the index ({arch}): rebuild and new revision",
                               boost + ["Boost headers are compiled into the binary: a Debian "
                                        "security fix there means a rebuild with a new revision."]))
        elif diffs:
            out.append(finding(f"build-env-{arch}", "info",
                               f"build packages differ from the last green build ({arch})", diffs))
        else:
            out.append(finding(f"build-env-{arch}", "ok",
                               f"build packages unchanged since the last green build ({arch})",
                               [f"{p} {idx[p]}" for p in BUILD_PKGS]))
    return out


def run_gpg(args, **kw):
    return subprocess.run(["gpg", "--batch", *args], capture_output=True, text=True, **kw)


def verify_inrelease(inrelease_path, keyring_paths, pinned):
    """True if gpgv reports a good signature whose primary key is pinned."""
    cmd = ["gpgv", "--status-fd", "1"]
    for k in keyring_paths:
        cmd += ["--keyring", k]
    cmd.append(inrelease_path)
    r = subprocess.run(cmd, capture_output=True, text=True)
    primaries = set()
    for line in r.stdout.splitlines():
        if line.startswith("[GNUPG:] VALIDSIG "):
            fields = line.split()
            primaries.update({fields[1], fields[-1]})
    ok = bool(primaries & pinned)
    return ok, sorted(primaries), r.returncode


def check_archive_keys(distro, cfg, workdir):
    fid = f"archive-keys-{distro}"
    deb = fetch(cfg["deb_url"])
    import hashlib
    got = hashlib.sha256(deb).hexdigest()
    if got != cfg["deb_sha256"]:
        return finding(fid, "fail", "keyring package checksum does not match the pin",
                       [f"got {got}, pinned {cfg['deb_sha256']}"])
    deb_path = os.path.join(workdir, f"{distro}-keyring.deb")
    with open(deb_path, "wb") as f:
        f.write(deb)
    root = os.path.join(workdir, f"{distro}-keyring")
    subprocess.run(["dpkg-deb", "-x", deb_path, root], check=True)
    keyrings = [os.path.join(root, "usr/share/keyrings", k) for k in cfg["keyrings"]]
    rel_path = os.path.join(workdir, f"{distro}-InRelease")
    with open(rel_path, "wb") as f:
        f.write(fetch(cfg["release"]))
    ok, primaries, rc = verify_inrelease(rel_path, keyrings, cfg["fprs"])
    if ok:
        return finding(fid, "ok", f"{distro} trixie InRelease verifies with the pinned keys")
    return finding(fid, "fail", f"{distro} trixie InRelease does not verify with the pinned keys",
                   [f"gpgv exit {rc}; primary keys seen: {', '.join(primaries) or 'none'}",
                    f"pinned: {', '.join(sorted(cfg['fprs']))}"])


def check_raspbian_keyring_entry():
    """The armhf index entry of the Raspbian keyring package must still carry the pinned SHA256."""
    cfg = ARCHIVE_KEYS["raspbian"]
    data = fetch(INDEXES["armhf"])
    entries = []
    stanza = {}
    with lzma.open(io.BytesIO(data), "rt", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line:
                if stanza.get("Package") == "raspbian-archive-keyring":
                    entries.append(stanza)
                stanza = {}
            elif not line.startswith(" ") and ": " in line:
                k, v = line.split(": ", 1)
                stanza.setdefault(k, v)
    fid = "raspbian-keyring-entry"
    if not entries:
        return finding(fid, "fail", "raspbian-archive-keyring is missing from the armhf index")
    sums = sorted({e.get("SHA256", "") for e in entries})
    versions = sorted({e.get("Version", "") for e in entries})
    if sums == [cfg["deb_sha256"]]:
        return finding(fid, "ok", "armhf index entry matches the pinned keyring checksum",
                       [f"version {', '.join(versions)}"])
    return finding(fid, "warn", "armhf index entry of the Raspbian keyring changed: review the pin",
                   [f"index sha256 {', '.join(sums)}, pinned {cfg['deb_sha256']}",
                    f"index version {', '.join(versions)}",
                    "Update the pin in make-rootfs.sh and dependency-watch.py together, after checking the new package."])


def check_our_key(repo_root, today):
    path = os.path.join(repo_root, "keys/sbfspot-archive-keyring.asc")
    r = run_gpg(["--with-colons", "--show-keys", path])
    fpr = None
    expiry = None
    for line in r.stdout.splitlines():
        f = line.split(":")
        if f[0] == "fpr" and fpr is None:
            fpr = f[9]
        if f[0] == "pub":
            expiry = int(f[6]) if f[6] else None
    if fpr != OUR_KEY_FPR:
        return finding("our-key-expiry", "fail", "repository key fingerprint is not the pinned one",
                       [f"found {fpr}, pinned {OUR_KEY_FPR}"])
    exp_date = (datetime.datetime.fromtimestamp(expiry, datetime.timezone.utc).date()
                if expiry else KEY_EXPIRY)
    days = (exp_date - today).days
    if days <= 0:
        return finding("our-key-expiry", "fail", "repository key has expired", [f"expired {exp_date}"])
    if days <= KEY_WARN_DAYS:
        return finding("our-key-expiry", "warn", f"repository key expires in {days} days",
                       [f"expires {exp_date}: create a new key and publish it (see docs)"])
    return finding("our-key-expiry", "ok", f"repository key valid until {exp_date} ({days} days)")


def check_live_repo(repo_root, workdir):
    path = os.path.join(workdir, "live-InRelease")
    with open(path, "wb") as f:
        f.write(fetch(LIVE_INRELEASE))
    keyring = os.path.join(workdir, "sbfspot-archive-keyring.gpg")
    r = run_gpg(["--yes", "--dearmor", "-o", keyring,
                 os.path.join(repo_root, "keys/sbfspot-archive-keyring.asc")])
    if r.returncode != 0:
        return finding("live-repo", "fail", "cannot dearmor keys/sbfspot-archive-keyring.asc", [r.stderr])
    ok, primaries, rc = verify_inrelease(path, [keyring], {OUR_KEY_FPR})
    if ok:
        return finding("live-repo", "ok", "live InRelease verifies with keys/sbfspot-archive-keyring.asc")
    return finding("live-repo", "fail", "live InRelease does not verify with the repository key",
                   [f"gpgv exit {rc}; primary keys seen: {', '.join(primaries) or 'none'}"])


def render_body(f):
    lines = [f"**Status:** `{f['status']}`", "", f["summary"], ""]
    if f["details"]:
        lines += [f"- {d}" for d in f["details"]] + [""]
    lines += ["_Updated by the weekly dependency watch (`.github/workflows/dependency-watch.yml`). "
              "Read-only towards the repository: this issue is the only output._"]
    return "\n".join(lines)


def gh_api(method, path, payload=None):
    cmd = ["gh", "api", "-X", method, path]
    if payload is not None:
        cmd += ["--input", "-"]
    r = subprocess.run(cmd, input=json.dumps(payload) if payload is not None else None,
                       capture_output=True, text=True)
    if r.returncode != 0:
        # gh prints only the status line on stderr; the JSON error body goes to stdout.
        raise RuntimeError(f"gh api {method} {path}: {r.stderr.strip()} {r.stdout.strip()}".strip())
    return json.loads(r.stdout) if r.stdout.strip() else None


def sync_issues(findings, repo):
    try:
        gh_api("GET", f"repos/{repo}/labels/{urllib.parse.quote(ISSUE_LABEL)}")
    except RuntimeError as e:
        if "HTTP 404" not in str(e):
            raise
        gh_api("POST", f"repos/{repo}/labels",
               {"name": ISSUE_LABEL, "color": "0E8A16",
                "description": "Dependency and maintenance watch"})
    open_issues = {}
    page = 1
    while True:
        items = gh_api("GET", f"repos/{repo}/issues?state=open&labels={ISSUE_LABEL}"
                              f"&per_page=100&page={page}")
        if not items:
            break
        for it in items:
            if "pull_request" not in it:
                open_issues[it["title"]] = it["number"]
        if len(items) < 100:
            break
        page += 1
    for f in findings:
        title = ISSUE_PREFIX + f["id"]
        number = open_issues.get(title)
        if f["status"] == "ok":
            if number:
                gh_api("POST", f"repos/{repo}/issues/{number}/comments",
                       {"body": "Resolved: " + f["summary"] + "\n\n_Closed by the weekly dependency watch._"})
                gh_api("PATCH", f"repos/{repo}/issues/{number}", {"state": "closed"})
                print(f"closed #{number} {title}")
            continue
        body = render_body(f)
        if number:
            gh_api("PATCH", f"repos/{repo}/issues/{number}", {"body": body})
            print(f"updated #{number} {title}")
        else:
            created = gh_api("POST", f"repos/{repo}/issues",
                             {"title": title, "body": body, "labels": [ISSUE_LABEL]})
            print(f"opened #{created['number']} {title}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo-root", required=True)
    ap.add_argument("--buildinfo-dir", default="buildinfo")
    ap.add_argument("--findings", required=True)
    ap.add_argument("--sync-issues", action="store_true")
    ap.add_argument("--workdir", default=None)
    args = ap.parse_args()

    import tempfile
    workdir = args.workdir or tempfile.mkdtemp(prefix="dependency-watch-")
    os.makedirs(workdir, exist_ok=True)
    today = datetime.datetime.now(datetime.timezone.utc).date()

    # Each check either returns findings or fails; a failure is reported as a
    # "fail" finding under the check's own id, never skipped silently.
    checks = [
        ("pins-match-make-rootfs", lambda: check_makerootfs_pins(args.repo_root)),
        ("upstream-release", check_upstream),
        ("our-key-expiry", lambda: check_our_key(args.repo_root, today)),
        ("raspbian-keyring-entry", check_raspbian_keyring_entry),
        ("live-repo", lambda: check_live_repo(args.repo_root, workdir)),
    ]
    for distro in ARCHIVE_KEYS:
        checks.append((f"archive-keys-{distro}",
                       lambda d=distro: check_archive_keys(d, ARCHIVE_KEYS[d], workdir)))
    findings = []
    for cid, fn in checks:
        try:
            result = fn()
            findings.extend(result if isinstance(result, list) else [result])
        except Exception as e:
            findings.append(finding(cid, "fail", "check failed", [repr(e)]))
    try:
        findings += check_index_and_env(args.buildinfo_dir, {})
    except Exception as e:
        findings.append(finding("build-env-and-runtime", "fail", "check failed", [repr(e)]))

    with open(args.findings, "w", encoding="utf-8") as f:
        json.dump(findings, f, indent=2)
    for f in findings:
        print(f"[{f['status']:4}] {f['id']}: {f['summary']}")
        for d in f["details"]:
            print(f"         {d}")

    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as s:
            s.write("| check | status | summary |\n|---|---|---|\n")
            for f in findings:
                s.write(f"| `{f['id']}` | {f['status']} | {f['summary']} |\n")

    if args.sync_issues:
        repo = os.environ["GITHUB_REPOSITORY"]
        sync_issues(findings, repo)
    return 0


if __name__ == "__main__":
    sys.exit(main())

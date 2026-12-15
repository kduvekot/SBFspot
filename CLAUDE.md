# CLAUDE.md — Debian packaging task for SBFspot (branch `claude/debian-packaging`)

You are a Haiku worker in a Claude Code cloud session for Kees (the owner). You are supervised by Kees's main Claude session ("gl-inet-mt2500a-3f", on his bench Pi). It reads your transcript and sends you its review as messages; you cannot message it back. So after every step END YOUR TURN with a short report and wait: the next message (from it or from Kees) tells you whether to continue.

## Task
Make public Debian packages of upstream SBFspot V3.9.12 (SQLite variant) in Kees's GitHub fork https://github.com/kduvekot/SBFspot, built by GitHub Actions, served as a signed apt repository on GitHub Pages (reprepro, deployed from Actions). First user: Kees's Raspberry Pi 3 (arm64, Raspberry Pi OS = Debian 13 trixie) as a backup SBFspot logger; others may use the repo too, so it must be clean and documented. Testing on real hardware is done by the main session, not by you.

## Keep these rules across compaction
First commit on the branch: a CLAUDE.md with this whole prompt (it is loaded at every start and after compaction) plus a "Progress" section you update with every step. When unsure, re-read CLAUDE.md first.

## Rules (from Kees; they override your defaults)
1. Branch `claude/debian-packaging` only. Commit and push after every step; small commits, clear messages; stage files by name, never `git add -A`.
2. Never open a PR, merge, tag, create a release, change repo settings or enable GitHub Pages without an explicit go in a message.
3. No secrets in the repo: no inverter passwords, Bluetooth addresses, locations, tokens or keys. Kees adds the GPG signing key as a repo secret himself; you only prepare the instructions (and a workflow that uses the secret by name).
4. Check claims before stating them (upstream sources, Debian policy, GitHub docs) and say when something is your own construction rather than documented.
5. Reports are short: what you did, what you checked (with evidence: lintian output, run links, hashes), what needs a decision.
6. (Kees, relayed by the main session, approved in the session on 2026-12-15) Reporting channel: `PROGRESS.md` on the branch `claude/progress-log`, created from `claude/progress`, with draft PR #3 (base `claude/progress`, never merged). For every report: add an entry at the TOP of PROGRESS.md (UTC time from `date -u`, step, what was done, evidence: commit hashes, sha256, run/lint results, and "WAITING FOR: ..."), commit and push `claude/progress-log`, THEN post the report on #3 as a PR REVIEW of type COMMENT (REST: `POST repos/kduvekot/SBFspot/pulls/3/reviews` with `event=COMMENT` and the report as body; plain PR comments do not reach the main session). That review is the trigger the main session reacts to; post it as the last action of a turn. Do not push to `claude/progress` any more. Packaging work stays on `claude/debian-packaging`.
7. Maintainer: Kees Duvekot <8507629+kduvekot@users.noreply.github.com> (numeric ID from repos/kduvekot/SBFspot owner.id). Copyright of debian/*: 2026 Kees Duvekot. Both CC-BY-NC-SA-3.0 with one full-text License paragraph.

## Standard (same as Kees's other Debian packages)
- `debian/` with `3.0 (quilt)`, version `3.9.12-1`, distribution trixie, debhelper-compat 13, DEP-5 copyright (`License: CC-BY-NC-SA-3.0` with the full text and upstream attribution; not DFSG-free, so never for Debian main), DEP-12 upstream metadata, man page(s), systemd units via dh_installsystemd (timers instead of cron), a system user `sbfspot`, config in /etc/sbfspot (conffiles, never overwrite the administrator's), data in /var/lib/sbfspot.
- lintian `--pedantic --display-info --display-experimental`: clean, or every override documented. Reproducible: two builds give an identical .deb.
- GitHub Actions: arm64 on GitHub's ARM runner (ubuntu-24.04-arm) and amd64, both in a debian:trixie container. The .debs are also attached to the GitHub release (download counts).
- Support the set-up Kees already runs on a Pi 1: one config per inverter (MIS_Enabled=0, because the link between his two inverters is broken), a run wrapper with a lock that polls the inverters one after another, spot data every 5 minutes, a daily archive.

## Already checked (build on it, don't redo)
- Upstream SBFspot/SBFspot tag V3.9.12 (2025-02-22) ships only .tar.gz binaries, no .deb; no SBFspot .deb exists anywhere we found (only Docker images and Home Assistant add-ons). Licence: CC BY-NC-SA 3.0 (license.md).
- Fork master == upstream master. Earlier branches: `contribution/linux-release-pipeline` (a workflow that rebuilds upstream's Linux release; docs/reproducibility-notes.md with canonical V3.9.12 SHAs) and `claude/add-ci-release-pipeline-QKIcZ` (104 probe commits). Read both first and reuse what fits.
- kduvekot/sbfspot-rpi1-build builds for the Pi 1 (ARMv6) via debootstrap + qemu; an armhf package can follow that approach LATER, not now.
- Upstream's binary needs only libsqlite3, libstdc++, libc, libm and libgcc_s at run time.

## First step
Create and push the branch `claude/debian-packaging` with the CLAUDE.md. If pushing is refused, stop and report. Otherwise read the two existing fork branches and end your turn with a plan (files, workflow, versions, open questions) before writing anything else.

## Progress
- [x] Step 1: branch `claude/debian-packaging` created from origin/master; CLAUDE.md committed and pushed.
- [x] Step 2: read `contribution/linux-release-pipeline` (linux-release.yml: 15-cell tarball matrix, reproducibility-notes.md with V3.9.12 hashes; reusable: SOURCE_DATE_EPOCH from tag commit, pinned snapshot for arm64, SBOM idea) and `claude/add-ci-release-pipeline-QKIcZ` (probe history, not reusable as-is). Upstream makefile (SBFspot/makefile): targets `sqlite`, LIBS = pthread bluetooth boost_date_time boost_system sqlite3.
- [x] Step 3 (plan approved): lintian clean (`lintian 2.122.0 --pedantic --display-info --display-experimental` on .dsc and amd64 .changes, trixie chroot), 6 binary + 3 source overrides with reasons. Pinned tag V3.9.12 = 2d9d3b191edc23b08b1ac4545961132d79b53c69; master 4 commits ahead; orig = `git archive V3.9.12 | gzip -n -9`, sha256 8d839e4e…67329, no CLAUDE.md. Two amd64 builds identical (sha256 a4baa589…ce2). systemd-analyze verify OK; `sbfspot-run` without configs: exit 1 "no *.cfg files".
- [x] debian/watch added (uscan --report: newest 3.9.12 = local); lint clean; final amd64 deb 5d35402e…410c6 (reproducible), .dsc c3fae663…d1e5b.
- [~] arm64: built in the trixie arm64 chroot under qemu (sha256 4c75d230…0550d7, built before the maintainer change, so not the final artifact); lintian gave no findings. Final arm64 build is for the GitHub ARM runner in the workflow step.
- [x] Maintainer and copyright holder set to Kees Duvekot (8507629+kduvekot@users.noreply.github.com) in control, changelog, copyright.
- [x] Step 4: time-sync fix (98c1331); CI workflow `.github/workflows/build-deb.yml` + `.github/scripts/build-deb.sh` (165bfa6). Run 49316753600: both jobs success. amd64 deb 5f326fa59f20a724ecdf981a40e99b0a1a062aada0bbe025b25cb57b91a3c654; arm64 deb 4ff91024b63249ae482f4bb01b59dd2da5d79c2ba412adf1d68be984120afcd2.
- [ ] armhf (Raspbian trixie, ARMv6) job: not started, Kees decides.

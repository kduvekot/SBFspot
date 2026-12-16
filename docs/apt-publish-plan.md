# Plan: signed apt repository for the sbfspot packages

Status: PLAN ONLY. Nothing here is implemented or pushed. Each step needs Kees's go.

## Decisions taken

- **Source of the packages:** the verified artifacts of the build run on the tagged commit. No rebuild for publishing. Before publishing, each `.deb`'s sha256 is compared with the `SHA256SUMS` of the build job, and the publish is refused unless every build and verify job of that run succeeded.
- **Suite and codename:** `trixie` for both Codename and Suite. Not `stable`, because `stable` moves to the next Debian release and users must keep getting trixie packages. A bookworm suite will get its own codename later (issue #2).
- **Architectures:** `amd64 arm64 armhf source`. Component `main`.
- **Trigger:** a release tag (for example `debian/3.9.12-1`) only publishes with Kees's explicit go for that release. Until then, `workflow_dispatch` only.
- **Pages source:** a `gh-pages` orphan branch, containing only the repository. Kees approves its creation himself. Kees then sets Settings > Pages > Source to "Deploy from a branch", `gh-pages`, `/ (root)`. The source stays "Deploy from a branch".
- **Branch protection (planned, Kees's ruleset):**
  - `gh-pages`: restrict updates, restrict deletions, block force pushes. The only bypass is "Deploy keys". No user or app bypass.
  - `master`: no deletions, no force pushes, a pull request required, no bypass.
  - After the `gh-pages` ruleset is active, nobody pushes to `gh-pages` directly, including the maintainer's sessions. All `gh-pages` changes go through the publish workflow. `master` changes go through a pull request only.
- **Push credential:** a deploy key, not `GITHUB_TOKEN`. Pushes made with `GITHUB_TOKEN` do not trigger a Pages build (GitHub Pages docs). The deploy key's private half is the secret `GH_PAGES_DEPLOY_KEY`; its public half is added to the repository by Kees, with write access.

## Steps of the publish workflow (draft)

1. Inputs: the run id of the build on the tagged commit (or the current run for `workflow_dispatch`).
2. Download the artifacts `sbfspot-amd64`, `sbfspot-arm64`, `sbfspot-armhf`. Check that the verify jobs of that run are all `success`. Otherwise stop.
3. Compare each `.deb` and `.dsc` sha256 with the `SHA256SUMS` in its artifact. Stop on any mismatch.
4. Check out `gh-pages` into a directory of its own.
5. Write `conf/distributions`: Origin, Label, Codename `trixie`, Suite `trixie`, Architectures `amd64 arm64 armhf source`, Components `main`, SignWith from the signing key id.
6. Import the signing key from the secret `APT_SIGNING_KEY` (armored private key). The key id comes from the secret `APT_SIGNING_KEY_ID`. Delete the key from the runner when the job ends.
7. Build the tree from scratch in a temporary base directory (reprepro's database lives there, never on the served tree): re-add every `.deb` and `.dsc` already in the published `pool/` (from a read-only checkout of `gh-pages`), then the three new `.deb`s and the source package from the verified artifacts. Only `dists/` and `pool/` are copied out; the base directory is deleted at the end.
8. Publish the public key as `sbfspot-archive-keyring.asc` in `gh-pages`. Its fingerprint is written into the README on `gh-pages`.
9. Commit and push `gh-pages`.
10. Attach the three `.deb`s to the GitHub release for the tag (download counts).

## Pushing gh-pages over SSH

- The workflow writes the deploy key to a file with mode 0600 and sets `GIT_SSH_COMMAND` to use only that key.
- `known_hosts` is not taken blindly from `ssh-keyscan`. The job scans github.com, computes each host key's SHA256 fingerprint, and fails unless it matches GitHub's documented fingerprints:
  - ED25519: `SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU`
  - ECDSA: `SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM`
  - RSA: `SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s`
  (from https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints, read on 2026-12-14. The keys themselves were not compared in this session, because no SSH client is installed here.)
- The job removes the deploy key file when it ends.
- The fingerprints above were verified by the main session with `ssh-keyscan github.com | ssh-keygen -lf -`; all three match.

## workflow_dispatch inputs (what exists today)

The publish workflow `publish-apt.yml` on `debian/latest` has two inputs:
- `run_id` (required): the build-deb run whose verified artifacts are used.
- `dry_run` (default true): true builds, signs, verifies and checks the gh-pages push, and pushes nothing; false publishes.

There is no `action` input yet. The emergency actions are planned for the next PR, not implemented:
- publishing an already-published run again is idempotent: the tree is rebuilt from the published pool plus the same verified artifacts, and the release is checked (identical assets: nothing created; any difference: refused). This replaces the earlier "republish" idea.
- `remove` (planned, next PR): rebuild the tree from the pool without the given version, then re-sign.
- `resign` (planned, next PR): re-export the indexes with the current signing key, for example after a key change.

Rules for every run (implemented):
- The six build and verify jobs of the source run must be `success`.
- The `.deb` checksums must match the build's `SHA256SUMS`, and the package, version and architecture must be right.
- The package inputs (debian/**, the build and verify scripts, the build workflow) must be unchanged since the source build run. Otherwise the run refuses: "build first".
- The signing key must be the pinned fingerprint; `InRelease` and `Release.gpg` must verify against it before anything is pushed.
- The deploy key is the only way the workflow pushes to `gh-pages`. It is written with mode 0600, `known_hosts` is pinned to GitHub's documented fingerprints, and the push is never forced.
- A real publish with an existing release: the release is checked first; identical assets are skipped, any difference refuses.

## Open questions for Kees

1. Done: `gh-pages` created (4051582) with your approval in this session.
2. Done: the signing key owner is Kees (generated on his computer, see above).
3. Whether a tag triggers a release by default, or only with a per-release go.
4. The Pages URL: `https://kduvekot.github.io/SBFspot/` is an assumption, to be confirmed when Pages is enabled.

## Build environment (no Docker)

- amd64 and arm64 are built in a trixie rootfs made with debootstrap from deb.debian.org on the native runner (ubuntu-24.04 and ubuntu-24.04-arm). armhf uses a Raspbian trixie rootfs under qemu-arm-static. Both come from `.github/scripts/make-rootfs.sh`.
- Keys: the archive's own debian-archive-keyring package (2025.1, sha256 pinned) and the trixie signing keys pinned by fingerprint: 04B54C3CDCA79751B16BC6B5225629DF75B188BD (automatic, primary), B8E5F13176D2A7A75220028078DBA3BC47EF2265 (automatic, signing subkey), 41587F7DB8C774BCCF131416762F67A0B2C39DE4 (stable). Release.gpg must have a good signature from one of them.
- Why: Docker Hub refused anonymous pulls (`toomanyrequests`, run 49898543107).
- Fallback, documented, not in use: `public.ecr.aws/docker/library/debian:trixie`, pinned by digest (amd64 sha256:1c2fd3096624441883bc13fd646c376664b3ee8a990fde0f6246e567349512e9, arm64 sha256:5f7804931eafcc35b5b18ed000c1858c88a5773ff78e1316e6bb6d10d0615fa0), read 2026-12-16. A digest change is a deliberate edit.


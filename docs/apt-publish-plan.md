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

## workflow_dispatch inputs (emergencies, so the branch is never opened by hand)

With both rulesets active, no session and no person pushes to `gh-pages`. Every change goes through the publish workflow, which takes these inputs:

- `action`: one of
  - `publish`: add the verified `.deb`s of a given build run and commit to the pool.
  - `republish`: rebuild the indexes and signatures from the `.deb`s already in the pool.
  - `remove`: rebuild from the pool without the given version (not yet implemented in the script), then re-sign.
  - `resign`: re-export the indexes with the current signing key (for example after a key change).
- `run_id` or `commit`: the build run whose verified artifacts are used (for `publish`).
- `version`: the package version (for `remove`).

Rules for every run:
- Each run writes a summary to `$GITHUB_STEP_SUMMARY`: what changed, and the sha256 of the `Release`, `InRelease` and `Packages` files before and after.
- `publish` and `remove` refuse to run unless all verify jobs of the source run are `success`.
- The deploy key is the only way the workflow pushes to `gh-pages`.

These inputs are documented for maintainers in the README on `gh-pages` (maintainer section).

## Signing key

- Kees generates the key himself, on his own computer: RSA 4096, valid 5 years, no passphrase.
- Secret `APT_SIGNING_KEY`: the armored private key, set by Kees. Never stored in the repository.
- Secret `APT_SIGNING_KEY_ID`: the key id, set by Kees.
- Kees sends the public key for the repository (`sbfspot-archive-keyring.asc`).

## User instructions (draft, for the README on gh-pages)

Put the key in place and add a deb822 source file:

```
sudo install -m 0644 sbfspot-archive-keyring.asc /usr/share/keyrings/sbfspot-archive-keyring.asc
```

`/etc/apt/sources.list.d/sbfspot.sources`:

```
Types: deb
URIs: https://kduvekot.github.io/SBFspot/
Suites: trixie
Components: main
Signed-By: /usr/share/keyrings/sbfspot-archive-keyring.asc
```

Then `sudo apt-get update && sudo apt-get install sbfspot`. apt picks the native architecture.

Optional pin (separate file, `/etc/apt/preferences.d/sbfspot.pref`), to keep the packages from this repository below the distribution's own:

```
Package: *
Pin: origin kduvekot.github.io
Pin-Priority: 100
```

## Dry run (implemented)

`.github/workflows/publish-apt.yml`, input `dry_run` (default true), input `run_id`:
- checks that the six build and verify jobs of the run are `success`;
- downloads the three artifacts and checks their sha256 against each `SHA256SUMS`, and the `.deb` package, version and architecture;
- checks out `gh-pages` read-only for the existing pool, builds the reprepro tree from scratch in a temporary base directory, UNSIGNED, and uploads only `dists/` and `pool/` as `apt-tree-dry-run-<run_id>`.
- No stored database: every publish, republish, remove and resign rebuilds the tree from the pool (Kees's decision, 2026-12-15). The database is never published.
- A real publish (`dry_run: false`) is refused until the secrets, deploy key and Pages are set up.

## Open questions for Kees

1. Done: `gh-pages` created (4051582) with your approval in this session.
2. Done: the signing key owner is Kees (generated on his computer, see above).
3. Whether a tag triggers a release by default, or only with a per-release go.
4. The Pages URL: `https://kduvekot.github.io/SBFspot/` is an assumption, to be confirmed when Pages is enabled.

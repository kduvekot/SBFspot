# Plan: signed apt repository for the sbfspot packages

Status: PLAN ONLY. Nothing here is implemented or pushed. Each step needs Kees's go.

## Decisions taken

- **Source of the packages:** the verified artifacts of the build run on the tagged commit. No rebuild for publishing. Before publishing, each `.deb`'s sha256 is compared with the `SHA256SUMS` of the build job, and the publish is refused unless every build and verify job of that run succeeded.
- **Suite and codename:** `trixie` for both Codename and Suite. Not `stable`, because `stable` moves to the next Debian release and users must keep getting trixie packages. A bookworm suite will get its own codename later (issue #2).
- **Architectures:** `amd64 arm64 armhf source`. Component `main`.
- **Trigger:** a release tag (for example `debian/3.9.12-1`) only publishes with Kees's explicit go for that release. Until then, `workflow_dispatch` only.
- **Pages source:** a `gh-pages` orphan branch, containing only the repository. Kees approves its creation himself. Kees then sets Settings > Pages > Source to "Deploy from a branch", `gh-pages`, `/ (root)`.

## Steps of the publish workflow (draft)

1. Inputs: the run id of the build on the tagged commit (or the current run for `workflow_dispatch`).
2. Download the artifacts `sbfspot-amd64`, `sbfspot-arm64`, `sbfspot-armhf`. Check that the verify jobs of that run are all `success`. Otherwise stop.
3. Compare each `.deb` and `.dsc` sha256 with the `SHA256SUMS` in its artifact. Stop on any mismatch.
4. Check out `gh-pages` into a directory of its own.
5. Write `conf/distributions`: Origin, Label, Codename `trixie`, Suite `trixie`, Architectures `amd64 arm64 armhf source`, Components `main`, SignWith from the signing key id.
6. Import the signing key from the secret `APT_SIGNING_KEY` (armored private key). The key id comes from the secret `APT_SIGNING_KEY_ID`. Delete the key from the runner when the job ends.
7. `reprepro includedeb trixie <deb>` for the three `.deb`s, `reprepro includedsc trixie <dsc>` for the source package.
8. Publish the public key as `sbfspot-archive-keyring.asc` in `gh-pages`. Its fingerprint is written into the README on `gh-pages`.
9. Commit and push `gh-pages`.
10. Attach the three `.deb`s to the GitHub release for the tag (download counts).

## Signing key

- Secret `APT_SIGNING_KEY`: armored private key, set by Kees. Never stored in the repository.
- Secret `APT_SIGNING_KEY_ID`: the key id, set by Kees.
- The key owner and the key's lifetime are Kees's decision. Not decided yet.

## User instructions (draft, for the README on gh-pages)

Put the key in place and add a deb822 source file:

```
sudo install -m 0644 sbfspot-archive-keyring.asc /usr/share/keyrings/sbfspot-archive-keyring.asc
```

`/etc/apt/sources.list.d/sbfspot.sources`:

```
Types: deb
URIs: https://kduvekot.github.io/sbfspot-debian
Suites: trixie
Components: main
Architectures: amd64 arm64 armhf
Signed-By: /usr/share/keyrings/sbfspot-archive-keyring.asc
```

Then `sudo apt-get update && sudo apt-get install sbfspot`. The pin is optional and not drafted yet.

## Open questions for Kees

1. Create the `gh-pages` branch: approval in this session (not via another session's message).
2. Who owns the signing key, and where it is generated.
3. Whether a tag triggers a release by default, or only with a per-release go.
4. The Pages URL: `https://kduvekot.github.io/sbfspot-debian` is an assumption, to be confirmed when Pages is enabled.

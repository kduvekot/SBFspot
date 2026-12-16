# SBFspot Debian packages (unofficial)

Unofficial Debian packages of [SBFspot](https://github.com/SBFspot/SBFspot) V3.9.12 (SQLite build), built by the GitHub Actions workflows of [kduvekot/SBFspot](https://github.com/kduvekot/SBFspot). SBFspot is licensed under CC BY-NC-SA 3.0 (non-commercial use only). The packages are not DFSG-free and are not part of Debian.

## Signing key

Packages and indexes are signed with the repository key:

- Fingerprint: `A222 50E4 7B21 4006 F8C6  D0D9 8762 A3DD 4617 30BC`
- Type: RSA 4096, created 2026-12-16, **expires 2030-12-31**
- File: `sbfspot-archive-keyring.asc` in this repository

## Install (trixie: Debian 13, Raspberry Pi OS trixie)

1. Install the key:

   ```
   sudo install -m 0644 sbfspot-archive-keyring.asc /usr/share/keyrings/sbfspot-archive-keyring.asc
   ```

   Check the fingerprint before you trust it: `gpg --show-keys /usr/share/keyrings/sbfspot-archive-keyring.asc` must show `A22250E47B214006F8C6D0D98762A3DD461730BC`.

2. Add the source, `/etc/apt/sources.list.d/sbfspot.sources`:

   ```
   Types: deb
   URIs: https://kduvekot.github.io/SBFspot/
   Suites: trixie
   Components: main
   Signed-By: /usr/share/keyrings/sbfspot-archive-keyring.asc
   ```

   apt picks the package for your own architecture (amd64, arm64 or armhf).

3. Install:

   ```
   sudo apt-get update
   sudo apt-get install sbfspot
   ```

Optional, to keep these packages from replacing packages of the same name from Debian, in `/etc/apt/preferences.d/sbfspot.pref`:

```
Package: *
Pin: origin kduvekot.github.io
Pin-Priority: 100
```

## After install

- The binary is `/usr/bin/SBFspot`. Configuration: one file per inverter in `/etc/sbfspot/inverters.d/` (see `sbfspot-run(8)`). Data: `/var/lib/sbfspot`.
- Timers: spot data every 5 minutes, daily archive. Enable a time wait service on a Raspberry Pi (see `/usr/share/doc/sbfspot/README.Debian`, "Clock on a Raspberry Pi").

## Release and links

- Release with the three packages (amd64, arm64, armhf): https://github.com/kduvekot/SBFspot/releases/tag/debian/3.9.12-1
- Issues and feature requests: https://github.com/kduvekot/SBFspot/issues
- Source and build workflows: https://github.com/kduvekot/SBFspot

The packages are built from upstream tag V3.9.12, unchanged, for Raspberry Pi 1 and Zero (armhf, ARMv6 with VFPv2), and for arm64 and amd64.

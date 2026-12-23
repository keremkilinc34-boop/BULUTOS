# Changelog

## Cloud Top branding refresh

- Renamed the installer entry point from `webtop.sh` to `cloudtop.sh`.
- Updated project branding, local data paths, container name, and documentation to Cloud Top.
- Kept upstream LinuxServer Webtop image identifiers unchanged.

## CLOUD TOP 4.1.2

This repository now uses the maintainer-provided webtop(1).sh source as its canonical CLOUD TOP 4.1.2 baseline.

The 4.1.2 source includes:

- Single-file Bash installer with local GUI deployment and remote SSH deployment.
- Docker and Podman selection, package installation support, and container lifecycle management.
- Selectable LinuxServer Webtop distributions, desktop environments, appearance presets, and shared-memory profiles.
- Host resource preflight, persistent configuration, and restricted-permission password file handling.
- Configuration backup, diagnostics, image update, and rollback handling.
- Local loopback binding and explicit remote firewall prompts.

See README.md and INSTALLING.md for the behavior and limitations represented by this source version.

<div align="center">

<img src="bulut-os-banner.svg" width="100%" alt="Bulut OS — Linux desktop deployment">

# Bulut OS

### Every desktop, one place.

</div>

Bulut OS is a single-file Bash installation and management tool based on LinuxServer Webtop. It can install a browser-accessible Linux desktop on this computer or deploy one to another Linux server over SSH.

**Version: 4.2.0**

> The Windows and macOS options are KDE appearance profiles only; they do not install the actual Windows or macOS operating systems.

## Features
- Local installation on Debian, Fedora, and Arch Linux systems.
- Remote installation on another Linux server over SSH.
- Docker or Podman selection and installation through supported package managers.
- Debian, Ubuntu, Fedora, Arch Linux, and Alpine Webtop images.
- KDE Plasma, XFCE, MATE, i3, and LXQt (Ubuntu only) desktop options.
- Windows-inspired and macOS-inspired KDE appearance profiles.
- 768 MB, 1 GB, and 2 GB shared-memory options.
- Terminal menu navigable with the arrow keys.
- Password stored on the host with restricted file permissions.
- Status, logs, backups, diagnostics, image updates, and rollback operations.

## Requirements
Local installation requires Bash, an internet connection, a supported Linux distribution, and sudo privileges. Remote installation requires ssh/scp on the local computer, SSH access to the server, and root or sudo privileges on the server. Python, Paramiko, sshpass, KVM, and separate shell modules are not runtime requirements.

## Quick start
```bash
git clone https://github.com/keremkilinc34-boop/BULUTOS.git
cd BULUTOS
chmod +x bulutos.sh
./bulutos.sh
```

Help: `bash bulutos.sh --help` — Version: `bash bulutos.sh --version`

The default HTTPS port is 3001. Local installation binds to 127.0.0.1 only.

## Data locations
The default directory is /opt/bulutos:
- config/ — persistent desktop configuration.
- secrets/bulutos-password — password file with restricted permissions.
- bulutos.conf — installation configuration.
- backups/ — backups.

The local data directory can be changed with BULUTOS_DATA_DIR; the remote data directory can be changed with the BULUTOS_REMOTE_BASE environment variable. Persistent files are not deleted when the container is removed.

## Networking and security
Remote installation binds to 0.0.0.0; configure the firewall separately. Do not expose the desktop directly to the internet. Use a VPN or an authenticated TLS reverse proxy. The password file is not an encrypted vault. Never upload passwords, SSH keys, tokens, or personal data to GitHub.

## Bug reports
Create a report through Issues → New issue → Bug report. Include the version, Linux distribution, container engine, reproduction steps, and relevant logs. Do not share passwords, private SSH keys, tokens, or confidential server information.

## Tests
GitHub Actions checks Bash syntax, ShellCheck, and the `--version` and `--help` outputs. These checks do not replace live Docker/Podman deployment testing.

## Upstream project
- https://docs.linuxserver.io/images/docker-webtop/
- https://github.com/linuxserver/docker-webtop

## License
The Bulut OS script and documentation are licensed under the MIT License. Third-party components remain subject to their respective licenses.

# WEBTOP

WEBTOP is a single-file Bash installer and manager for [LinuxServer Webtop](https://github.com/linuxserver/docker-webtop). It installs a browser-accessible Linux desktop locally or deploys it to another Linux server over SSH.

> **Important:** WEBTOP does not install Windows or macOS. The Windows-inspired and macOS-inspired choices are KDE appearance profiles running inside a Linux container.

## Features

- Local installation on Debian, Fedora, Arch Linux, and supported derivatives.
- Remote deployment to another Linux server over OpenSSH.
- Docker Engine or Podman selection.
- LinuxServer Webtop image families based on Debian, Ubuntu, Fedora, Arch, and Alpine.
- Desktop choices such as KDE Plasma, XFCE, MATE, i3, and LXQt where the upstream image supports them.
- Windows-inspired and macOS-inspired KDE starting profiles.
- Large blue-to-white WEBTOP terminal banner and keyboard-driven menu.
- Persistent configuration, protected Webtop password secret, resource checks, backups, diagnostics, and update recovery.
- Local mode binds to 127.0.0.1 by default.

## Requirements

### Local installation

- Debian, Fedora, Arch Linux, or a compatible derivative.
- Bash 4 or newer.
- Root access or a user with `sudo` privileges.
- Internet access to download packages and the Webtop image.
- Docker or Podman. WEBTOP can attempt to install the selected container engine.

### Remote deployment

- OpenSSH client (`ssh` and `scp`) on the computer running WEBTOP.
- A Linux server reachable over SSH.
- Root access or `sudo` privileges on the remote server.
- Internet access on the remote server.

Python, Paramiko, `sshpass`, KVM, and separate remote shell modules are not required.

## Installation

### 1. Download WEBTOP

Download the latest `webtop.sh` from the repository's Code menu, or clone the repository:

```bash
git clone https://github.com/keremkilinc34-boop/webtop.git
cd webtop
```

### 2. Make the script executable

```bash
chmod +x webtop.sh
```

### 3. Start WEBTOP

```bash
./webtop.sh
```

The installer displays an interactive menu. Use the **Up/Down arrow keys** and **Enter** to navigate. If the terminal does not support interactive input, use the numbered menu.

### 4. Choose an installation mode

- **Install on this computer:** installs Webtop locally and opens the browser-based desktop.
- **Install on another server:** connects using SSH and deploys Webtop remotely.
- **Manage local Webtop:** view status and logs, start, stop, restart, back up, diagnose, update, or remove the local container.
- **Manage remote Webtop:** perform supported management operations over SSH.

### 5. Open the desktop

For a local installation, open the URL printed by WEBTOP. The default is:

```text
https://localhost:3001/
```

The Webtop image uses a self-signed HTTPS certificate by default. Your browser may display a certificate warning on first access. Confirm that the address is your own local Webtop instance.

For a remote deployment, use the server address and selected Webtop port shown by the installer. Ensure that the server firewall and any cloud-provider security group allow the required connection from trusted networks.

## Extract the readable installer source

The published `webtop.sh` is a self-extracting launcher containing the complete WEBTOP 4.1.2 Bash source. To extract a normal, readable Bash source file:

```bash
./webtop.sh --extract-source ./webtop-source.sh
```

You can then inspect it with a text editor:

```bash
less ./webtop-source.sh
```

## Desktop and operating-system notes

The upstream LinuxServer Webtop project controls available image tags and desktop environments. Check its current documentation before deployment:

- [LinuxServer Webtop documentation](https://docs.linuxserver.io/images/docker-webtop/)
- [LinuxServer Webtop source repository](https://github.com/linuxserver/docker-webtop)

Windows-inspired and macOS-inspired profiles change the KDE appearance only. They are not Windows or macOS installations. Actual Windows/macOS systems need separate hardware or virtualization and a compatible remote-desktop service.

## Security

Webtop provides access to a Linux desktop and terminal. **Do not expose it directly to the public Internet.** Prefer a VPN or a reverse proxy with strong authentication and valid TLS. Limit access to trusted users and keep the host and container image updated.

WEBTOP stores the Webtop password in a protected host-side secret file and mounts it read-only into the container. Never commit passwords, SSH private keys, secret directories, personal configuration, or backup archives to Git.

Read [SECURITY.md](SECURITY.md) before exposing a deployment to a network.

## Data and management

The default persistent data directory is `/opt/webtop`. Container replacement is designed to retain the persistent configuration directory. Use the backup option before updates or manual maintenance.

Do not delete `/opt/webtop` until you have copied any data you want to keep.

## Validation

Run these checks before opening a bug report:

```bash
bash -n webtop.sh
./webtop.sh --version
./webtop.sh --help
```

These checks verify shell syntax and command-line help. They do not replace end-to-end installation tests on each Linux distribution or a live remote server. GitHub Actions runs the basic checks on pushes and pull requests.

## Version

Current version: **4.1.2**. See [CHANGELOG.md](CHANGELOG.md).

## License

WEBTOP is distributed under the [MIT License](LICENSE). The license for the upstream LinuxServer Webtop image and other third-party components remains separate.

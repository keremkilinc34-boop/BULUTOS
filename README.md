<img width="871" height="276" alt="banner" src="https://github.com/user-attachments/assets/d5a3e2c9-c716-47d9-8f4d-c789d2ee85a9" />
<div align="center">

<img src="cloud-top-logo.svg" width="100%" alt="Cloud Top logo">

<img src="images/banner.png" width="100%" alt="CLOUD TOP Banner">

# Cloud Top

### Next Generation Linux Desktop

</div>
# Cloud Top

Cloud Top is a single-file Bash installer and management tool for [LinuxServer Webtop](https://github.com/linuxserver/docker-webtop). It installs a browser-accessible Linux desktop on the current computer or deploys one to a remote Linux server over SSH.

**Current source version: 4.1.2 (branding refresh)**

> CLOUD TOP runs a Linux desktop in a container. The Windows-inspired and macOS-inspired options are KDE appearance presets; they do not install or run the Windows or macOS operating systems.

## Features in 4.1.2

- Local installation on Debian, Fedora, Arch Linux, and supported close derivatives.
- Remote deployment to a Linux server over OpenSSH.
- Docker Engine or Podman, with package installation support through apt, dnf, yum, pacman, zypper, and apk when needed.
- LinuxServer Webtop images for Debian, Ubuntu, Fedora, Arch Linux, and Alpine.
- Desktop choices: KDE Plasma, XFCE, MATE, i3, and LXQt when Ubuntu is selected.
- Windows-inspired and macOS-inspired KDE appearance presets.
- Shared-memory options of 768 MB, 1 GB, or 2 GB.
- Large blue-to-white terminal logo and keyboard-friendly menus.
- Password stored in a host-side file with restrictive permissions and mounted read-only into the container.
- Local browser launch and HTTPS access.
- Container status, logs, start, stop, restart, and removal.
- Configuration backups, diagnostics, and image updates with a backup and rollback path.
- Podman systemd service integration.

## Requirements

For local installation:

- Bash on a supported Linux host.
- Internet access to download container images and, when needed, packages.
- sudo privileges for system and container setup.
- A supported container engine (CLOUD TOP can install Docker or Podman through a detected supported package manager).

For remote deployment:

- OpenSSH client and scp on the computer running CLOUD TOP.
- SSH access to a Linux server with a root account or sudo.
- Internet access and a supported package manager on the server if the selected container engine needs to be installed.

The script does not require Python, Paramiko, sshpass, KVM, or separate shell modules.

## Quick start

~~~
git clone https://github.com/keremkilinc34-boop/claoudtop.git
cd claoudtop
chmod +x cloudtop.sh
./cloudtop.sh
~~~

Choose **Install on this computer** or **Deploy to another server** from the main menu. The default HTTPS port is 3001.

CLI checks:

~~~
bash cloudtop.sh --version
bash cloudtop.sh --help
~~~

## Desktop and image options

Choose a base image (Debian, Ubuntu, Fedora, Arch Linux, or Alpine), then choose a desktop workflow. The preset options are Windows-inspired KDE, macOS-inspired KDE, modern XFCE, classic MATE, or keyboard-driven i3. Manual desktop selection is also available; LXQt is offered for Ubuntu.

These options configure a Linux desktop appearance and environment only. CLOUD TOP does not install Windows or macOS.

## Data locations

By default, CLOUD TOP stores data under:

- /opt/cloudtop/config — persistent desktop configuration and user files.
- /opt/cloudtop/secrets/cloudtop-password — host-side password secret, with restrictive permissions.
- /opt/cloudtop/cloudtop.conf — installer configuration.
- /opt/cloudtop/backups — configuration backup archives.

Set CLOUD TOP_DATA_DIR before local installation to choose a different data root. For remote deployment, set CLOUD TOP_REMOTE_BASE in the environment of the CLOUD TOP process.

Removing the container does not remove the persistent configuration or password files. Backups contain personal desktop data and must be protected.

## Network behavior

- **Local installation:** binds the container port to 127.0.0.1, so the desktop is available only from the local computer by default.
- **Remote deployment:** binds to 0.0.0.0. The installer asks whether to add a UFW or firewalld allow rule, and the server/provider firewall may also need configuration.

Do not expose the remote desktop directly to the public Internet. Prefer a VPN or an authenticated reverse proxy with valid TLS and strict access controls. The upstream image may use a self-signed HTTPS certificate.

## Manage and update

Run ./cloudtop.sh again and choose the local or remote management menu. Available actions include status, recent logs, restart, stop, start, configuration backup, diagnostics, image update, and container removal.

The update action downloads the selected image, creates a configuration backup, stages the existing container, checks the new container, and attempts to restore the previous container if the update does not become ready.

## Security notes

Webtop includes a desktop terminal with elevated privileges inside the container. Treat access to the desktop as privileged. Docker/Podman administrators on the host also have broad control over containers and their mounted data.

The password file is stored on the host with restrictive permissions and mounted read-only into the container. This is not an encrypted secret vault: host root and users with sufficient container-engine privileges must be treated as trusted administrators. Use a unique password and protect the data directory.

Never commit passwords, SSH keys, secret files, backups, or personal configuration to Git.

## Validation

The repository's GitHub Actions workflow checks Bash syntax, ShellCheck errors, --version output, and --help output.

These automated checks do not replace a live Docker/Podman deployment test. Live deployment depends on the host distribution, container engine, image availability, and network environment.

## Upstream project

- [LinuxServer Webtop documentation](https://docs.linuxserver.io/images/docker-webtop/)
- [LinuxServer Webtop source](https://github.com/linuxserver/docker-webtop)

## License

The CLOUD TOP installer and repository documentation are licensed under the MIT License. LinuxServer Webtop and other third-party components retain their own licenses.

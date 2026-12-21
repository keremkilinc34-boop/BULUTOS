# NIMBORA

NIMBORA is a Bash-based installer and manager for a browser-accessible Linux desktop powered by [LinuxServer Webtop](https://github.com/linuxserver/docker-webtop). It can run on the current Linux computer or deploy to another Linux server over SSH.

> NIMBORA runs a Linux desktop in a container. It does not install Windows or macOS. Desktop themes and application layouts do not change the underlying operating system.

## Current release: 1.1.0

- Single-file Bash application with a large blue-and-white terminal logo.
- Keyboard menu with Up/Down arrows, Enter, and number-key selection.
- Local deployment with Docker or Podman.
- Remote deployment over OpenSSH.
- Webtop image choices: Ubuntu XFCE, Ubuntu KDE, Debian XFCE, Fedora XFCE, Arch XFCE, and Alpine XFCE.
- Persistent desktop configuration under `~/.local/share/nimbora/config` (or the path set with `NIMBORA_DATA_DIR`).
- Local container status, logs, start, stop, restart, and removal.
- Basic environment and container-engine diagnostics.
- Remote service binds to server loopback; use an SSH tunnel instead of exposing the desktop port publicly.

## Requirements

- Linux host with Bash, internet access, and Docker or Podman already installed and running.
- Your account must be permitted to use the selected container engine.
- Remote mode additionally requires the OpenSSH client, SSH access to a Linux server, and Docker or Podman already installed on that server. The remote SSH account needs root or sudo access.

NIMBORA does not install or configure Docker/Podman, open firewall ports, configure a reverse proxy, or install packages on the host.

## Quick start

```bash
git clone https://github.com/keremkilinc34-boop/webtop.git
cd webtop
chmod +x nimbora.sh
./nimbora.sh
```

Use the arrow keys and Enter to choose an action. Local mode normally opens `https://localhost:3001`.

CLI options:

```bash
./nimbora.sh --help
./nimbora.sh --version
```

## Remote access with SSH

Remote deployment binds Webtop to `127.0.0.1` on the server. From your own computer, create a tunnel (replace the placeholders and port with the values you selected):

```bash
ssh -N -L 3001:127.0.0.1:3001 -p 22 YOUR_SSH_USER@YOUR_SERVER
```

Then open `https://localhost:3001` in your browser. Keep the SSH tunnel running while using the desktop.

## Data and container management

- Local persistent configuration: `~/.local/share/nimbora/config`.
- Remote persistent configuration: `/opt/nimbora/config`.
- Removing the container does not delete these configuration directories.
- Replacing an existing NIMBORA container requires confirmation.

Back up the configuration directory before making major changes. The installer does not currently provide automated backup, restore, or image-update workflows.

## Security notes

Webtop provides desktop and terminal access. Do not publish it directly to the public Internet. Prefer a VPN or a carefully configured reverse proxy with strong authentication and valid TLS. The upstream Webtop image accepts its login password as a container environment variable; users with sufficient host/container-engine privileges may be able to inspect container configuration. The default HTTPS certificate may be self-signed.

Use a unique, strong password. Keep the host and container image updated, and do not commit credentials, SSH keys, tokens, or configuration data.

## Checks

```bash
bash -n nimbora.sh
./nimbora.sh --version
./nimbora.sh --help
```

These checks do not prove that a live Docker/Podman deployment works on every distribution. Test on a disposable machine or server before relying on it.

## Upstream

- [LinuxServer Webtop documentation](https://docs.linuxserver.io/images/docker-webtop/)
- [LinuxServer Webtop source](https://github.com/linuxserver/docker-webtop)

## License

NIMBORA project files are licensed under MIT. LinuxServer Webtop and other third-party components retain their own licenses.
# NIMBORA

NIMBORA is a single-file Bash installer for deploying a browser-accessible Linux desktop using [LinuxServer Webtop](https://github.com/linuxserver/docker-webtop). It supports local installation or deployment to another Linux server over SSH.

> NIMBORA deploys Linux desktop containers. Windows/macOS-style appearances are themes only; this does not install Windows or macOS.

## Features

- One Bash installer; no Python, Paramiko, or sshpass.
- Local installation and remote SSH deployment.
- Docker or Podman selection (the selected engine must already be installed).
- Ubuntu XFCE/KDE, Debian XFCE, Fedora XFCE, Arch XFCE, and Alpine XFCE image choices.
- Large blue-and-white NIMBORA logo and arrow-key menu.
- Persistent configuration and basic container management.
- Local deployment binds to 127.0.0.1; remote deployment publishes the selected port.

## Requirements

- Bash 4+, Internet access, and Docker or Podman installed and running.
- For remote mode: OpenSSH client, reachable Linux server, Docker/Podman already installed remotely, and root or sudo access.
- Remote mode uses an interactive TTY for SSH, sudo, and the Webtop password prompts.

## Install

```bash
git clone https://github.com/keremkilinc34-boop/webtop.git
cd webtop
chmod +x nimbora.sh
./nimbora.sh
```

Use Up/Down and Enter. Choose **Install on this computer** or **Install on another server (SSH)**. Local Webtop opens at `https://localhost:3001` by default.

## Security

Webtop includes a desktop and terminal. Do not expose it directly to the public Internet. Prefer a VPN or a reverse proxy with strong authentication and valid TLS. Restrict access to the host and container engine. The upstream image receives its login password as a container environment variable, which host administrators may be able to inspect. The default HTTPS certificate may be self-signed.

Remote deployment creates `/opt/nimbora/config` and a container on the target host. It does not install Docker/Podman or alter the server's package configuration.

## Validation

```bash
bash -n nimbora.sh
./nimbora.sh --version
./nimbora.sh --help
```

These are syntax and CLI checks, not proof of a live deployment. Test on a disposable server before production use.

## Upstream and license

- [LinuxServer Webtop documentation](https://docs.linuxserver.io/images/docker-webtop/)
- [LinuxServer Webtop source](https://github.com/linuxserver/docker-webtop)

Project license: MIT. Third-party components retain their own licenses.

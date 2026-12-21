# Installation Guide

This guide explains how to install WEBTOP on a supported Linux computer or deploy it to another Linux server.

## Local installation

1. Download `webtop.sh` from the repository, or clone this project:
   ```bash
   git clone https://github.com/keremkilinc34-boop/webtop.git
   cd webtop
   ```
2. Make the script executable:
   ```bash
   chmod +x webtop.sh
   ```
3. Run it:
   ```bash
   ./webtop.sh
   ```
4. Select **Install Webtop on this computer**.
5. Choose Docker or Podman, a supported Webtop image, a desktop, and a password when prompted.
6. When setup completes, open the local HTTPS URL printed by the installer (normally `https://localhost:3001/`).

Local installation is intended for Debian, Fedora, Arch Linux, and supported derivatives. Use a user with sudo access or run with the privileges requested by the installer.

## Remote server installation

1. Install the OpenSSH client on your local computer.
2. Confirm that you can connect to your Linux server:
   ```bash
   ssh your-user@SERVER_IP
   ```
3. Download or clone WEBTOP on the local computer and start it:
   ```bash
   git clone https://github.com/keremkilinc34-boop/webtop.git
   cd webtop
   chmod +x webtop.sh
   ./webtop.sh
   ```
4. Select **Install Webtop on another server**.
5. Enter the server address, SSH port, and SSH user. Authenticate with your SSH key or the SSH password prompt.
6. Select the remote container engine, Webtop image, desktop, and Webtop password.
7. Wait for the remote checks and deployment to finish. Open the URL printed by WEBTOP.

The remote account must have root privileges or sudo access. Package installation and container-engine setup may require sudo authentication.

## Management

Run `./webtop.sh` again and select the appropriate local or remote management menu. Use the menu to inspect status/logs, start or stop the container, restart it, create a backup, run diagnostics, update the image, or remove the container.

## Troubleshooting

- **Permission denied:** run `chmod +x webtop.sh` and confirm that your account can use sudo.
- **SSH connection failed:** verify the server IP, SSH port, username, network access, and SSH service.
- **Container engine unavailable:** choose Docker or Podman and allow the installer to install/check the selected engine.
- **Browser cannot connect locally:** check that the container is running and that the selected local port is not already in use.
- **Remote browser cannot connect:** check the server firewall and provider security group. Do not open Webtop to the entire Internet; use a VPN or authenticated reverse proxy.
- **HTTPS warning:** the upstream image uses a self-signed certificate by default. Confirm the expected Webtop address before proceeding.

For security guidance, see [SECURITY.md](SECURITY.md).

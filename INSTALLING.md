# Cloud Top 4.1.2 Installation Guide

This guide follows the behavior implemented in the repository's cloudtop.sh.

## Local installation

1. Use a supported Debian-, Fedora-, or Arch-based Linux distribution.
2. Clone the repository and enter its directory:

   ~~~
   git clone https://github.com/keremkilinc34-boop/claoudtop.git
   cd claoudtop
   ~~~

3. Start the installer:

   ~~~
   chmod +x cloudtop.sh
   ./cloudtop.sh
   ~~~

4. Select **Install on this computer**.
5. Choose Docker or Podman, the LinuxServer Webtop image, the desktop workflow, and shared-memory size.
6. Enter the desktop username, HTTPS port, timezone, and a password of at least 8 characters. Confirm the password when prompted.
7. Review the installation summary and confirm the installation.

The installer checks the host distribution and resources, installs the selected container engine when needed using a supported package manager, starts the engine, pulls the selected Webtop image, and creates the container. The local port is bound to 127.0.0.1. The default browser address is https://localhost:3001.

The first browser visit may show a self-signed certificate warning because the upstream image can use a self-signed certificate.

## Remote server installation

1. Ensure the local computer has OpenSSH ssh and scp.
2. Confirm that you can connect to the Linux server:

   ~~~
   ssh YOUR_SSH_USER@YOUR_SERVER
   ~~~

3. Run ./cloudtop.sh and select **Deploy to another server**.
4. Enter the server host, SSH port, SSH username, container engine, image, desktop settings, and Webtop credentials.
5. Review the summary. The installer asks whether to replace an existing Webtop container while preserving its configuration, and whether to add a UFW/firewalld allow rule.
6. Confirm deployment and complete any SSH or remote sudo prompts.

Remote deployment binds the Webtop port to 0.0.0.0. Configure the provider firewall as needed. Do not expose this desktop directly to the public Internet; use a VPN or an authenticated reverse proxy with valid TLS.

## Data and management

The default data root is /opt/cloudtop. It contains the persistent config directory, secrets/cloudtop-password, cloudtop.conf, and generated backups.

To manage a deployment, run ./cloudtop.sh again and choose local or remote management. Actions include status, logs, restart, stop, start, backup, diagnostics, update, and container removal.

Container removal keeps the persistent configuration and password files. The update action creates a backup before attempting an image update and includes a rollback path if the new container does not become ready.

For local data-root customization, set CLOUD TOP_DATA_DIR before starting the installer. For remote data-root customization, set CLOUD TOP_REMOTE_BASE in the environment of the local CLOUD TOP process.

## Troubleshooting

- **Unsupported local distribution:** local GUI installation checks /etc/os-release and supports Debian, Fedora, Arch Linux, and close derivatives.
- **sudo is unavailable:** local installation requires sudo privileges when not run as root.
- **Container engine is not responding:** inspect Docker service status or run docker info; for Podman, run podman info.
- **Port is already in use:** choose a different unused TCP port.
- **Image pull fails:** check internet access, DNS, and the selected LinuxServer image tag.
- **Remote SSH fails:** verify the host, port, username, SSH service, key/password authentication, and remote sudo permissions.
- **Remote page does not load:** check the remote container logs, host firewall, provider firewall/security group, and the selected port.
- **Certificate warning:** verify that the address belongs to your own Webtop deployment before accepting a self-signed certificate.
- **Container does not start:** use the management menu's logs and diagnostics actions.

See SECURITY.md before making a remote desktop reachable from another network.

# Bulut OS 4.2.0 — Installation Guide

## Local installation
1. Use a supported Debian-, Fedora-, or Arch Linux-based distribution.
2. Clone the repository:
   ```bash
   git clone https://github.com/keremkilinc34-boop/BULUTOS.git
   cd BULUTOS
   ```
3. Run `./bulutos.sh`.
4. Select **Install on this computer**.
5. Choose the Docker/Podman engine, Webtop image, desktop environment, and shared-memory size.
6. Enter a username, HTTPS port, time zone, and password of at least 8 characters.
7. Review the summary and confirm the installation.

The default local address is https://localhost:3001 and it binds only to 127.0.0.1. You may see a self-signed certificate warning on the first connection.

## Remote server installation
1. Make sure `ssh` and `scp` are installed on your local computer.
2. Test the connection with `ssh USER@SERVER_IP`.
3. Select **Deploy to another server** from `./bulutos.sh`.
4. Enter the server, SSH port, username, engine, and desktop settings.
5. Review the summary and confirm the deployment.

Remote installation binds to 0.0.0.0. Configure the provider firewall separately. Do not expose the desktop directly to the internet; use a VPN or an authenticated TLS reverse proxy.

## Management and troubleshooting
Run the script again and use the local or remote management menu to check status and logs, start or stop the desktop, create backups, run diagnostics, update the image, or remove the container. Persistent files are not deleted when the container is removed.

- If the engine reports an error, check `docker info` for Docker or `podman info` for Podman.
- If the port is already in use, choose another TCP port.
- If the image cannot be downloaded, check internet access, DNS, and the image tag.
- For SSH errors, check the server, port, username, SSH service, and sudo privileges.
- If the remote page does not open, check the container logs and firewall rules.

Read SECURITY.md for security details.

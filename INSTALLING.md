# Installation Guide

This guide describes the features currently implemented by NIMBORA 1.1.0.

## Local Linux installation

1. Install and start Docker or Podman using your distribution's official documentation.
2. Clone the repository:

   ```bash
   git clone https://github.com/keremkilinc34-boop/webtop.git
   cd webtop
   ```

3. Run the installer:

   ```bash
   chmod +x nimbora.sh
   ./nimbora.sh
   ```

4. Choose **Install on this computer**, then select the container engine and Webtop image.
5. Enter a desktop username, a password of at least 12 characters, and a local HTTPS port.
6. When the container starts, open the displayed `https://localhost:PORT` address.

The local service is bound to `127.0.0.1`; it is not published to other devices on your LAN.

## Remote Linux server installation

1. Make sure the OpenSSH client is installed locally.
2. Confirm that SSH access works:

   ```bash
   ssh YOUR_SSH_USER@YOUR_SERVER
   ```

3. Run `./nimbora.sh` locally and choose **Install on another server (SSH)**.
4. Enter the server, SSH account, SSH port, container engine, image, desktop username, and remote port.
5. Authenticate through SSH and, if requested, remote sudo.

The selected container engine must already be installed and working on the remote server. NIMBORA does not install it for you. The Webtop service listens only on the server's loopback interface.

### Connect to the remote desktop

Open a second local terminal and create an SSH tunnel. Use the port selected during installation:

```bash
ssh -N -L 3001:127.0.0.1:3001 -p 22 YOUR_SSH_USER@YOUR_SERVER
```

Open `https://localhost:3001` in your browser and leave the tunnel running.

## Manage a local container

Run `./nimbora.sh` again and choose **Manage local desktop**. Available actions are status, recent logs, restart, stop, start, and remove. Removing the container keeps the persistent `/config` directory.

## Troubleshooting

- **Permission denied from Docker:** configure your account's Docker permissions according to Docker's official guidance, then sign in again if needed.
- **Podman unavailable:** ensure Podman is installed and its local environment is initialized.
- **Port already in use:** choose another unused port between 1024 and 65535.
- **SSH fails:** verify the hostname, SSH port, account, network path, and SSH service.
- **Remote desktop does not load:** keep the SSH tunnel open and verify that its local and remote port numbers match the installer selection.
- **Certificate warning:** the upstream Webtop image may use a self-signed certificate by default. Verify that you are connecting to your own NIMBORA instance.
- **Container does not start:** inspect the container logs from the management menu or with `docker logs nimbora-desktop` / `podman logs nimbora-desktop`.

See [SECURITY.md](SECURITY.md) before exposing any service outside your computer.
# Security Policy

## Reporting a vulnerability

Do not publish credentials, private keys, server addresses, secret files, or exploitable details in a public issue. Use GitHub's private vulnerability reporting feature for this repository if it is enabled. Otherwise, open a minimal issue requesting a private contact route without disclosing the vulnerability details.

## Deployment guidance

- Do not expose Webtop directly to the public Internet.
- Remote NIMBORA deployments bind to server loopback. Prefer an SSH tunnel or VPN for access.
- If a reverse proxy is required, configure strong authentication, valid TLS, and strict network access controls.
- Use a unique desktop password of at least 12 characters.
- Keep the host OS, Docker/Podman, and Webtop image updated.
- Protect local `~/.local/share/nimbora` and remote `/opt/nimbora` directories.
- Never commit passwords, SSH private keys, access tokens, backups, or personal configuration.

## Password handling limitation

The upstream Webtop container accepts its login password through an environment variable. Host administrators and users with sufficient container-engine permissions may be able to inspect container configuration and recover that value. Treat host and container-engine access as privileged. NIMBORA does not claim to provide a secret vault or encrypted credential storage.

Webtop includes a desktop and terminal. An exposed or compromised instance can provide access to the container and its mounted data.
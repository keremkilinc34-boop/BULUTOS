# Security Policy

## Reporting a vulnerability

Do not publish credentials, private keys, password files, server addresses, or exploitable details in a public issue. Use GitHub's private vulnerability reporting feature for this repository if it is enabled. Otherwise, open a minimal issue requesting a private contact route without disclosing vulnerability details.

## Deployment guidance

- Treat Webtop desktop access as privileged; the container includes a terminal with elevated privileges.
- Local installation binds to 127.0.0.1 by default.
- Remote installation binds to 0.0.0.0; do not expose the service directly to the public Internet.
- Prefer a VPN or an authenticated reverse proxy with valid TLS and strict network access controls.
- Use a unique password. The installer enforces a minimum of 8 characters.
- Protect the data directory (default /opt/cloudtop), especially secrets/cloudtop-password and backup archives.
- Keep the host OS, Docker/Podman, and upstream Webtop image updated.
- Never commit passwords, SSH private keys, tokens, secret files, backups, or personal desktop data.

## Password handling limitation

CLOUD TOP stores the password in a host-side file with restrictive permissions and mounts it read-only into the container. This reduces exposure compared with placing the raw password directly in the container's environment, but it is not an encrypted secret vault. Host root and users with sufficient container-engine privileges must be treated as trusted administrators.

Webtop includes a terminal with elevated privileges inside the container. An exposed or compromised instance can provide access to the container and its mounted data.

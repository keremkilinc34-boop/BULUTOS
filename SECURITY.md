# Security Policy

## Reporting a vulnerability

Please do not publish exploitable details, credentials, server addresses, or secret files in a public issue. Use GitHub's private vulnerability reporting feature for this repository when available. Otherwise, open a minimal issue asking for a private contact route without including exploit details.

## Deployment guidance

- Do not expose Webtop directly to the public Internet.
- Prefer a VPN or a reverse proxy with strong authentication and valid TLS.
- Restrict access to trusted IP ranges and users.
- Keep the host OS, container engine, and Webtop image updated.
- Protect `/opt/webtop` and its secret/configuration directories.
- Never commit passwords, SSH private keys, tokens, backups, or personal configuration.

Webtop provides desktop and terminal access. A compromised Webtop account or exposed service may provide substantial access to the container and its mounted data.

# Security Policy

## Reporting a vulnerability
Do not share passwords, private keys, tokens, server addresses, or exploit details in a public issue. If GitHub private vulnerability reporting is enabled, use it. Otherwise, request a private contact channel without disclosing sensitive details.

## Deployment security
- Treat access to the Webtop desktop as privileged access.
- Local installation binds to 127.0.0.1.
- Remote installation binds to 0.0.0.0; do not expose the service directly to the internet.
- Prefer a VPN or an authenticated TLS reverse proxy.
- Protect the /opt/bulutos directory, the secrets/bulutos-password file, and backups.
- Never add passwords, private SSH keys, tokens, or personal data to the repository.

The password is stored on the host in a file with restricted permissions and mounted into the container as read-only. This is not an encrypted password vault; host root users and container-engine administrators must be trusted.

# Contributing

Thanks for considering a contribution to NIMBORA.

## Project principles

- Keep the primary installer in `nimbora.sh` unless a change is agreed first.
- Keep the application Bash-based; do not add Python, Paramiko, or `sshpass` as runtime requirements.
- Do not claim a feature works unless its behavior has been implemented and tested.
- Preserve existing user configuration when replacing or removing a container.
- Prefer loopback-only network bindings and secure defaults.
- Never include credentials, SSH keys, password files, or personal server data.

## Before submitting

Run the following checks:

```bash
bash -n nimbora.sh
./nimbora.sh --version
./nimbora.sh --help
```

Describe the tests you actually performed. Clearly distinguish syntax/CLI checks from a live Docker or Podman deployment.

## Pull requests

Keep changes focused, explain user-visible behavior, and update `README.md`, `INSTALLING.md`, `SECURITY.md`, and `CHANGELOG.md` when relevant. Confirm that any selected image tag exists in the upstream LinuxServer Webtop documentation.
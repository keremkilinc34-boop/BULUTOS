# Contributing

Thank you for your interest in contributing.

- Keep `bulutos.sh` as the single-file main installation script.
- Do not add Python, Paramiko, or sshpass as runtime requirements.
- Do not present untested features as working.
- Preserve user data during updates.
- Local installation must remain bound to the loopback address by default.
- Do not submit passwords, SSH keys, tokens, backups, or server data.

Checks:
```bash
bash -n bulutos.sh
shellcheck -x -S error bulutos.sh
bash bulutos.sh --version
bash bulutos.sh --help
```

Report real Docker/Podman testing separately from syntax checks. Update README.md, INSTALLING.md, SECURITY.md, and CHANGELOG.md when behavior changes.

# Contributing

Thanks for considering a contribution to WEBTOP.

## Before changing code

- Open an issue to describe a bug or proposed feature.
- Keep the single-file Bash installer approach unless a change is discussed first.
- Do not add Python, Paramiko, or `sshpass` as runtime requirements.
- Never include credentials, SSH keys, password files, or personal server data.

## Before submitting

Run:

```bash
bash -n webtop.sh
./webtop.sh --version
./webtop.sh --help
```

Describe what was tested. Clearly distinguish syntax/unit checks from a real installation on a physical or remote server.

## Pull requests

Keep changes focused, explain user-visible behavior, and update README/CHANGELOG when applicable. Avoid claiming support for a distribution, desktop, or container engine unless it has been checked against the upstream Webtop image documentation.

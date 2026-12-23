# Contributing

Thanks for considering a contribution to CLOUD TOP.

## Project principles

- Keep cloudtop.sh as the canonical single-file installer unless a change is agreed first.
- Keep the installer Bash-based; do not add Python, Paramiko, or sshpass as runtime requirements.
- Do not claim a feature works unless its behavior has been implemented and tested.
- Preserve existing user configuration when replacing or updating a container.
- Keep local deployments loopback-bound by default and document remote network exposure clearly.
- Never include credentials, SSH keys, password files, backups, or personal server data.

## Before submitting

Run the following checks:

~~~
bash -n cloudtop.sh
shellcheck -x -S error cloudtop.sh
bash cloudtop.sh --version
bash cloudtop.sh --help
~~~

Describe the tests actually performed. Clearly distinguish syntax and CLI checks from a live Docker or Podman deployment.

## Pull requests

Keep changes focused, explain user-visible behavior, and update README.md, INSTALLING.md, SECURITY.md, and CHANGELOG.md when relevant. Verify selected image tags against the upstream LinuxServer Webtop documentation.

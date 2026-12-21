#!/usr/bin/env bash
# Backward-compatible launcher. The project has been renamed to NIMBORA.
set -Eeuo pipefail
DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
if [[ ! -x "$DIR/nimbora.sh" ]]; then
  printf '[FAIL] nimbora.sh is missing. Download both project files from the repository.\n' >&2
  exit 1
fi
exec "$DIR/nimbora.sh" "$@"

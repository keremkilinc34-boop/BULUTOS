#!/usr/bin/env bash
# Compatibility launcher for the project rename from WEBTOP to NIMBORA.
set -Eeuo pipefail
DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
[[ -x "$DIR/nimbora.sh" ]] || { echo '[FAIL] nimbora.sh is missing.' >&2; exit 1; }
exec "$DIR/nimbora.sh" "$@"

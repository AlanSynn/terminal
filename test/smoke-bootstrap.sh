#!/usr/bin/env bash
# Preview the whole setup for this machine's host class; nothing changes.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT_DIR/bootstrap.sh" --dry-run

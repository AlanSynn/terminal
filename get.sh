#!/usr/bin/env bash
# One-line start on a new machine (macOS, Ubuntu, or a rootless cluster account):
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
#
# Fetches this public repo and starts ./install.sh, whose menu previews by default. Nothing
# private comes from here: after GitHub login, `just private` (or the installer on a laptop)
# adds the private layer, and `just secrets-pull` fills secrets from 1Password.
#
# Environment (all optional):
#   WB_DIR       checkout directory (default ~/Workspace/terminal; ~/terminal on clusters)
#   WB_REF       branch or tag to check out (default main)
#   WB_REPO_URL  repository to clone (default https://github.com/AlanSynn/terminal.git)
# Installer variables (WB_INSTALL_*) pass through to ./install.sh.
set -euo pipefail

REPO_URL="${WB_REPO_URL:-https://github.com/AlanSynn/terminal.git}"
REF="${WB_REF:-main}"

say() { printf '==> %s\n' "$*"; }
die() { printf 'get.sh: %s\n' "$*" >&2; exit 1; }

if command -v sbatch >/dev/null 2>&1 || [[ -d /opt/slurm ]]; then
  DIR="${WB_DIR:-$HOME/terminal}"
else
  DIR="${WB_DIR:-$HOME/Workspace/terminal}"
fi

# A fresh Mac has a git stub that only offers to install the Command Line Tools.
if [[ "$(uname -s)" == "Darwin" ]] && ! xcode-select -p >/dev/null 2>&1 \
   && [[ ! -x /opt/homebrew/bin/git && ! -x /usr/local/bin/git ]]; then
  say "installing the Xcode Command Line Tools (needed for git); confirm the macOS dialog"
  xcode-select --install >/dev/null 2>&1 || true
  for _ in $(seq 1 360); do xcode-select -p >/dev/null 2>&1 && break; sleep 5; done
  xcode-select -p >/dev/null 2>&1 || die "Command Line Tools not installed yet; rerun this command when they are"
fi
command -v git >/dev/null 2>&1 || die "git is required (Ubuntu: sudo apt-get install -y git curl), then rerun"

if [[ -d "$DIR/.git" ]]; then
  say "using the existing checkout at $DIR (update it with: git -C $DIR pull --ff-only)"
elif [[ -e "$DIR" ]]; then
  die "$DIR exists and is not a git checkout; set WB_DIR to another directory"
else
  say "cloning $REPO_URL ($REF) into $DIR"
  mkdir -p "$(dirname "$DIR")"
  git clone --quiet --branch "$REF" "$REPO_URL" "$DIR"
fi
say "running $(git -C "$DIR" rev-parse --short HEAD) of $REPO_URL"

# `curl ... | bash` leaves stdin on the pipe; give the menu the terminal when there is one.
if [[ ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then
  exec "$DIR/install.sh" </dev/tty
fi
exec "$DIR/install.sh"

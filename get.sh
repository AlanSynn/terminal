#!/usr/bin/env bash
# One-line start on a new machine (macOS, Ubuntu, or a rootless cluster account):
#
#   /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
#
# Fetches this public repo (or updates an existing clean checkout) and starts ./install.sh,
# whose first screen sets up everything with one Enter. Nothing private comes from here: on
# a laptop the installer unlocks 1Password and fetches the private layer with GitHub auth;
# a cluster gets them pushed from a laptop (`just cluster HOST`).
#
# Environment (all optional):
#   WB_DIR       checkout directory (default ~/Workspace/terminal on every host; repos live
#                under ~/Workspace)
#   WB_REF       branch or tag to check out (default main)
#   WB_REPO_URL  repository to clone (default https://github.com/AlanSynn/terminal.git)
# Installer variables (WB_INSTALL_*) pass through to ./install.sh.
set -euo pipefail

REPO_URL="${WB_REPO_URL:-https://github.com/AlanSynn/terminal.git}"
REF="${WB_REF:-main}"

say() { printf '==> %s\n' "$*"; }
die() { printf 'get.sh: %s\n' "$*" >&2; exit 1; }

DIR="${WB_DIR:-$HOME/Workspace/terminal}"

# A fresh Mac has a git stub that only offers to install the Command Line Tools.
if [[ "$(uname -s)" == "Darwin" ]] && ! xcode-select -p >/dev/null 2>&1 \
   && [[ ! -x /opt/homebrew/bin/git && ! -x /usr/local/bin/git ]]; then
  say "installing the Xcode Command Line Tools (needed for git); confirm the macOS dialog"
  xcode-select --install >/dev/null 2>&1 || true
  for _ in $(seq 1 360); do xcode-select -p >/dev/null 2>&1 && break; sleep 5; done
  xcode-select -p >/dev/null 2>&1 || die "Command Line Tools not installed yet; rerun this command when they are"
fi
# Ubuntu: install what the setup itself runs on (needs sudo; a cluster account must already have them).
missing=()
for tool in git python3; do command -v "$tool" >/dev/null 2>&1 || missing+=("$tool"); done
if [[ ${#missing[@]} -gt 0 ]] && command -v apt-get >/dev/null 2>&1; then
  sudo=(); [[ "$(id -u)" -eq 0 ]] || sudo=(sudo)
  say "installing ${missing[*]} with apt (sudo)"
  "${sudo[@]}" apt-get -o DPkg::Lock::Timeout=600 update -qq \
    && "${sudo[@]}" env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y -qq "${missing[@]}" \
    || die "could not install ${missing[*]}; install them (sudo apt-get install -y ${missing[*]}), then rerun"
fi
command -v git >/dev/null 2>&1 || die "git is required; install it, then rerun"
command -v python3 >/dev/null 2>&1 || die "python3 is required; install it, then rerun"

if [[ -d "$DIR/.git" ]]; then
  # Rerunning the one-liner updates a clean checkout; local edits are never touched.
  if [[ -z "$(git -C "$DIR" status --porcelain --untracked-files=no)" ]] \
     && git -C "$DIR" pull --ff-only --quiet 2>/dev/null; then
    say "using the existing checkout at $DIR (updated)"
  else
    say "using the existing checkout at $DIR as is (local changes or no fast-forward; not updated)"
  fi
elif [[ -e "$DIR" ]]; then
  die "$DIR exists and is not a git checkout; set WB_DIR to another directory"
else
  say "cloning $REPO_URL ($REF) into $DIR"
  mkdir -p "$(dirname "$DIR")"
  for attempt in 1 2 3; do
    git clone --quiet --branch "$REF" "$REPO_URL" "$DIR" && break
    [[ "$attempt" == 3 ]] && die "could not clone $REPO_URL; check the network, then rerun"
    say "clone failed; retrying in $((attempt * 5))s"
    sleep $((attempt * 5))
  done
fi
say "running $(git -C "$DIR" rev-parse --short HEAD) of $REPO_URL"

# `curl ... | bash` leaves stdin on the pipe; give the menu the terminal when there is one.
if [[ ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then
  exec "$DIR/install.sh" </dev/tty
fi
exec "$DIR/install.sh"

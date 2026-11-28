#!/usr/bin/env bash
# Packages for one host class. Safe to re-run: it converges on the repo's lists.
#
#   scripts/install-packages.sh HOSTCLASS [--upgrade]   essentials (every setup run)
#   scripts/install-packages.sh --apps                  macOS: the optional packages/Brewfile.apps
#
#   laptop-mac     Homebrew, then packages/Brewfile
#   laptop-ubuntu  sudo apt-get packages/apt.txt, then the pinned binaries of versions.json
#   cluster        the pinned binaries only (rootless: no sudo, no Homebrew)
#
# Pinned binaries go to ~/.local/bin (scripts/versions.py install-binaries). --upgrade also
# upgrades Homebrew/apt packages to their current releases. BOOTSTRAP_DRY_RUN=1 previews.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/os.sh
. "$ROOT_DIR/scripts/lib/os.sh"

HOSTCLASS="" UPGRADE=0 APPS=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --upgrade) UPGRADE=1; shift ;;
    --apps) APPS=1; shift ;;
    laptop-mac|laptop-ubuntu|cluster) HOSTCLASS="$1"; shift ;;
    -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

ensure_homebrew() {
  load_homebrew_env && return 0
  local url="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
  if is_dry_run; then
    printf '[dry-run] install Homebrew from %s\n' "$url"
    return 0
  fi
  info "installing Homebrew (it asks for your macOS password)"
  if [[ -t 0 ]]; then
    /bin/bash -c "$(curl -fsSL "$url")"
  else
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL "$url")"
  fi
  load_homebrew_env || die "Homebrew installed but brew is not on PATH"
}

brew_bundle() {  # file
  local file="$1"
  if is_dry_run; then
    if command -v brew >/dev/null 2>&1; then
      brew bundle check --file "$file" --no-upgrade --verbose || true
    else
      printf '[dry-run] brew bundle install --file %s\n' "$file"
    fi
    return 0
  fi
  local -a args=(bundle install --file "$file")
  [[ "$UPGRADE" == "1" ]] || args+=(--no-upgrade)
  # One failed entry (a cask that needs a password on a non-interactive run, say) must not
  # stop the rest of the setup; the summary says what to rerun.
  if ! brew "${args[@]}"; then
    warn "some entries of ${file#"$ROOT_DIR"/} did not install; rerun 'just' (or brew bundle --file $file) from a terminal"
  fi
}

apt_install() {
  local -a pkgs sudo=()
  mapfile -t pkgs < <(grep -Ev '^[[:space:]]*(#|$)' "$ROOT_DIR/packages/apt.txt")
  [[ "$(id -u)" -eq 0 ]] || sudo=(sudo)
  if is_dry_run; then
    printf '[dry-run] %s apt-get install -y %s\n' "${sudo[*]:-}" "${pkgs[*]}"
    return 0
  fi
  info "apt packages (sudo): ${pkgs[*]}"
  "${sudo[@]}" apt-get update -qq
  "${sudo[@]}" apt-get install -y "${pkgs[@]}"
  [[ "$UPGRADE" == "1" ]] && "${sudo[@]}" apt-get install -y --only-upgrade "${pkgs[@]}"
  return 0
}

if [[ "$APPS" == "1" ]]; then
  is_macos || die "Brewfile.apps is for macOS"
  ensure_homebrew
  brew_bundle "$ROOT_DIR/packages/Brewfile.apps"
  exit 0
fi

[[ -n "$HOSTCLASS" ]] || HOSTCLASS="$(detect_hostclass)"
case "$HOSTCLASS" in
  laptop-mac)
    is_macos || die "laptop-mac needs macOS"
    ensure_homebrew
    [[ "$UPGRADE" == "1" ]] && ! is_dry_run && brew update
    brew_bundle "$ROOT_DIR/packages/Brewfile"
    ;;
  laptop-ubuntu)
    apt_install
    if command -v python3 >/dev/null 2>&1; then
      python3 "$ROOT_DIR/scripts/versions.py" install-binaries
    else
      printf '[dry-run] pinned binaries into ~/.local/bin (after apt installs python3)\n'
    fi
    ;;
  cluster)
    python3 "$ROOT_DIR/scripts/versions.py" install-binaries
    ;;
esac

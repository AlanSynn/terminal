#!/usr/bin/env bash
# Packages for one host class. Safe to re-run: it converges on the repo's lists.
#
#   scripts/install-packages.sh HOSTCLASS [--upgrade]   essentials (every setup run)
#   scripts/install-packages.sh --apps                  macOS: the optional packages/Brewfile.apps
#
#   laptop-mac     Homebrew, then packages/Brewfile. Homebrew has built no Intel bottles since
#                  September 2026, so on an Intel Mac (and on a Mac without Homebrew, which
#                  needs an administrator) the command-line tools come from the pinned
#                  binaries instead and Homebrew installs only the apps and fonts.
#   laptop-ubuntu  sudo apt-get packages/apt.txt, then the pinned binaries of versions.json
#   cluster        the pinned binaries only (rootless: no sudo, no Homebrew)
#
# Pinned binaries go to ~/.local/bin (scripts/versions.py install-binaries). --upgrade also
# upgrades Homebrew/apt packages to their current releases. BOOTSTRAP_DRY_RUN=1 previews.
# Each part runs even when an earlier one failed; the exit status is 1 if any did.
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
  # Homebrew runs on Intel Macs until September 2027 at the earliest, but its installer has
  # refused them since September 2026: they get the last version that did not.
  local version=HEAD url rc=0
  if is_intel_mac; then version=df3c2556141c012eaba0453ede7a1bd4f05b824c; fi
  url="https://raw.githubusercontent.com/Homebrew/install/$version/install.sh"
  if is_dry_run; then
    printf '[dry-run] install Homebrew from %s\n' "$url"
    return 0
  fi
  if ! id -Gn | tr ' ' '\n' | grep -qx admin; then
    warn "Homebrew needs an administrator account and $(id -un) is not one: apps and fonts are skipped (after an administrator installs Homebrew, rerun 'just')"
    return 1
  fi
  info "installing Homebrew (it asks for your macOS password)"
  if [[ -t 0 ]]; then
    /bin/bash -c "$(curl -fsSL --retry 4 --connect-timeout 30 "$url")" || rc=$?
  else
    NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL --retry 4 --connect-timeout 30 "$url")" || rc=$?
  fi
  load_homebrew_env && return 0
  warn "Homebrew did not install (status $rc): apps and fonts are skipped until it does (rerun 'just')"
  return 1
}

brew_bundle() {  # file
  local file="$1" skip
  skip="$(brew_formulae_to_skip "$file")"
  if [[ -n "$skip" ]]; then
    info "Intel Mac: Homebrew would build these from source, so they are skipped: $skip"
    export HOMEBREW_BUNDLE_BREW_SKIP="$skip"
  fi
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
  brew "${args[@]}" && return 0
  # A download that failed once usually works on the next try.
  warn "some entries of ${file#"$ROOT_DIR"/} did not install; trying them once more"
  brew "${args[@]}" && return 0
  warn "some entries of ${file#"$ROOT_DIR"/} still did not install; 'brew bundle check --verbose --file $file' lists them"
  return 1
}

pinned_binaries() {
  if command -v python3 >/dev/null 2>&1; then
    python3 "$ROOT_DIR/scripts/versions.py" install-binaries
  elif is_dry_run; then
    printf '[dry-run] pinned binaries into ~/.local/bin (once python3 is installed)\n'
  else
    error "python3 is missing, so the pinned tools were not installed"
    return 1
  fi
}

apt_install() {
  local -a pkgs sudo=() opts=(-o Acquire::Retries=3 -o DPkg::Lock::Timeout=600)
  mapfile -t pkgs < <(grep -Ev '^[[:space:]]*(#|$)' "$ROOT_DIR/packages/apt.txt")
  [[ "$(id -u)" -eq 0 ]] || sudo=(sudo)
  if is_dry_run; then
    printf '[dry-run] %s apt-get install -y %s\n' "${sudo[*]:-}" "${pkgs[*]}"
    return 0
  fi
  # A fresh Ubuntu often runs unattended-upgrades first: wait for its lock instead of failing.
  info "apt packages (sudo): ${pkgs[*]}"
  "${sudo[@]}" apt-get "${opts[@]}" update -qq || warn "apt-get update failed; installing from the current package lists"
  "${sudo[@]}" env DEBIAN_FRONTEND=noninteractive apt-get "${opts[@]}" install -y "${pkgs[@]}" || return 1
  if [[ "$UPGRADE" == "1" ]]; then
    "${sudo[@]}" env DEBIAN_FRONTEND=noninteractive apt-get "${opts[@]}" install -y --only-upgrade "${pkgs[@]}" || return 1
  fi
  return 0
}

if [[ "$APPS" == "1" ]]; then
  is_macos || die "Brewfile.apps is for macOS"
  ensure_homebrew || exit 1
  brew_bundle "$ROOT_DIR/packages/Brewfile.apps"
  exit
fi

status=0
[[ -n "$HOSTCLASS" ]] || HOSTCLASS="$(detect_hostclass)"
case "$HOSTCLASS" in
  laptop-mac)
    is_macos || die "laptop-mac needs macOS"
    brew_ok=1
    ensure_homebrew || { brew_ok=0; status=1; }
    if is_intel_mac || [[ "$brew_ok" == "0" ]]; then
      info "command-line tools from the pinned releases in packages/versions.json"
      pinned_binaries || status=1
    fi
    if [[ "$brew_ok" == "1" ]]; then
      if [[ "$UPGRADE" == "1" ]] && ! is_dry_run; then
        brew update || warn "brew update failed; installing from the current index"
      fi
      brew_bundle "$ROOT_DIR/packages/Brewfile" || status=1
    fi
    ;;
  laptop-ubuntu)
    apt_install || { error "apt packages did not install (the pinned tools are installed anyway)"; status=1; }
    pinned_binaries || status=1
    ;;
  cluster)
    pinned_binaries || status=1
    ;;
esac
exit "$status"

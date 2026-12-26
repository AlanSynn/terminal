#!/usr/bin/env bash
# OS and package-manager detection helpers.

detect_os() {
  case "$(uname -s)" in
    Darwin) printf 'darwin\n' ;;
    Linux) printf 'linux\n' ;;
    *) uname -s | tr '[:upper:]' '[:lower:]' ;;
  esac
}

detect_arch() {
  case "$(uname -m)" in
    arm64|aarch64) printf 'arm64\n' ;;
    x86_64|amd64) printf 'amd64\n' ;;
    *) uname -m ;;
  esac
}

is_macos() { [[ "$(detect_os)" == "darwin" ]]; }
is_linux() { [[ "$(detect_os)" == "linux" ]]; }

linux_id() {
  if [[ -r /etc/os-release ]]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    printf '%s\n' "${ID:-linux}"
  else
    printf 'linux\n'
  fi
}

package_manager() {
  if command -v apt-get >/dev/null 2>&1; then printf 'apt\n'; return; fi
  if command -v dnf >/dev/null 2>&1; then printf 'dnf\n'; return; fi
  if command -v pacman >/dev/null 2>&1; then printf 'pacman\n'; return; fi
  if command -v zypper >/dev/null 2>&1; then printf 'zypper\n'; return; fi
  printf 'unknown\n'
}

# Homebrew is macOS-only here: Linux uses apt (laptops) and pinned binaries (versions.json).
brew_candidates() {
  printf '%s\n' /opt/homebrew/bin/brew /usr/local/bin/brew
}

find_brew() {
  if command -v brew >/dev/null 2>&1; then
    command -v brew
    return 0
  fi
  local candidate
  while IFS= read -r candidate; do
    if [[ -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done < <(brew_candidates)
  return 1
}

load_homebrew_env() {
  local brew_bin
  if brew_bin="$(find_brew)"; then
    eval "$("$brew_bin" shellenv)"
    return 0
  fi
  return 1
}

# The hardware, not the current process: a Rosetta shell on Apple silicon still reports arm64.
is_intel_mac() {
  is_macos && [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != "1" ]]
}

# The formulae of a Brewfile that `brew bundle` skips on this Mac (its HOMEBREW_BUNDLE_BREW_SKIP):
# none on Apple silicon, all on an Intel Mac. Homebrew has built no Intel bottles since September
# 2026 (support tier 3), so every formula would compile from source, tmux alone for longer than
# 20 minutes. There the pinned releases (packages/versions.json) replace them, and git comes
# from the Command Line Tools.
brew_formulae_to_skip() {  # brewfile
  is_intel_mac || return 0
  sed -nE 's/^[[:space:]]*brew[[:space:]]+"([^"]+)".*/\1/p' "$1" | tr '\n' ' ' | sed 's/ $//'
}

# Host class (mirrors .chezmoitemplates/hostclass): laptop-mac | laptop-ubuntu | cluster.
detect_hostclass() {
  if is_macos; then
    printf 'laptop-mac\n'
  elif command -v sbatch >/dev/null 2>&1 || [[ -d /opt/slurm ]]; then
    printf 'cluster\n'
  else
    printf 'laptop-ubuntu\n'
  fi
}

# Site overlay for clusters (mirrors .chezmoitemplates/site).
detect_site() {
  if [[ -d /storage/scratch1 ]]; then printf 'pace-phoenix\n'; else printf 'generic\n'; fi
}

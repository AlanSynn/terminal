#!/usr/bin/env bash
# What this machine has, as a fresh login shell sees it (read-only, never fails the run).
# Runs at the end of every setup and as `just doctor`.
#   scripts/doctor.sh [HOSTCLASS]
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/os.sh
. "$ROOT_DIR/scripts/lib/os.sh"

HOSTCLASS="${1:-${WB_HOSTCLASS:-$(detect_hostclass)}}"
info "doctor: $HOSTCLASS, $(detect_os)/$(detect_arch), repo $ROOT_DIR"

tools=(git curl chezmoi just jq tmux rg fzf gh starship uv micromamba claude codex opencode pi agy)
case "$HOSTCLASS" in
  laptop-mac) tools+=(brew op tailscale orca) ;;
  laptop-ubuntu) tools+=(zsh tailscale orca-ide) ;;
esac

# Ask the shell this host class logs in with, so the answer includes the managed PATH.
login_shell=(zsh -lc)
[[ "$HOSTCLASS" == "cluster" ]] && login_shell=(bash -lc)
command -v "${login_shell[0]}" >/dev/null 2>&1 || login_shell=(bash -c)
probe='for t in "$@"; do p=$(command -v "$t" 2>/dev/null) && printf "%s\t%s\n" "$t" "$p" || printf "%s\t-\n" "$t"; done'
missing=()
while IFS=$'\t' read -r tool path; do
  if [[ "$path" == "-" ]]; then
    missing+=("$tool")
  else
    success "$tool: $path"
  fi
done < <("${login_shell[@]}" "$probe" doctor "${tools[@]}" 2>/dev/null)
[[ ${#missing[@]} -eq 0 ]] || warn "not found in a new login shell: ${missing[*]} (rerun 'just', or see the summary above)"

load_homebrew_env || true  # the checks below run the tools from here
PATH="$HOME/.local/bin:$PATH"

if command -v chezmoi >/dev/null 2>&1 && [[ -f "$HOME/.config/chezmoi/chezmoi.toml" ]]; then
  n="$(chezmoi status --source "$ROOT_DIR" --exclude scripts,externals 2>/dev/null | wc -l | tr -d ' ')"
  [[ "$n" == "0" ]] && success "dotfiles: in sync with the repo" || warn "dotfiles: $n file(s) differ from the repo ('just drift' lists them)"
fi
if [[ "$HOSTCLASS" == "laptop-mac" ]] && command -v brew >/dev/null 2>&1; then
  HOMEBREW_BUNDLE_BREW_SKIP="$(brew_formulae_to_skip "$ROOT_DIR/packages/Brewfile")" \
    brew bundle check --file "$ROOT_DIR/packages/Brewfile" --no-upgrade >/dev/null 2>&1 \
    && success "Brewfile: all essentials installed" || warn "Brewfile: some essentials missing (rerun 'just')"
fi
exit 0

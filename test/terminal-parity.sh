#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/redact.sh
. "$ROOT_DIR/scripts/lib/redact.sh"

command -v chezmoi >/dev/null 2>&1 || die "chezmoi is required for terminal parity checks"

DIFF_FILE="$(mktemp "${TMPDIR:-/tmp}/workstation-terminal-parity.XXXXXX.diff")"
trap 'rm -f "$DIFF_FILE"' EXIT

failures=0
compare_rendered() {
  local source_rel="$1" dest="$2"
  if [[ ! -f "$dest" ]]; then
    error "terminal target missing: $dest"
    failures=$((failures + 1))
    return 0
  fi
  if ! chezmoi execute-template -S "$ROOT_DIR" -f "$ROOT_DIR/home/$source_rel" | diff -u "$dest" - >"$DIFF_FILE"; then
    error "terminal parity mismatch: $source_rel -> $dest"
    redact_stream < "$DIFF_FILE"
    failures=$((failures + 1))
  fi
}

compare_plain() {
  local source_rel="$1" dest="$2"
  if [[ ! -f "$dest" ]]; then
    error "terminal target missing: $dest"
    failures=$((failures + 1))
    return 0
  fi
  if ! diff -u "$dest" "$ROOT_DIR/home/$source_rel" >"$DIFF_FILE"; then
    error "terminal parity mismatch: $source_rel -> $dest"
    redact_stream < "$DIFF_FILE"
    failures=$((failures + 1))
  fi
}

# Shell (zsh on the Mac; the cluster bash files are checked by test/render-matrix.sh)
compare_rendered "dot_zshrc.tmpl" "$HOME/.zshrc"
compare_rendered "dot_zprofile.tmpl" "$HOME/.zprofile"
compare_plain "private_dot_zshenv" "$HOME/.zshenv"
compare_rendered "private_dot_config/shell/env.sh.tmpl" "$HOME/.config/shell/env.sh"
compare_plain "private_dot_config/shell/interactive.sh" "$HOME/.config/shell/interactive.sh"

# Terminal, editor, prompt
compare_rendered "dot_tmux.conf.tmpl" "$HOME/.tmux.conf"
compare_plain "dot_vimrc" "$HOME/.vimrc"
compare_plain "private_dot_config/nvim/init.vim" "$HOME/.config/nvim/init.vim"
compare_plain "private_dot_config/starship.toml" "$HOME/.config/starship.toml"
compare_plain "private_dot_config/ghostty/config.ghostty" "$HOME/.config/ghostty/config.ghostty"
compare_plain "private_dot_config/ghostty/themes/catppuccin-latte.conf" "$HOME/.config/ghostty/themes/catppuccin-latte.conf"

# Git, ssh, gpg
compare_rendered "dot_gitconfig.tmpl" "$HOME/.gitconfig"
compare_plain "private_dot_config/git/ignore" "$HOME/.config/git/ignore"
compare_rendered "private_dot_ssh/config.tmpl" "$HOME/.ssh/config"
# ssh host aliases live in the private layer (~/.config/terminal-private/ssh), not in this repo.
compare_rendered "private_dot_gnupg/gpg-agent.conf.tmpl" "$HOME/.gnupg/gpg-agent.conf"

# Misc dotfiles
compare_plain "dot_condarc" "$HOME/.condarc"
compare_plain "dot_clang-format" "$HOME/.clang-format"
compare_plain "private_dot_local/bin/env" "$HOME/.local/bin/env"
compare_plain "private_dot_local/bin/executable_glm-latest-sync" "$HOME/.local/bin/glm-latest-sync"
compare_plain "private_dot_local/bin/executable_screens" "$HOME/.local/bin/screens"

# Agent layer: whole files owned by this repo (shared settings files are fill-only merges,
# checked by `chezmoi verify`/render-matrix instead of byte comparison)
compare_plain "dot_ccv.sh" "$HOME/.ccv.sh"
compare_plain "dot_ccv-providers.sh" "$HOME/.ccv-providers.sh"
compare_plain "dot_claude/executable_statusline.py" "$HOME/.claude/statusline.py"
compare_plain "dot_claude/themes/catppuccin-latte.json" "$HOME/.claude/themes/catppuccin-latte.json"
compare_plain "dot_codex/astra.config.toml" "$HOME/.codex/astra.config.toml"
compare_plain "dot_codex/ultra.config.toml" "$HOME/.codex/ultra.config.toml"
compare_rendered "private_dot_config/coresearch/skills.json.tmpl" "$HOME/.config/coresearch/skills.json"

if [[ "$failures" -gt 0 ]]; then
  die "terminal parity failed with $failures mismatch(es)"
fi
success "terminal parity checks passed"

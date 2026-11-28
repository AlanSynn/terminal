#!/usr/bin/env bash
# Private layer (~/.config/terminal-private; see scripts/lib/private.sh). This public repo
# works without it: templates fall back to public defaults and ssh's Include matches nothing.
#
#   scripts/private-layer.sh status          where it is and what it holds (file names only)
#   scripts/private-layer.sh pull [--dry-run]
#       clone AlanSynn/terminal-private with GitHub auth (gh, or an SSH key such as the
#       1Password SSH agent's), or fast-forward an existing clone; then run `chezmoi apply`
#   scripts/private-layer.sh push HOST       copy data.json only to HOST over ssh, so a cluster
#       gets its trust text and private repo list without holding a GitHub credential
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

DRY_RUN="${BOOTSTRAP_DRY_RUN:-0}"
show_dir="${WB_PRIVATE_DIR/#$HOME/~}"

harden() {
  chmod 700 "$WB_PRIVATE_DIR"
  find "$WB_PRIVATE_DIR" -path "$WB_PRIVATE_DIR/.git" -prune -o -type d -exec chmod 700 {} + \
    -o -type f -exec chmod 600 {} +
}

cmd_status() {
  if [[ -d "$WB_PRIVATE_DIR/.git" ]]; then
    info "private layer: $show_dir (clone of $WB_PRIVATE_REPO at $(git -C "$WB_PRIVATE_DIR" rev-parse --short HEAD 2>/dev/null || echo '?'))"
  elif [[ -d "$WB_PRIVATE_DIR" ]]; then
    info "private layer: $show_dir (copy pushed from a laptop; refresh with 'just private-push HOST' there)"
  else
    warn "no private layer at $show_dir: public defaults in use (after 'gh auth login', run 'just private')"
    return 0
  fi
  local n; n="$(find "$WB_PRIVATE_DIR/ssh" -name '*.conf' 2>/dev/null | wc -l | tr -d ' ')"
  info "  ssh host files: $n"
  [[ -f "$WB_PRIVATE_DIR/data.json" ]] && info "  data.json: present" || warn "  data.json: missing"
  [[ -f "$WB_PRIVATE_DIR/secrets.refs" ]] && info "  secrets.refs: present" || info "  secrets.refs: absent"
  local mode; mode="$(stat -f '%Lp' "$WB_PRIVATE_DIR" 2>/dev/null || stat -c '%a' "$WB_PRIVATE_DIR")"
  [[ "$mode" == "700" ]] || warn "  $show_dir is mode $mode; expected 700"
  return 0
}

cmd_pull() {
  [[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1
  if [[ -d "$WB_PRIVATE_DIR/.git" ]]; then
    if [[ "$DRY_RUN" == "1" ]]; then
      info "would fast-forward the private layer at $show_dir"
      return 0
    fi
    if git -C "$WB_PRIVATE_DIR" pull --ff-only --quiet; then
      harden
      success "private layer up to date ($(git -C "$WB_PRIVATE_DIR" rev-parse --short HEAD))"
    else
      warn "private layer pull failed (offline, no access, or local commits); left as is"
    fi
    return 0
  fi
  if [[ -e "$WB_PRIVATE_DIR" ]]; then
    info "private layer at $show_dir is a pushed copy, not a clone; left as is"
    return 0
  fi
  if [[ "$WB_PRIVATE_REPO" != /* && "$WB_PRIVATE_REPO" != file://* ]] && ! github_access; then
    warn "private layer not fetched: no GitHub access yet. Run 'gh auth login' (or enable the 1Password SSH agent), then 'just private'"
    return 0
  fi
  if [[ "$DRY_RUN" == "1" ]]; then
    info "would clone $WB_PRIVATE_REPO into $show_dir (mode 700)"
    return 0
  fi
  (umask 077; mkdir -p "$(dirname "$WB_PRIVATE_DIR")"; clone_github "$WB_PRIVATE_REPO" "$WB_PRIVATE_DIR") || {
    rm -rf "$WB_PRIVATE_DIR"
    warn "could not clone $WB_PRIVATE_REPO (no access with this GitHub login?); public defaults stay in use"
    return 0
  }
  harden
  success "private layer cloned into $show_dir; 'chezmoi apply' (or ./install.sh) now uses it"
}

cmd_push() {
  local host="${1:-}"
  [[ -n "$host" ]] || die "usage: scripts/private-layer.sh push HOST"
  [[ -f "$WB_PRIVATE_DIR/data.json" ]] || die "no $show_dir/data.json to push (run 'just private' first)"
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$WB_PRIVATE_DIR/data.json" \
    || die "$show_dir/data.json is not valid JSON; not pushed"
  ssh -o BatchMode=yes "$host" 'umask 077; d=~/.config/terminal-private; mkdir -p "$d" && chmod 700 "$d" && cat > "$d/data.json.tmp" && mv "$d/data.json.tmp" "$d/data.json" && chmod 600 "$d/data.json"' \
    < "$WB_PRIVATE_DIR/data.json"
  success "pushed data.json to $host:~/.config/terminal-private (ssh host files and 1Password references stay on laptops); run 'chezmoi apply' there"
}

case "${1:-status}" in
  status) cmd_status ;;
  pull) shift; cmd_pull "${1:-}" ;;
  push) shift; cmd_push "${1:-}" ;;
  -h|--help) sed -n '2,12p' "$0" ;;
  *) die "unknown command: $1 (status|pull|push)" ;;
esac

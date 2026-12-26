#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/os.sh
. "$ROOT_DIR/scripts/lib/os.sh"

HOSTCLASS="${WB_INSTALL_HOSTCLASS:-$(detect_hostclass)}"
ACTION="${WB_INSTALL_ACTION:-dry-run}"
ASSUME_YES="${WB_INSTALL_ASSUME_YES:-0}"
RUN_ID="${WB_INSTALL_RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)-$$}"

usage() {
  cat <<'USAGE'
Usage: ./install.sh

The friendly front of the setup: everything is chosen on screen, so a new machine starts
with one command and no flags.

First screen (one keypress):
  Enter  set up everything for the detected machine; files chezmoi would change are
         backed up first
  p      preview only     c  customize (host class, action)     q  quit

Without a terminal it only previews, unless WB_INSTALL_ACTION=apply and
WB_INSTALL_ASSUME_YES=1 are set (as `just cluster HOST` does for a remote run).
WB_INSTALL_HOSTCLASS / WB_INSTALL_ACTION preselect and skip the screens.
Scripts and tests can call ./bootstrap.sh directly.
USAGE
}

if [[ $# -gt 0 ]]; then
  case "$1" in
    --help|-h) usage; exit 0 ;;
    *) die "install choices are made on screen; run ./install.sh (or ./bootstrap.sh --help)" ;;
  esac
fi

validate_hostclass() {
  case "$1" in laptop-mac|laptop-ubuntu|cluster) ;; *) die "unsupported host class: $1" ;; esac
}
normalize_action() {
  case "$1" in preview|dry-run) printf 'dry-run\n' ;; plan|plan-only) printf 'plan-only\n' ;; *) printf '%s\n' "$1" ;; esac
}
validate_action() {
  case "$1" in dry-run|apply|plan-only|quit) ;; *) die "unsupported action: $1" ;; esac
}
bool_is_true() { case "$1" in 1|true|yes) return 0 ;; *) return 1 ;; esac; }

# Decide interactivity once: inside $(menu_choice ...) stdout is a pipe.
if [[ -t 0 && -t 1 ]]; then INSTALL_INTERACTIVE=1; else INSTALL_INTERACTIVE=0; fi
is_tty() { [[ "$INSTALL_INTERACTIVE" == "1" ]]; }

summary() {
  case "$HOSTCLASS" in
    laptop-mac) printf 'Homebrew essentials, 1Password, Tailscale, Orca, macOS preferences' ;;
    laptop-ubuntu) printf 'apt essentials, pinned tools in ~/.local/bin, Tailscale, Orca, zsh' ;;
    cluster) printf 'pinned tools in ~/.local/bin (no sudo, no Homebrew), bash' ;;
  esac
}

menu_choice() {
  local title="$1" current="$2"
  shift 2
  local specs=("$@") answer value label i spec
  is_tty || { printf '%s\n' "$current"; return 0; }
  while true; do
    printf '\n%s\n' "$title" > /dev/tty
    i=1
    for spec in "${specs[@]}"; do
      value="${spec%%|*}"; label="${spec#*|}"
      if [[ "$value" == "$current" ]]; then printf '  %d) %s  [default]\n' "$i" "$label" > /dev/tty
      else printf '  %d) %s\n' "$i" "$label" > /dev/tty; fi
      i=$((i + 1))
    done
    printf 'Choose 1-%d [%s]: ' "${#specs[@]}" "$current" > /dev/tty
    IFS= read -r answer < /dev/tty || answer=""
    answer="${answer:-$current}"
    if [[ "$answer" =~ ^[0-9]+$ ]] && (( answer >= 1 && answer <= ${#specs[@]} )); then
      printf '%s\n' "${specs[$((answer - 1))]%%|*}"; return 0
    fi
    for spec in "${specs[@]}"; do
      [[ "$answer" == "${spec%%|*}" ]] && { printf '%s\n' "$answer"; return 0; }
    done
    warn "invalid choice: $answer"
  done
}

# One screen, one keypress: Enter sets up everything for the detected machine.
quick_screen() {
  local answer extra=""
  [[ "$HOSTCLASS" == "cluster" ]] || extra="1Password unlock, "
  cat > /dev/tty <<SCREEN

workstation-bootstrap
---------------------
This machine:  $HOSTCLASS ($(detect_os) $(detect_arch))
Will set up:   $(summary)
               agent CLIs (claude, codex, opencode, pi, agy), ${extra}private layer, secrets,
               dotfiles (shell, tmux, vim, git, ssh, agents), ~/Workspace
Safety:        files that would change are backed up first; nothing secret is printed

  Enter  set up everything
  p      preview only (no changes)
  c      customize (host class, action)
  q      quit
SCREEN
  while true; do
    printf 'Choice [Enter]: ' > /dev/tty
    IFS= read -r answer < /dev/tty || answer=q
    case "$answer" in
      "") ACTION=apply; ASSUME_YES=1; return 0 ;;
      p|P) ACTION=dry-run; return 0 ;;
      c|C) return 1 ;;
      q|Q) ACTION=quit; return 0 ;;
      *) warn "choose Enter, p, c or q" ;;
    esac
  done
}

select_from_interface() {
  if ! is_tty; then
    info "non-interactive mode: using WB_INSTALL_* environment/default selections"
    return 0
  fi
  [[ -n "${WB_INSTALL_ACTION:-}" ]] && return 0   # preselected (e.g. `just cluster HOST`)
  quick_screen && return 0
  HOSTCLASS="$(menu_choice 'Host class' "$HOSTCLASS" \
    'laptop-mac|laptop-mac — macOS laptop: Homebrew, zsh, 1Password, Tailscale, Orca' \
    'laptop-ubuntu|laptop-ubuntu — Ubuntu laptop: apt + pinned tools, zsh, Tailscale, Orca' \
    'cluster|cluster — rootless HPC account: no sudo/brew, bash, pinned ~/.local/bin tools')"
  validate_hostclass "$HOSTCLASS"
  ACTION="$(menu_choice 'Action' 'dry-run' \
    'dry-run|preview — show every step without changing anything' \
    'apply|apply — real setup; asks you to type APPLY' \
    'plan-only|plan only — print the plan and exit' \
    'quit|quit — exit without running anything')"
  validate_action "$ACTION"
}

validate_hostclass "$HOSTCLASS"
ACTION="$(normalize_action "$ACTION")"
validate_action "$ACTION"
select_from_interface
[[ "$ACTION" == "quit" ]] && { info "aborted before any action"; exit 0; }

set_bootstrap_args() {
  BOOT_ARGS=(--hostclass "$HOSTCLASS")
  [[ "$ACTION" == "dry-run" ]] && BOOT_ARGS+=(--dry-run)
  if [[ "$ACTION" == "apply" ]] && bool_is_true "$ASSUME_YES"; then BOOT_ARGS+=(--yes); fi
  return 0
}
set_bootstrap_args

cat <<PLAN

Selected plan
-------------
run id:   $RUN_ID
repo:     $ROOT_DIR
host:     $HOSTCLASS ($(detect_os) / $(detect_arch))
action:   $ACTION
engine:   ./bootstrap.sh ${BOOT_ARGS[*]}
PLAN

if [[ "$ACTION" == "plan-only" ]]; then
  success "plan rendered; no changes made (run id: $RUN_ID)"
  exit 0
fi

if [[ "$ACTION" == "apply" ]] && ! bool_is_true "$ASSUME_YES"; then
  is_tty || die "a real apply without a terminal needs WB_INSTALL_ASSUME_YES=1"
  printf '\nType APPLY to run a real %s setup: ' "$HOSTCLASS" > /dev/tty
  IFS= read -r answer < /dev/tty || answer=""
  [[ "$answer" == "APPLY" ]] || die "apply cancelled"
fi

"$ROOT_DIR/bootstrap.sh" "${BOOT_ARGS[@]}"

if [[ "$ACTION" == "dry-run" ]] && is_tty; then
  printf '\nPreview finished. Apply this same setup now? [y/N]: ' > /dev/tty
  IFS= read -r answer < /dev/tty || answer=""
  case "$answer" in
    y|Y|yes|YES) ACTION=apply; ASSUME_YES=1; set_bootstrap_args; "$ROOT_DIR/bootstrap.sh" "${BOOT_ARGS[@]}" ;;
  esac
fi
success "installer complete (run id: $RUN_ID)"

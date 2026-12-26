#!/usr/bin/env bash
# The setup engine behind ./install.sh (and CI/tests): one ordered list of idempotent steps
# for a host class. Re-running converges on the repo; --upgrade also moves Homebrew/apt
# packages and agent CLIs forward.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOSTCLASS=""
DRY_RUN=0
ASSUME_YES=0
UPGRADE=0

usage() {
  cat <<USAGE
Usage: ./bootstrap.sh [--hostclass laptop-mac|laptop-ubuntu|cluster] [--dry-run] [--yes] [--upgrade]

Sets up a laptop (macOS, Ubuntu) or a rootless cluster account from this repository.
The host class is detected when omitted; clusters never use sudo or Homebrew.
  --dry-run   preview every step; nothing changes
  --yes       let chezmoi replace existing files (they are backed up first)
  --upgrade   also upgrade Homebrew/apt packages and agent CLIs older than their pins
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --hostclass) HOSTCLASS="${2:?missing host class}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --yes|-y) ASSUME_YES=1; shift ;;
    --upgrade) UPGRADE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done

export BOOTSTRAP_DRY_RUN="$DRY_RUN" BOOTSTRAP_ASSUME_YES="$ASSUME_YES"

# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/os.sh
. "$ROOT_DIR/scripts/lib/os.sh"
# shellcheck source=scripts/lib/redact.sh
. "$ROOT_DIR/scripts/lib/redact.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

HOSTCLASS="${HOSTCLASS:-$(detect_hostclass)}"
case "$HOSTCLASS" in
  laptop-mac)
    is_macos || die "host class laptop-mac needs macOS" ;;
  laptop-ubuntu)
    # apt paths run only on a positively identified Ubuntu.
    is_linux && [[ "$(linux_id)" == "ubuntu" ]] \
      || die "host class laptop-ubuntu needs Ubuntu (found: $(detect_os)/$(linux_id 2>/dev/null || true)); use --hostclass cluster for a rootless account" ;;
  cluster)
    is_linux || die "host class cluster is for Linux accounts" ;;
  *) die "unsupported host class: $HOSTCLASS" ;;
esac
SITE=""
[[ "$HOSTCLASS" == "cluster" ]] && SITE="${WB_SITE:-$(detect_site)}"
LAPTOP=1; [[ "$HOSTCLASS" == "cluster" ]] && LAPTOP=0
export BOOTSTRAP_HOSTCLASS="$HOSTCLASS" WB_HOSTCLASS="$HOSTCLASS"
export WB_WORKSPACE_ROOT="${WB_WORKSPACE_ROOT:-$HOME/Workspace}"

info "hostclass=$HOSTCLASS${SITE:+ site=$SITE} dry_run=$DRY_RUN upgrade=$UPGRADE os=$(detect_os) arch=$(detect_arch)"

STEP_INDEX=0
UNFINISHED=()  # "name|rerun command" for every step that failed or was skipped

# One step: it reports its result and the run goes on. A later step checks what it needs
# itself, so a failure stays where it happened, and the summary at the end names each
# unfinished step with the command that retries it.
step() {  # name rerun-command command...
  local name="$1" rerun="$2" status started elapsed
  shift 2
  STEP_INDEX=$((STEP_INDEX + 1))
  started=$SECONDS
  info "step $STEP_INDEX start: $name"
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run-step] '
    printf '%q ' "$@"
    printf '\n'
  fi
  set +e
  "$@"
  status=$?
  set -e
  elapsed=$((SECONDS - started))
  if [[ "$status" -eq 0 ]]; then
    success "step $STEP_INDEX complete: $name (${elapsed}s)"
  else
    error "step $STEP_INDEX failed: $name (${elapsed}s, status=$status); continuing with the rest"
    UNFINISHED+=("$name|$rerun")
  fi
  return 0
}

skip_step() {  # name rerun-command reason
  STEP_INDEX=$((STEP_INDEX + 1))
  warn "step $STEP_INDEX skipped: $1 ($3)"
  UNFINISHED+=("$1|$2")
}

step_failed() {  # name
  local u
  for u in ${UNFINISHED[@]+"${UNFINISHED[@]}"}; do [[ "${u%%|*}" == "$1" ]] && return 0; done
  return 1
}

# Problems that would make most steps fail are found before anything changes.
preflight() {
  local free_kb
  if ! curl -fsSI --max-time 15 https://github.com >/dev/null 2>&1; then
    [[ "$DRY_RUN" == "1" ]] || die "github.com is not reachable: connect to the network, then rerun (nothing has changed)"
    warn "github.com is not reachable: this preview cannot check downloads"
  fi
  if [[ "$LAPTOP" == "1" ]]; then
    free_kb="$(df -Pk "$HOME" 2>/dev/null | awk 'NR==2 {print $4}')"
    if [[ "$free_kb" =~ ^[0-9]+$ ]] && (( free_kb < 10 * 1024 * 1024 )); then
      warn "only $((free_kb / 1024 / 1024)) GB free in $HOME; the packages, apps and agent CLIs need about 10 GB"
    fi
  fi
  case "$HOSTCLASS" in
    laptop-mac)
      if is_intel_mac; then
        info "Intel Mac: Homebrew has built no Intel bottles since September 2026, so the command-line tools come from pinned releases in ~/.local/bin and Homebrew installs the apps and fonts"
      fi
      if ! find_brew >/dev/null && ! id -Gn | tr ' ' '\n' | grep -qx admin; then
        warn "$(id -un) is not an administrator, so Homebrew cannot be installed: apps and fonts are skipped and the command-line tools come from pinned releases"
      fi
      ;;
    laptop-ubuntu)
      if [[ "$DRY_RUN" != "1" && "$(id -u)" -ne 0 ]] && ! sudo -n true 2>/dev/null; then
        info "apt, Tailscale and Orca need sudo: enter your password once"
        sudo -v || die "this account cannot use sudo; for a setup without root, run ./install.sh, press c and choose cluster"
      fi
      ;;
  esac
}

refresh_homebrew_env() {
  if load_homebrew_env; then
    info "Homebrew environment loaded: $(command -v brew)"
  else
    is_macos && warn "Homebrew environment unavailable in this shell"
  fi
  return 0
}

# ~/Workspace holds every repository on every host class (this checkout, coresearch,
# private repos); ~/.local/bin holds pinned tools and agent CLIs.
make_workspace() {
  run_or_echo mkdir -p "$WB_WORKSPACE_ROOT" "$HOME/.local/bin" "$HOME/.config"
  success "workspace: ${WB_WORKSPACE_ROOT/#$HOME/~}"
}

login_shell_zsh() {  # Ubuntu laptops log in to zsh like the Mac
  local zsh_path current
  zsh_path="$(command -v zsh || true)"
  [[ -n "$zsh_path" ]] || { warn "zsh not installed"; return 0; }
  current="$(getent passwd "$(id -un)" | cut -d: -f7)"
  [[ "$current" == "$zsh_path" ]] && { success "login shell: zsh"; return 0; }
  is_dry_run && { printf '[dry-run] sudo chsh -s %s %s\n' "$zsh_path" "$(id -un)"; return 0; }
  # Through sudo, which the setup already has: chsh on its own asks for the password again.
  if [[ "$(id -u)" -eq 0 ]]; then chsh -s "$zsh_path"; else sudo chsh -s "$zsh_path" "$(id -un)"; fi
}

orca_plugins_when_running() {  # start Orca once so its plugins and skills can be set up
  if is_macos && ! is_dry_run && ! pgrep -xq Orca; then
    open -ga Orca 2>/dev/null && sleep 15 || true
  fi
  "$ROOT_DIR/scripts/orca.sh" setup
}

run_chezmoi() {
  local data_json diff_file diff_lines max_lines status
  local -a init_args chezmoi_args
  data_json="{\"hostclass\":\"$HOSTCLASS\",\"site\":\"$SITE\",\"workspace_root\":\"$WB_WORKSPACE_ROOT\"}"
  refresh_homebrew_env || true
  if ! command -v chezmoi >/dev/null 2>&1; then
    if [[ "$DRY_RUN" == "1" ]]; then
      warn "chezmoi is not installed yet: the dotfile changes were NOT previewed; they are shown after the tools step runs for real"
      return 0
    fi
    error "chezmoi is not installed (see the packages step); the dotfiles were not applied"
    return 1
  fi
  if [[ "$DRY_RUN" == "1" ]]; then
    info "chezmoi dry-run (secret-shaped values redacted; external archive contents excluded; use just chezmoi-diff-full for externals)"
    diff_file="$(mktemp "${TMPDIR:-/tmp}/workstation-bootstrap-chezmoi-diff.XXXXXX")"
    chmod 600 "$diff_file"
    set +e
    chezmoi diff --source "$ROOT_DIR" --override-data "$data_json" --exclude externals,scripts | redact_stream > "$diff_file"
    status=${PIPESTATUS[0]}
    set -e
    if [[ "$status" -ne 0 ]]; then
      cat "$diff_file" >&2 || true
      rm -f "$diff_file"
      return "$status"
    fi
    if [[ ! -s "$diff_file" ]]; then
      rm -f "$diff_file"
      success "chezmoi diff is empty"
      return 0
    fi
    diff_lines="$(wc -l < "$diff_file" | tr -d ' ')"
    info "chezmoi diff has $diff_lines lines"
    max_lines="${WB_CHEZMOI_DIFF_MAX_LINES:-240}"
    if [[ "$max_lines" =~ ^[0-9]+$ ]] && (( max_lines > 0 && diff_lines > max_lines )); then
      sed -n "1,${max_lines}p" "$diff_file"
      warn "chezmoi diff truncated at $max_lines/$diff_lines lines; redacted full diff saved at $diff_file (mode 600)"
      warn "run 'just chezmoi-diff' for a full no-external diff or 'just chezmoi-diff-full' to include externals"
    else
      cat "$diff_file"
      rm -f "$diff_file"
    fi
    return 0
  fi
  # Real apply: remember the host class in ~/.config/chezmoi/chezmoi.toml, then apply.
  # --promptChoice is keyed by the prompt text in .chezmoi.toml.tmpl.
  local choices="Host class=$HOSTCLASS"
  [[ -n "$SITE" ]] && choices="$choices,Cluster site=$SITE"
  # Every other prompt takes its default, so the one-line setup never stops here
  # (WB_WORKSPACE_ROOT, default ~/Workspace, sets the workspace directory).
  init_args=(--source "$ROOT_DIR" --promptChoice "$choices" --promptDefaults)
  init_args+=(--promptString "Workspace root=$WB_WORKSPACE_ROOT")
  chezmoi init "${init_args[@]}" || { error "chezmoi init failed; nothing was applied"; return 1; }
  backup_before_apply || { error "backup failed; nothing was applied"; return 1; }
  chezmoi_args=(apply --source "$ROOT_DIR")
  if [[ "$ASSUME_YES" == "1" ]]; then
    chezmoi_args+=(--force)
  fi
  chezmoi "${chezmoi_args[@]}" && return 0
  # Usually a plugin or theme download that failed; the files already applied stay applied.
  warn "chezmoi apply did not finish; trying once more"
  sleep 3
  chezmoi "${chezmoi_args[@]}"
}

# Copy every existing file chezmoi is about to change into a private tarball first, so a
# first run on a machine with its own dotfiles (or --force) can always be undone.
backup_before_apply() {
  local status list dest n
  status="$(chezmoi status --source "$ROOT_DIR" --exclude scripts,externals)" || return 1
  list="$(printf '%s\n' "$status" | awk 'substr($0,2,1)=="M" {print substr($0,4)}' \
    | while IFS= read -r p; do if [[ -f "$HOME/$p" || -L "$HOME/$p" ]]; then printf '%s\n' "$p"; fi; done)"
  [[ -n "$list" ]] || { info "no existing files will change; nothing to back up"; return 0; }
  dest="$HOME/.local/state/workstation-bootstrap/backups/$(date -u +%Y%m%dT%H%M%SZ)-pre-apply"
  (umask 077; mkdir -p "$dest")
  printf '%s\n' "$list" | (cd "$HOME" && tar -cf "$dest/home.tar" -T -) || return 1
  chmod 600 "$dest/home.tar"
  n="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"
  success "backed up $n file(s) chezmoi will change: ${dest/#$HOME/~}/home.tar (restore: tar -xf it in ~)"
}

preflight

step "workspace" "just" make_workspace
step_failed "workspace" && die "cannot create $WB_WORKSPACE_ROOT, ~/.local/bin and ~/.config; fix the permissions, then rerun"
pkg_args=("$HOSTCLASS")
[[ "$UPGRADE" == "1" ]] && pkg_args+=(--upgrade)
step "packages" "just" "$ROOT_DIR/scripts/install-packages.sh" "${pkg_args[@]}"
refresh_homebrew_env
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac

# Clusters follow the pins (their CLIs do not update themselves); laptops install what is
# missing and let the CLIs update themselves (`just update` moves them to the pins).
agent_args=()
[[ "$UPGRADE" == "1" || "$HOSTCLASS" == "cluster" ]] && agent_args+=(--upgrade)
step "agent CLIs" "just agent-clis" "$ROOT_DIR/scripts/install-agent-clis.sh" ${agent_args[@]+"${agent_args[@]}"}

# Laptops unlock with 1Password: its SSH agent reaches GitHub (private layer, private repos)
# and its items fill the secrets file. The step guides the one-time app settings; without
# 1Password the private layer step offers a gh browser login.
if [[ "$LAPTOP" == "1" ]]; then
  step "1Password" "just op-status" "$ROOT_DIR/scripts/onepassword.sh" unlock
  use_1password_agent
fi

# Private layer (AlanSynn/terminal-private): fetched with GitHub auth on laptops; clusters get
# a copy pushed from a laptop (`just cluster HOST`) and hold no GitHub credential for it.
if [[ "$LAPTOP" == "1" ]]; then
  step "private layer" "just private" "$ROOT_DIR/scripts/private-layer.sh" pull
else
  step "private layer status" "just private-status" "$ROOT_DIR/scripts/private-layer.sh" status
fi

# Secrets: move plaintext exports out of ~/.zshenv before the managed .zshenv replaces it,
# then fill the rest from 1Password. Clusters receive the file from a laptop.
if [[ "$LAPTOP" == "0" ]]; then
  step "secrets status" "just secrets-status" "$ROOT_DIR/scripts/secrets.sh" status
elif [[ "$DRY_RUN" == "1" ]]; then
  step "secrets preview" "just secrets-status" "$ROOT_DIR/scripts/secrets.sh" setup --dry-run
else
  step "secrets" "just secrets-migrate, then just" "$ROOT_DIR/scripts/secrets.sh" setup
fi

if [[ "$LAPTOP" == "1" ]]; then
  step "Tailscale" "just tailscale" "$ROOT_DIR/scripts/tailscale.sh" up
  # Installed (and its captured settings seeded) before Orca's first start.
  step "Orca app" "just orca-install" "$ROOT_DIR/scripts/orca.sh" install
fi

# `--upgrade` (`just update`) and every cluster run (clusters follow the repo) first
# fast-forward coresearch and the private skill repos; a clean checkout only.
if [[ "$UPGRADE" == "1" || "$HOSTCLASS" == "cluster" ]]; then
  step "agent repos" "just update" "$ROOT_DIR/scripts/agent-layer.sh" --update --hostclass "$HOSTCLASS" --workspace "$WB_WORKSPACE_ROOT"
fi

# Dotfiles; chezmoi also runs the scripts in home/.chezmoiscripts (macOS preferences, agent
# layer, LaunchAgent) when their inputs changed, so a new coresearch HEAD reinstalls it.
# A failed secrets migration may leave exports in ~/.zshenv, which the managed one replaces.
if step_failed "secrets"; then
  skip_step "chezmoi dotfiles" "just secrets-migrate, then just" "the secrets step failed, and the managed ~/.zshenv would replace one that may still export keys"
else
  step "chezmoi dotfiles" "just" run_chezmoi
fi

if [[ "$LAPTOP" == "1" ]]; then
  step "Orca plugins and skills" "just orca" orca_plugins_when_running
fi
[[ "$HOSTCLASS" == "laptop-ubuntu" ]] && step "login shell" "chsh -s \"\$(command -v zsh)\"" login_shell_zsh

step "doctor" "just doctor" "$ROOT_DIR/scripts/doctor.sh" "$HOSTCLASS"
[[ "$DRY_RUN" == "1" ]] || "$ROOT_DIR/scripts/next-steps.sh" "$HOSTCLASS"
if [[ ${#UNFINISHED[@]} -gt 0 ]]; then
  printf '\n'
  if [[ "$DRY_RUN" == "1" ]]; then
    error "${#UNFINISHED[@]} step(s) failed in this preview:"
  else
    error "${#UNFINISHED[@]} step(s) did not finish; the rest of the setup is in place:"
  fi
  for u in "${UNFINISHED[@]}"; do error "  ${u%%|*}: fix what its messages above say, then run: ${u#*|}"; done
  error "rerunning 'just' (or the one-line command) is always safe: finished steps only check and move on"
  exit 1
fi
success "bootstrap flow complete"

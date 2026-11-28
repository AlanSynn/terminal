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

run_step() {
  local name="$1"; shift
  local status started elapsed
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
    error "step $STEP_INDEX failed: $name (${elapsed}s, status=$status)"
  fi
  return "$status"
}

# Desktop extras (Tailscale, Orca, the login shell) must not keep the rest of the setup from
# running: a failure is reported, the run goes on, and the summary at the end lists it.
FAILED_EXTRAS=()
extra_step() {  # name rerun-command command...
  local name="$1" rerun="$2"; shift 2
  run_step "$name" "$@" || FAILED_EXTRAS+=("$name (rerun: $rerun)")
  return 0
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
  is_dry_run && { printf '[dry-run] chsh -s %s\n' "$zsh_path"; return 0; }
  chsh -s "$zsh_path" || warn "could not change the login shell; run: chsh -s $zsh_path"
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
    else
      warn "chezmoi is not installed yet; rerun after base tools install"
    fi
    return 0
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
  chezmoi init "${init_args[@]}"
  backup_before_apply || { error "backup failed; nothing was applied"; return 1; }
  chezmoi_args=(apply --source "$ROOT_DIR")
  if [[ "$ASSUME_YES" == "1" ]]; then
    chezmoi_args+=(--force)
  fi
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

run_step "workspace" make_workspace
pkg_args=("$HOSTCLASS")
[[ "$UPGRADE" == "1" ]] && pkg_args+=(--upgrade)
run_step "packages" "$ROOT_DIR/scripts/install-packages.sh" "${pkg_args[@]}"
refresh_homebrew_env
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac

# Clusters follow the pins (their CLIs do not update themselves); laptops install what is
# missing and let the CLIs update themselves (`just update` moves them to the pins).
agent_args=()
[[ "$UPGRADE" == "1" || "$HOSTCLASS" == "cluster" ]] && agent_args+=(--upgrade)
run_step "agent CLIs" "$ROOT_DIR/scripts/install-agent-clis.sh" ${agent_args[@]+"${agent_args[@]}"}

# Laptops unlock with 1Password: its SSH agent reaches GitHub (private layer, private repos)
# and its items fill the secrets file. The step guides the one-time app settings and never
# fails the run; without 1Password the private layer step offers a gh browser login.
if [[ "$LAPTOP" == "1" ]]; then
  run_step "1Password" "$ROOT_DIR/scripts/onepassword.sh" unlock
  use_1password_agent
fi

# Private layer (AlanSynn/terminal-private): fetched with GitHub auth on laptops; clusters get
# a copy pushed from a laptop (`just cluster HOST`) and hold no GitHub credential for it.
if [[ "$LAPTOP" == "1" ]]; then
  run_step "private layer" "$ROOT_DIR/scripts/private-layer.sh" pull
else
  run_step "private layer status" "$ROOT_DIR/scripts/private-layer.sh" status
fi

# Secrets: move plaintext exports out of ~/.zshenv before the managed .zshenv replaces it,
# then fill the rest from 1Password. Clusters receive the file from a laptop.
if [[ "$LAPTOP" == "0" ]]; then
  run_step "secrets status" "$ROOT_DIR/scripts/secrets.sh" status
elif [[ "$DRY_RUN" == "1" ]]; then
  run_step "secrets preview" "$ROOT_DIR/scripts/secrets.sh" setup --dry-run
else
  run_step "secrets" "$ROOT_DIR/scripts/secrets.sh" setup
fi

if [[ "$LAPTOP" == "1" ]]; then
  extra_step "Tailscale" "just tailscale" "$ROOT_DIR/scripts/tailscale.sh" up
  # Installed (and its captured settings seeded) before Orca's first start.
  extra_step "Orca app" "just orca-install" "$ROOT_DIR/scripts/orca.sh" install
fi

# `--upgrade` (`just update`) and every cluster run (clusters follow the repo) first
# fast-forward coresearch and the private skill repos; a clean checkout only.
if [[ "$UPGRADE" == "1" || "$HOSTCLASS" == "cluster" ]]; then
  run_step "agent repos" "$ROOT_DIR/scripts/agent-layer.sh" --update --hostclass "$HOSTCLASS" --workspace "$WB_WORKSPACE_ROOT"
fi

# Dotfiles; chezmoi also runs the scripts in home/.chezmoiscripts (macOS preferences, agent
# layer, LaunchAgent) when their inputs changed, so a new coresearch HEAD reinstalls it.
run_step "chezmoi dotfiles" run_chezmoi

if [[ "$LAPTOP" == "1" ]]; then
  extra_step "Orca plugins and skills" "just orca" orca_plugins_when_running
fi
[[ "$HOSTCLASS" == "laptop-ubuntu" ]] && extra_step "login shell" "chsh -s \"\$(command -v zsh)\"" login_shell_zsh

run_step "doctor" "$ROOT_DIR/scripts/doctor.sh" "$HOSTCLASS"
[[ "$DRY_RUN" == "1" ]] || "$ROOT_DIR/scripts/next-steps.sh" "$HOSTCLASS"
if [[ ${#FAILED_EXTRAS[@]} -gt 0 ]]; then
  for f in "${FAILED_EXTRAS[@]}"; do error "not finished: $f"; done
  die "bootstrap finished, except ${#FAILED_EXTRAS[@]} step(s) above"
fi
success "bootstrap flow complete"

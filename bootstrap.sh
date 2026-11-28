#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROFILE="personal"
HOSTCLASS=""
TIER="minimal"
DRY_RUN=0
ASSUME_YES=0

usage() {
  cat <<USAGE
Usage: ./bootstrap.sh [--hostclass laptop-mac|laptop-ubuntu|cluster] [--tier minimal|cli|full|ci]
                      [--profile personal|work|minimal|ci] [--dry-run] [--yes]

Bootstraps a laptop (macOS, Ubuntu) or a rootless cluster account from this repository.
The host class is detected when omitted; clusters never use sudo or Homebrew.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile) PROFILE="${2:?missing profile}"; shift 2 ;;
    --hostclass) HOSTCLASS="${2:?missing host class}"; shift 2 ;;
    --tier) TIER="${2:?missing tier}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --yes|-y) ASSUME_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
  esac
done


case "$PROFILE" in
  personal|work|minimal|ci) ;;
  *) echo "Unsupported profile: $PROFILE" >&2; exit 2 ;;
esac
case "$TIER" in
  minimal|cli|full|ci) ;;
  *) echo "Unsupported tier: $TIER" >&2; exit 2 ;;
esac

export BOOTSTRAP_PROFILE="$PROFILE"
export BOOTSTRAP_TIER="$TIER"
export BOOTSTRAP_DRY_RUN="$DRY_RUN"
export BOOTSTRAP_ASSUME_YES="$ASSUME_YES"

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
    # apt/Linuxbrew paths run only on a positively identified Ubuntu.
    is_linux && [[ "$(linux_id)" == "ubuntu" ]] \
      || die "host class laptop-ubuntu needs Ubuntu (found: $(detect_os)/$(linux_id 2>/dev/null || true)); use --hostclass cluster for a rootless account" ;;
  cluster)
    is_linux || die "host class cluster is for Linux accounts" ;;
  *) die "unsupported host class: $HOSTCLASS" ;;
esac
SITE=""
[[ "$HOSTCLASS" == "cluster" ]] && SITE="${WB_SITE:-$(detect_site)}"
export BOOTSTRAP_HOSTCLASS="$HOSTCLASS" WB_HOSTCLASS="$HOSTCLASS"

info "hostclass=$HOSTCLASS${SITE:+ site=$SITE} profile=$PROFILE tier=$TIER dry_run=$DRY_RUN os=$(detect_os) arch=$(detect_arch)"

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

refresh_homebrew_env() {
  if load_homebrew_env; then
    info "Homebrew environment loaded: $(command -v brew)"
  else
    warn "Homebrew environment unavailable in this shell"
  fi
}

run_chezmoi() {
  local data_json diff_file diff_lines max_lines status
  local -a init_args chezmoi_args
  data_json="{\"profile\":\"$PROFILE\",\"hostclass\":\"$HOSTCLASS\",\"site\":\"$SITE\"}"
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
  # (WB_WORKSPACE_ROOT overrides the workspace directory).
  init_args=(--source "$ROOT_DIR" --promptChoice "$choices" --promptDefaults)
  [[ -n "${WB_WORKSPACE_ROOT:-}" ]] && init_args+=(--promptString "Workspace root=$WB_WORKSPACE_ROOT")
  chezmoi init "${init_args[@]}"
  backup_before_apply
  chezmoi_args=(apply --source "$ROOT_DIR")
  if [[ "$ASSUME_YES" == "1" ]]; then
    chezmoi_args+=(--force)
  fi
  chezmoi "${chezmoi_args[@]}"
}

# Copy every existing file chezmoi is about to change into a private tarball first, so a
# first run on a machine with its own dotfiles (or --force) can always be undone.
backup_before_apply() {
  local list dest n
  list="$(chezmoi status --source "$ROOT_DIR" --exclude scripts,externals 2>/dev/null \
    | awk 'substr($0,2,1)=="M" {print substr($0,4)}' \
    | while IFS= read -r p; do [[ -f "$HOME/$p" || -L "$HOME/$p" ]] && printf '%s\n' "$p"; done || true)"
  [[ -n "$list" ]] || { info "no existing files will change; nothing to back up"; return 0; }
  dest="$HOME/.local/state/workstation-bootstrap/backups/$(date -u +%Y%m%dT%H%M%SZ)-pre-apply"
  (umask 077; mkdir -p "$dest")
  printf '%s\n' "$list" | (cd "$HOME" && tar -cf "$dest/home.tar" -T -)
  chmod 600 "$dest/home.tar"
  n="$(printf '%s\n' "$list" | wc -l | tr -d ' ')"
  success "backed up $n file(s) chezmoi will change: ${dest/#$HOME/~}/home.tar (restore: tar -xf it in ~)"
}

run_step "doctor" "$ROOT_DIR/scripts/doctor.sh"
if [[ "$HOSTCLASS" == "cluster" ]]; then
  # Rootless: pinned, checksum-verified binaries into ~/.local/bin; no sudo, no Homebrew.
  run_step "install userland tools" "$ROOT_DIR/scripts/install-userland.sh"
  case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
else
  run_step "install system packages" "$ROOT_DIR/scripts/install-system-packages.sh" "--tier" "$TIER"
  run_step "install homebrew/linuxbrew" "$ROOT_DIR/scripts/install-homebrew.sh"
  refresh_homebrew_env || true
  run_step "install package manifests" "$ROOT_DIR/scripts/install-packages.sh" "--tier" "$TIER"
  refresh_homebrew_env || true

  if [[ "$TIER" == "cli" || "$TIER" == "full" || "$TIER" == "ci" ]]; then
    run_step "install language tools" "$ROOT_DIR/scripts/install-language-tools.sh" "--tier" "$TIER"
  fi

  if [[ "$TIER" == "full" ]]; then
    run_step "install VS Code extensions" "$ROOT_DIR/scripts/install-vscode-extensions.sh"
  fi
fi

if [[ "$TIER" == "cli" || "$TIER" == "full" ]]; then
  run_step "install agent CLIs" "$ROOT_DIR/scripts/install-agent-clis.sh" --hostclass "$HOSTCLASS"
fi

# Laptops unlock with 1Password: its SSH agent reaches GitHub (private layer, private repos)
# and its items fill the secrets file. The step guides the one-time app settings and never
# fails the run; without 1Password the private layer step offers a gh browser login.
if [[ "$HOSTCLASS" != "cluster" ]]; then
  run_step "1Password" "$ROOT_DIR/scripts/onepassword.sh" unlock
  use_1password_agent
fi

# Private layer (AlanSynn/terminal-private): fetched with GitHub auth on laptops; clusters get
# a copy pushed from a laptop (`just cluster HOST`) and hold no GitHub credential for it.
if [[ "$HOSTCLASS" == "cluster" ]]; then
  run_step "private layer status" "$ROOT_DIR/scripts/private-layer.sh" status
else
  run_step "private layer" "$ROOT_DIR/scripts/private-layer.sh" pull
fi

# Secrets: move plaintext exports out of ~/.zshenv before the managed .zshenv replaces it,
# then fill the rest from 1Password. Clusters receive the file from a laptop.
if [[ "$HOSTCLASS" == "cluster" ]]; then
  run_step "secrets status" "$ROOT_DIR/scripts/secrets.sh" status
elif [[ "$DRY_RUN" == "1" ]]; then
  run_step "secrets preview" "$ROOT_DIR/scripts/secrets.sh" setup --dry-run
else
  run_step "secrets" "$ROOT_DIR/scripts/secrets.sh" setup
fi

run_step "chezmoi dotfiles" run_chezmoi

if is_macos && [[ "$TIER" == "full" ]]; then
  run_step "macOS defaults" "$ROOT_DIR/scripts/setup-macos-defaults.sh"
elif is_linux; then
  run_step "Linux defaults" "$ROOT_DIR/scripts/setup-linux-defaults.sh"
fi

run_step "verify" "$ROOT_DIR/scripts/verify-new-machine.sh" "--tier" "$TIER"
success "bootstrap flow complete"
[[ "$DRY_RUN" == "1" ]] || "$ROOT_DIR/scripts/next-steps.sh" "$HOSTCLASS"

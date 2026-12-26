#!/usr/bin/env bash
# Agent layer reconciliation: coresearch instructions + skills for Claude Code, Codex, pi,
# opencode and Antigravity (agy), plus skills from private repos listed in the private layer
# (~/.config/terminal-private/data.json, see scripts/lib/private.sh). Safe to re-run
# (`just agents`); chezmoi runs it after `chezmoi apply` whenever coresearch, the private
# repos or the private layer change.
#
#   scripts/agent-layer.sh [--dry-run] [--workspace DIR] [--hostclass CLASS]
#   scripts/agent-layer.sh --update     fast-forward coresearch and the cloned private repos
#
# - Clones coresearch (public) into the workspace root when missing. It is pulled only by
#   --update (`just update`, and every cluster run), and only a clean checkout on a branch
#   that can fast-forward; chezmoi then reinstalls the agent layer from the new HEAD.
# - Clones each private repo on the host classes its entry names, only when GitHub access
#   already works; otherwise says how to finish later. Building a repo's own CLI stays with
#   that repo (the entry's install_hint) and is reported, not run.
# - Runs `coresearch.py host install` without --replace with a Python >= 3.10 (system
#   python3, else `uv run --python 3.12`), then `host check`.
# Exit status is 0 unless coresearch cannot be cloned or reports an error; missing optional
# pieces (private repos, logins) are reported as WARN so a fresh machine can finish them later.
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"
use_1password_agent

DRY_RUN="${BOOTSTRAP_DRY_RUN:-0}"
UPDATE=0
WORKSPACE="${WB_WORKSPACE_ROOT:-}"
HOSTCLASS="${WB_HOSTCLASS:-}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --update) UPDATE=1; shift ;;
    --workspace) WORKSPACE="${2:?}"; shift 2 ;;
    --hostclass) HOSTCLASS="${2:?}"; shift 2 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done

if [[ -z "$WORKSPACE" ]] && command -v chezmoi >/dev/null 2>&1; then
  WORKSPACE="$(chezmoi execute-template '{{ (index . "workspace_root") | default "" }}' 2>/dev/null || true)"
fi
WORKSPACE="${WORKSPACE:-$HOME/Workspace}"
if [[ -z "$HOSTCLASS" ]]; then
  case "$(uname -s)" in
    Darwin) HOSTCLASS=laptop-mac ;;
    *) if command -v sbatch >/dev/null 2>&1 || [[ -d /opt/slurm ]]; then HOSTCLASS=cluster; else HOSTCLASS=laptop-ubuntu; fi ;;
  esac
fi

run() {
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run] '; printf '%q ' "$@"; printf '\n'
  else
    "$@"
  fi
}

core="$WORKSPACE/coresearch"

# A checkout with local edits, on another branch or diverged is left alone with a warning:
# on laptops these are working repositories. Never prompts (non-interactive runs, clusters).
fast_forward() {  # dir label
  local dir="$1" label="$2" before after
  [[ -d "$dir/.git" ]] || return 0
  if [[ -n "$(git -C "$dir" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
    warn "$label has local changes; not updated (commit or stash them, then 'just update')"
    return 0
  fi
  before="$(git -C "$dir" rev-parse HEAD)"
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run] git -C %s pull --ff-only\n' "$dir"
    return 0
  fi
  if ! GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes}" \
      git -C "$dir" pull --ff-only --quiet 2>/dev/null; then
    warn "$label not updated (offline, no access, or not a fast-forward); still at ${before:0:7}"
    return 0
  fi
  after="$(git -C "$dir" rev-parse HEAD)"
  if [[ "$before" == "$after" ]]; then info "$label up to date (${after:0:7})"
  else success "$label updated ${before:0:7} -> ${after:0:7}"; fi
}

if [[ "$UPDATE" == "1" ]]; then
  fast_forward "$core" coresearch
  while IFS=$'\037' read -r name _ dir _; do
    [[ -n "$name" && -n "$dir" ]] && fast_forward "$WORKSPACE/$dir" "$name"
  done < <(private_repos)
  exit 0
fi

info "agent layer: hostclass=$HOSTCLASS workspace=$WORKSPACE"

# coresearch is the core of the agent layer: a clone that fails after three tries fails the
# run, so chezmoi runs this script again on the next apply instead of recording it as done.
if [[ ! -d "$core/.git" ]]; then
  if [[ -n "$(ls -A "$core" 2>/dev/null)" ]]; then
    error "$core exists but is not a clone of coresearch; move it away, then rerun 'just agents'"
    exit 1
  fi
  info "cloning coresearch into $core"
  run mkdir -p "$WORKSPACE"
  for attempt in 1 2 3; do
    run git clone --quiet https://github.com/AlanSynn/coresearch.git "$core" && break
    [[ "$attempt" == 3 ]] && { error "coresearch clone failed three times; rerun 'just agents' when the network works"; exit 1; }
    sleep $((attempt * 5))
  done
fi

# Private repos: names and URLs come from the private layer, never from this public repo.
if [[ ! -f "$WB_PRIVATE_DIR/data.json" ]]; then
  info "no private layer: private repos and their skills skipped (run 'just private' after GitHub login)"
fi
while IFS=$'\037' read -r name url dir clone_on cmd hint; do
  [[ -n "$name" && -n "$url" && -n "$dir" ]] || continue
  dest="$WORKSPACE/$dir"
  if [[ ! -d "$dest/.git" ]]; then
    if [[ ",$clone_on," != *",$HOSTCLASS,"* ]]; then
      info "$name not cloned on this $HOSTCLASS host: its skills stay unlinked (clone it into $dest to add them)"
    elif github_access; then
      info "cloning $name (private) into $dest"
      if [[ "$DRY_RUN" == "1" ]]; then
        printf '[dry-run] clone %s into %s\n' "$name" "$dest"
      else
        clone_github "$url" "$dest" || warn "$name clone failed; its skills stay unlinked until it is cloned"
      fi
    else
      warn "$name (private) not cloned: run 'gh auth login' (or load the GitHub SSH key), then 'just agents'"
    fi
  fi
  if [[ -n "$cmd" && "$HOSTCLASS" != "cluster" && -d "$dest" ]] && ! command -v "$cmd" >/dev/null 2>&1; then
    warn "$cmd CLI not installed: in $dest, ${hint:-see its README}"
  fi
done < <(private_repos)

python_for_coresearch() {
  local py
  for py in python3 python3.14 python3.13 python3.12 python3.11 python3.10; do
    if command -v "$py" >/dev/null 2>&1 \
      && "$py" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      printf '%s\n' "$py"
      return 0
    fi
  done
  return 1
}

if py="$(python_for_coresearch)"; then
  pycmd=("$py")
elif command -v uv >/dev/null 2>&1; then
  pycmd=(uv run --no-project --python 3.12 python)
else
  warn "coresearch needs Python >= 3.10 (or uv to fetch one); skipping host install"
  exit 0
fi

if [[ ! -f "$core/scripts/coresearch.py" ]]; then
  if [[ "$DRY_RUN" == "1" ]]; then
    info "would run: coresearch.py host install (after the clone above)"
  else
    warn "coresearch checkout incomplete at $core; skipping host install"
  fi
  exit 0
fi

rc=0
if [[ "$DRY_RUN" == "1" ]]; then
  "${pycmd[@]}" "$core/scripts/coresearch.py" host install --dry-run || rc=$?
else
  "${pycmd[@]}" "$core/scripts/coresearch.py" host install || rc=$?
fi
case "$rc" in
  0) success "coresearch host install complete" ;;
  2) warn "coresearch kept files it did not generate (hand edits); review 'coresearch.py host check' and use --replace once if intended" ;;
  *) error "coresearch host install failed (status $rc)"; exit "$rc" ;;
esac
if [[ "$DRY_RUN" != "1" ]]; then
  "${pycmd[@]}" "$core/scripts/coresearch.py" host check || warn "coresearch host check reports differences"
fi
exit 0

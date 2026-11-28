#!/usr/bin/env bash
# Install missing agent CLIs (Claude Code, Codex, opencode, pi) with the vendors' rootless
# installers listed in packages/agent-clis.txt. Never upgrades an existing command.
#   scripts/install-agent-clis.sh [--hostclass CLASS] [--dry-run]
# On clusters the pinned cluster-version is installed (shared NFS homes should not
# self-update under running sessions); on laptops the latest release.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"

HOSTCLASS="${WB_HOSTCLASS:-}"
DRY_RUN="${BOOTSTRAP_DRY_RUN:-0}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --hostclass) HOSTCLASS="${2:?}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done
manifest="$ROOT_DIR/packages/agent-clis.txt"
export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"

while read -r name cmd url style cver; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  if command -v "$cmd" >/dev/null 2>&1; then
    success "$name present: $(command -v "$cmd")"
    continue
  fi
  version=""
  [[ "$HOSTCLASS" == "cluster" && "$cver" != "-" ]] && version="$cver"
  shell=bash; [[ "$name" == "codex" || "$name" == "pi" ]] && shell=sh
  envs=(); args=()
  if [[ -n "$version" ]]; then
    case "$style" in
      arg) args=("$version") ;;
      env:*) envs=("${style#env:}=$version") ;;
      flag:*) args=("${style#flag:}" "$version") ;;
    esac
  fi
  [[ "$name" == "opencode" ]] && args+=(--no-modify-path)
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run] curl -fsSL %q | env %s %s -s -- %s\n' "$url" "${envs[*]:-}" "$shell" "${args[*]:-}"
    continue
  fi
  if [[ "$name" == "pi" && ! -t 0 ]]; then
    warn "pi installer may prompt (Node.js setup); run it from a terminal: curl -fsSL $url | sh"
    continue
  fi
  info "installing $name${version:+ $version} with $url"
  if ! curl -fsSL "$url" | env ${envs[@]+"${envs[@]}"} "$shell" -s -- ${args[@]+"${args[@]}"}; then
    warn "$name installer failed; rerun scripts/install-agent-clis.sh later"
  fi
done < "$manifest"

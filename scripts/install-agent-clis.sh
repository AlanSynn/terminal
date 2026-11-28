#!/usr/bin/env bash
# Agent CLIs (Claude Code, Codex, opencode, pi) through their vendors' rootless installers,
# at the versions pinned in packages/versions.json (pi's installer takes no version).
#
#   scripts/install-agent-clis.sh [--upgrade] [--dry-run]
#
# Installs a missing CLI. --upgrade also reinstalls one older than its pin (never
# downgrades: laptops let the CLIs update themselves; clusters turn that off and use
# --upgrade so a shared home follows the pins).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"

DRY_RUN="${BOOTSTRAP_DRY_RUN:-0}" UPGRADE=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --upgrade) UPGRADE=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done
export PATH="$HOME/.local/bin:$HOME/.opencode/bin:$PATH"

# name command installer style version, one line per agent (style: arg | env:NAME | flag:--opt | none)
agents="$(python3 - "$ROOT_DIR/packages/versions.json" <<'PY'
import json, sys
for name, e in json.load(open(sys.argv[1]))["agents"].items():
    print(name, e["command"], e["installer"], e["style"], e.get("version") or "-")
PY
)"

older_than() {  # installed pinned: true when installed < pinned
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" == "$1" ]]
}

while read -r name cmd url style version; do
  installed=""
  if command -v "$cmd" >/dev/null 2>&1; then
    installed="$("$cmd" --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)"
    if [[ "$UPGRADE" != "1" || "$version" == "-" || -z "$installed" ]] || ! older_than "$installed" "$version"; then
      success "$name ${installed:-present}: $(command -v "$cmd")"
      continue
    fi
    info "$name $installed is older than the pinned $version"
  fi
  shell="bash"; [[ "$name" == "codex" || "$name" == "pi" ]] && shell="sh"
  envs=(); args=()
  if [[ "$version" != "-" ]]; then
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
    warn "pi's installer may ask to set up Node.js; run it from a terminal: curl -fsSL $url | sh"
    continue
  fi
  shown=""; [[ "$version" == "-" ]] || shown=" $version"
  info "installing $name$shown with $url"
  if ! curl -fsSL "$url" | env ${envs[@]+"${envs[@]}"} "$shell" -s -- ${args[@]+"${args[@]}"}; then
    warn "$name installer failed; rerun 'just agent-clis' later"
  fi
done <<< "$agents"

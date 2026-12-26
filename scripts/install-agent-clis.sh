#!/usr/bin/env bash
# Agent CLIs (Claude Code, Codex, opencode, pi, Antigravity's agy) at the versions pinned in
# packages/versions.json: through their vendors' rootless installers, or (agy) as a pinned,
# verified release binary. pi's installer takes no version.
#
#   scripts/install-agent-clis.sh [--upgrade] [--dry-run]
#
# Installs a missing CLI. --upgrade also reinstalls one older than its pin (never
# downgrades: laptops let the CLIs update themselves; clusters turn that off and use
# --upgrade so a shared home follows the pins). A failed installer is retried once; the
# script then goes on with the others and exits 1 naming what is still missing.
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

# name command installer style version, one line per agent
# (style: arg | env:NAME | flag:--opt | none | binary, the last from versions.py install-agent)
agents="$(python3 - "$ROOT_DIR/packages/versions.json" <<'PY'
import json, sys
for name, e in json.load(open(sys.argv[1]))["agents"].items():
    print(name, e["command"], e.get("installer") or "-", e["style"], e.get("version") or "-")
PY
)"

older_than() {  # installed pinned: true when installed < pinned
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n1)" == "$1" ]]
}

# Installers run in their own session, without the terminal: none can stop the setup with a
# question (pi's offers to start pi), and an interactive run does what the unattended tests did.
run_installer() {  # url shell args...
  local url="$1" shell="$2"; shift 2
  curl -fsSL --retry 4 --retry-delay 3 --connect-timeout 30 "$url" \
    | python3 -c 'import os, sys; os.setsid(); os.execvp(sys.argv[1], sys.argv[1:])' \
      env ${envs[@]+"${envs[@]}"} "$shell" -s -- "$@"
}

failed=()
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

  if [[ "$style" == "binary" ]]; then
    if [[ "$DRY_RUN" == "1" ]]; then
      python3 "$ROOT_DIR/scripts/versions.py" install-agent "$name" --dry-run
    elif ! python3 "$ROOT_DIR/scripts/versions.py" install-agent "$name"; then
      failed+=("$name")
    fi
    continue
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
  shown=""; [[ "$version" == "-" ]] || shown=" $version"
  info "installing $name$shown with $url"
  if ! run_installer "$url" "$shell" ${args[@]+"${args[@]}"}; then
    warn "$name installer failed; retrying once"
    sleep 5
    run_installer "$url" "$shell" ${args[@]+"${args[@]}"} || failed+=("$name")
  fi
done <<< "$agents"

if [[ ${#failed[@]} -gt 0 ]]; then
  error "not installed: ${failed[*]} (rerun 'just agent-clis'; the others are in place)"
  exit 1
fi

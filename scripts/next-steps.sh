#!/usr/bin/env bash
# Closing summary of a real setup run: what is in place and the few things only a person
# can do (logins). Reads state only; never prompts and never prints secret values.
#
#   scripts/next-steps.sh HOSTCLASS
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

HOSTCLASS="${1:-${WB_HOSTCLASS:-}}"
todo=()

printf '\nSetup summary\n-------------\n'
if [[ -f "$WB_PRIVATE_DIR/data.json" ]]; then
  info "private layer: present"
elif [[ "$HOSTCLASS" == "cluster" ]]; then
  todo+=("on your laptop: just cluster <ssh-alias-of-this-host>   (pushes secrets and private data, reruns setup)")
else
  todo+=("private layer: just op-github-key (or gh auth login), then just private && chezmoi apply")
fi
if [[ -s "$HOME/.config/secrets/env" ]]; then
  info "secrets: $(grep -Ec '^[[:space:]]*export[[:space:]]' "$HOME/.config/secrets/env") in ~/.config/secrets/env"
elif [[ "$HOSTCLASS" != "cluster" ]]; then
  todo+=("secrets: just secrets-pull (after 1Password is ready)")
fi
if [[ -d "${WB_WORKSPACE_ROOT:-$HOME/Workspace}/coresearch/.git" ]]; then
  info "coresearch: cloned"
else
  todo+=("coresearch: just agents   (clones it and installs the agent instructions and skills)")
fi

if [[ "$HOSTCLASS" != "cluster" ]]; then
  ts_state="$("$ROOT_DIR/scripts/tailscale.sh" status 2>/dev/null | head -n1 || true)"
  case "$ts_state" in
    *Running*) info "${ts_state#\[INFO\] }" ;;
    *) todo+=("Tailscale: just tailscale   (logs in through GitHub; joins your tailnet)") ;;
  esac
  if [[ -d /Applications/Orca.app || -d "$HOME/Applications/Orca.app" ]] || command -v orca-ide >/dev/null 2>&1; then
    info "Orca: installed"
  else
    todo+=("Orca: just orca-install, then just orca")
  fi
fi
[[ "$HOSTCLASS" == "laptop-mac" ]] && todo+=("optional: just apps   (the rest of the source Mac's apps, App Store, VS Code extensions)")

need_login=()
command -v claude >/dev/null 2>&1 && ! grep -q '"oauthAccount"' "$HOME/.claude.json" 2>/dev/null && need_login+=("claude (run claude, then /login)")
command -v codex >/dev/null 2>&1 && [[ ! -f "$HOME/.codex/auth.json" ]] && need_login+=("codex login")
command -v pi >/dev/null 2>&1 && ! grep -q '"' "$HOME/.pi/agent/auth.json" 2>/dev/null && need_login+=("pi (run pi, then /login)")  # {} before a login
command -v agy >/dev/null 2>&1 && [[ ! -d "$HOME/.gemini/antigravity-cli/conversations" ]] && need_login+=("agy (run agy and sign in with Google)")
[[ ${#need_login[@]} -gt 0 ]] && todo+=("agent logins: $(IFS=';'; echo "${need_login[*]}" | sed 's/;/; /g')")

if [[ "$HOSTCLASS" == "cluster" ]]; then
  todo+=("open a new shell (or: exec bash -l) to load the new environment")
else
  todo+=("open a new terminal (or: exec zsh -l) to load the new environment")
fi

printf '\nLeft for you:\n'
for item in "${todo[@]}"; do printf '  - %s\n' "$item"; done
printf '\nRerun the same one-line command any time: it updates this checkout and re-applies safely.\n'
exit 0

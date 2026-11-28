#!/usr/bin/env bash
# Manage the one unmanaged secrets file, ~/.config/secrets/env (mode 0600), which
# ~/.config/shell/env.sh sources. chezmoi never renders secrets, so `chezmoi apply` works
# without 1Password; this script moves values in and out. It never prints a value.
#
#   scripts/secrets.sh status            names, modes and plaintext leftovers (no values)
#   scripts/secrets.sh migrate [--dry-run]
#       copy plaintext `export NAME=...` secret lines from ~/.zshenv into the secrets file,
#       and replace the literal Z.AI key in ~/.pi/agent/mcp.json with ${Z_AI_API_KEY}
#       (backups go to ~/.local/state/workstation-bootstrap/backups, mode 0600)
#   scripts/secrets.sh pull [--dry-run]  fill the file from 1Password references (lines
#       NAME=op://vault/item/field) in the private layer's secrets.refs
#       (~/.config/terminal-private, written by `just op-store-secrets`), else ~/.config/secrets/refs
#   scripts/secrets.sh push HOST         copy the file to HOST over ssh (umask 077)
#   scripts/secrets.sh setup [--dry-run] what the installer runs on laptops: migrate, then pull
#       when 1Password references and an op session are available; never fatal
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

SECRETS_DIR="${WB_SECRETS_DIR:-$HOME/.config/secrets}"
SECRETS_FILE="$SECRETS_DIR/env"
REFS_FILE="${WB_SECRETS_REFS:-}"
if [[ -z "$REFS_FILE" ]]; then
  REFS_FILE="$SECRETS_DIR/refs"
  [[ -f "$HOME/.config/terminal-private/secrets.refs" ]] && REFS_FILE="$HOME/.config/terminal-private/secrets.refs"
fi
BACKUP_DIR="$HOME/.local/state/workstation-bootstrap/backups/$(date -u +%Y%m%dT%H%M%SZ)"
SECRET_NAME_RE='^[[:space:]]*export[[:space:]]+([A-Za-z_][A-Za-z0-9_]*(KEY|TOKEN|SECRET|PASSWORD|PASS)[A-Za-z0-9_]*)='

# GNU stat first: on Linux `stat -f` means file-system status and prints something else.
file_mode() { if stat -c '%a' "$1" >/dev/null 2>&1; then stat -c '%a' "$1"; else stat -f '%Lp' "$1" 2>/dev/null; fi; }

ensure_store() {
  umask 077
  mkdir -p "$SECRETS_DIR"
  chmod 700 "$SECRETS_DIR"
  [[ -f "$SECRETS_FILE" ]] || : > "$SECRETS_FILE"
  chmod 600 "$SECRETS_FILE"
}

names_in() { grep -Eo "$SECRET_NAME_RE" "$1" 2>/dev/null | sed -E "s/$SECRET_NAME_RE/\\1/" || true; }

has_name() { grep -Eq "^[[:space:]]*export[[:space:]]+$2=" "$1" 2>/dev/null; }

cmd_status() {
  if [[ -f "$SECRETS_FILE" ]]; then
    info "secrets file: $SECRETS_FILE (mode $(file_mode "$SECRETS_FILE"))"
    local n; for n in $(names_in "$SECRETS_FILE"); do printf '  %s\n' "$n"; done
    [[ "$(file_mode "$SECRETS_FILE")" == "600" ]] || warn "secrets file should be mode 600"
  else
    warn "no secrets file at $SECRETS_FILE"
  fi
  local f leftovers=0
  for f in "$HOME/.zshenv" "$HOME/.zshrc" "$HOME/.zprofile" "$HOME/.bashrc" "$HOME/.profile" "$HOME/.bash_profile"; do
    [[ -f "$f" ]] || continue
    local found; found="$(names_in "$f")"
    if [[ -n "$found" ]]; then
      leftovers=1
      warn "plaintext secret export(s) in ${f/#$HOME/~}: $(echo "$found" | tr '\n' ' ')"
    fi
  done
  local mcp="$HOME/.pi/agent/mcp.json"
  if [[ -f "$mcp" ]] && grep -Eq '"(Z_AI_API_KEY|Authorization)"[[:space:]]*:[[:space:]]*"(Bearer )?[A-Za-z0-9]{16,}' "$mcp"; then
    leftovers=1
    warn "literal credential in ~/.pi/agent/mcp.json (run: scripts/secrets.sh migrate)"
  fi
  [[ "$leftovers" == "0" ]] && success "no plaintext secret leftovers in shell rc files or pi mcp.json"
  return 0
}

cmd_migrate() {
  local dry="${1:-}"
  local src="$HOME/.zshenv" moved=0
  if [[ -f "$src" ]]; then
    local names; names="$(names_in "$src")"
    if [[ -n "$names" ]]; then
      [[ "$dry" == "--dry-run" ]] || ensure_store
      local n
      for n in $names; do
        if [[ -f "$SECRETS_FILE" ]] && has_name "$SECRETS_FILE" "$n"; then
          info "$n already in the secrets file; leaving it"
          continue
        fi
        if [[ "$dry" == "--dry-run" ]]; then
          info "would copy $n from ~/.zshenv into $SECRETS_FILE"
        else
          grep -E "^[[:space:]]*export[[:space:]]+$n=" "$src" | tail -n 1 >> "$SECRETS_FILE"
          moved=1
          success "copied $n into $SECRETS_FILE"
        fi
      done
    fi
  fi
  # pi's zai provider reads ZAI_API_KEY; keep both names pointing at one value.
  if [[ "$dry" != "--dry-run" && -f "$SECRETS_FILE" ]] && has_name "$SECRETS_FILE" Z_AI_API_KEY \
     && ! has_name "$SECRETS_FILE" ZAI_API_KEY; then
    printf 'export ZAI_API_KEY="${Z_AI_API_KEY}"\n' >> "$SECRETS_FILE"
    moved=1
  fi

  local mcp="$HOME/.pi/agent/mcp.json"
  # Needs migration when any Z.AI key value is not already an env reference.
  if [[ -f "$mcp" ]] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if any(isinstance(s.get("env",{}).get("Z_AI_API_KEY"),str) and not s["env"]["Z_AI_API_KEY"].startswith("${") for s in d.get("mcpServers",{}).values()) else 1)' "$mcp" 2>/dev/null; then
    if [[ "$dry" == "--dry-run" ]]; then
      info "would replace the literal Z.AI key in ~/.pi/agent/mcp.json with \${Z_AI_API_KEY}"
    else
      umask 077; mkdir -p "$BACKUP_DIR"
      cp -p "$mcp" "$BACKUP_DIR/pi-mcp.json"; chmod 600 "$BACKUP_DIR/pi-mcp.json"
      python3 - "$mcp" <<'PY'
import json, sys
path = sys.argv[1]
doc = json.load(open(path))
key = None
for server in doc.get("mcpServers", {}).values():
    env = server.get("env") or {}
    if env.get("Z_AI_API_KEY") and not env["Z_AI_API_KEY"].startswith("${"):
        key = env["Z_AI_API_KEY"]
        env["Z_AI_API_KEY"] = "${Z_AI_API_KEY}"
if key:
    for server in doc.get("mcpServers", {}).values():
        for h, v in (server.get("headers") or {}).items():
            if isinstance(v, str) and key in v:
                server["headers"][h] = v.replace(key, "${Z_AI_API_KEY}")
text = json.dumps(doc, indent=2, ensure_ascii=False) + "\n"
if key and key in text:
    sys.exit("pi mcp.json still contains the key; not written")
open(path, "w").write(text)
PY
      chmod 600 "$mcp"
      success "pi mcp.json now reads \${Z_AI_API_KEY} (backup: $BACKUP_DIR/pi-mcp.json)"
    fi
  fi
  [[ "$moved" == "1" ]] && info "~/.zshenv itself is replaced by the managed one on the next chezmoi apply"
  return 0
}

cmd_pull() {
  local dry="${1:-}"
  [[ -f "$REFS_FILE" ]] || die "no 1Password references: run 'just private' (private layer secrets.refs) or 'just op-store-secrets' on a machine that has the keys"
  command -v op >/dev/null 2>&1 || die "1Password CLI (op) not installed"
  local tmp name ref
  [[ "$dry" == "--dry-run" ]] || ensure_store
  tmp="$(mktemp "$SECRETS_DIR/.env.XXXXXX" 2>/dev/null || mktemp)"
  chmod 600 "$tmp"
  while IFS='=' read -r name ref; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    if [[ "$dry" == "--dry-run" ]]; then
      info "would read $name from 1Password"
      continue
    fi
    local value
    value="$(op read --no-newline "$ref")" || { rm -f "$tmp"; die "op read failed for $name"; }
    printf 'export %s=%q\n' "$name" "$value" >> "$tmp"
  done < "$REFS_FILE"
  if [[ "$dry" == "--dry-run" ]]; then rm -f "$tmp"; return 0; fi
  # Keep secrets that have no 1Password reference (e.g. migrated from ~/.zshenv).
  if [[ -f "$SECRETS_FILE" ]]; then
    local line n
    while IFS= read -r line || [[ -n "$line" ]]; do
      n="$(printf '%s\n' "$line" | sed -nE 's/^[[:space:]]*export[[:space:]]+([A-Za-z_][A-Za-z0-9_]*)=.*/\1/p')"
      if [[ -n "$n" ]] && ! grep -q "^export $n=" "$tmp"; then printf '%s\n' "$line" >> "$tmp"; fi
    done < "$SECRETS_FILE"
  fi
  if grep -q '^export Z_AI_API_KEY=' "$tmp" && ! grep -q '^export ZAI_API_KEY=' "$tmp"; then
    printf 'export ZAI_API_KEY="${Z_AI_API_KEY}"\n' >> "$tmp"
  fi
  mv "$tmp" "$SECRETS_FILE"
  success "secrets file refreshed from 1Password: $(names_in "$SECRETS_FILE" | tr '\n' ' ')"
}

cmd_push() {
  local host="${1:-}"
  [[ -n "$host" ]] || die "usage: scripts/secrets.sh push HOST"
  [[ -s "$SECRETS_FILE" ]] || die "no secrets file to push at $SECRETS_FILE"
  ssh -o BatchMode=yes "$host" 'umask 077; mkdir -p ~/.config/secrets && chmod 700 ~/.config/secrets && cat > ~/.config/secrets/env.tmp && mv ~/.config/secrets/env.tmp ~/.config/secrets/env && chmod 600 ~/.config/secrets/env' < "$SECRETS_FILE"
  success "pushed $(names_in "$SECRETS_FILE" | wc -l | tr -d ' ') secret(s) to $host:~/.config/secrets/env"
}

cmd_setup() {
  local dry="${1:-}"
  cmd_migrate "$dry"
  if [[ ! -f "$REFS_FILE" ]]; then
    info "no 1Password references yet (private layer secrets.refs); secrets from 1Password skipped"
  elif ! command -v op >/dev/null 2>&1; then
    info "1Password CLI not installed; secrets from 1Password skipped (later: just secrets-pull)"
  elif [[ "$dry" == "--dry-run" ]]; then
    info "would fill $SECRETS_FILE from 1Password: $(cut -d= -f1 "$REFS_FILE" | grep -v '^#' | tr '\n' ' ')"
  elif with_timeout "${OP_WAIT:-60}" op vault list --format json >/dev/null 2>&1; then
    cmd_pull || warn "1Password pull failed; rerun 'just secrets-pull' later"
  else
    warn "1Password CLI gave no answer (app locked or CLI integration off); secrets from 1Password skipped (later: just secrets-pull)"
  fi
  [[ "$dry" == "--dry-run" ]] || cmd_status
  return 0
}

case "${1:-status}" in
  status) cmd_status ;;
  setup) shift; cmd_setup "${1:-}" ;;
  migrate) shift; cmd_migrate "${1:-}" ;;
  pull) shift; cmd_pull "${1:-}" ;;
  push) shift; cmd_push "${1:-}" ;;
  -h|--help) sed -n '2,18p' "$0" ;;
  *) die "unknown command: $1 (status|migrate|pull|push)" ;;
esac

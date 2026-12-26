#!/usr/bin/env bash
# Tailscale on laptops (and an Orca server): install, log in to your tailnet, check it.
# Clusters never run it (shared login nodes; reach them over ssh instead).
#
#   scripts/tailscale.sh up       install if needed (Ubuntu), start, log in, apply settings
#   scripts/tailscale.sh status   state, tailnet and this machine's tailnet name (no secrets)
#
# The private layer's data.json says which tailnet this is ("tailscale": {"tailnet": ...}).
# Login opens the browser for your identity provider (GitHub). With "authkey_ref" set to a
# 1Password reference (op://...), an auth key from 1Password logs in without the browser;
# the key only ever sits in a 0600 temp file passed as --auth-key=file:. Optional
# "set": ["--accept-routes=false", ...] are applied with `tailscale set`.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/os.sh
. "$ROOT_DIR/scripts/lib/os.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

private_field() {  # tailscale.<field> from the private layer, as JSON for lists
  [[ -f "$WB_PRIVATE_DIR/data.json" ]] || return 0
  python3 - "$WB_PRIVATE_DIR/data.json" "$1" <<'PY'
import json, sys
v = json.load(open(sys.argv[1])).get("tailscale", {}).get(sys.argv[2])
if isinstance(v, list): print("\n".join(v))
elif v: print(v)
PY
}

# On a Mac the command is the app's own binary (/usr/local/bin/tailscale wraps it). Without a
# terminal it opens the app's window and never returns, unless this says it is the command.
export TAILSCALE_BE_CLI=1
ts_bin() {
  local app=/Applications/Tailscale.app/Contents/MacOS/Tailscale
  if is_macos && [[ -x "$app" ]]; then printf '%s\n' "$app"; else command -v tailscale; fi
}
sudo_ts() { if is_linux && [[ "$(id -u)" -ne 0 ]]; then sudo tailscale "$@"; else "$(ts_bin)" "$@"; fi; }

# Sets ST (BackendState), TAILNET, MACHINE (its tailnet name) and IPS. Until macOS has allowed
# the app's system extension the command can wait forever, so it gets 15 seconds, and its
# output goes to a file because a process it leaves behind would keep a pipe open.
read_state() {
  local out
  out="$(mktemp)"
  with_timeout 15 "$(ts_bin)" status --json > "$out" 2>/dev/null || true
  { IFS= read -r ST; IFS= read -r TAILNET; IFS= read -r MACHINE; IFS= read -r IPS; } < <(python3 - "$out" <<'PY'
import json, sys
try: s = json.load(open(sys.argv[1]))
except ValueError: s = {}
me = s.get("Self") or {}
print(s.get("BackendState") or "NoState")
print((s.get("CurrentTailnet") or {}).get("Name", ""))
print(me.get("DNSName", "").rstrip("."))
print(" ".join(me.get("TailscaleIPs") or []))
PY
)
  rm -f "$out"
}

tty_ok() { { : </dev/tty; } 2>/dev/null; }

ensure_installed() {
  [[ -n "$(ts_bin)" ]] && return 0
  if is_macos; then
    warn "Tailscale is not installed (it comes with packages/Brewfile: brew install --cask tailscale-app)"
    return 1
  fi
  if is_dry_run; then
    printf '[dry-run] curl -fsSL https://tailscale.com/install.sh | sh   (official apt repository, sudo)\n'
    return 0
  fi
  info "installing Tailscale from its official apt repository (sudo)"
  curl -fsSL --retry 4 --connect-timeout 30 https://tailscale.com/install.sh | sh
}

ensure_running() {  # macOS: the app owns the daemon; first start asks to allow its VPN
  is_macos || return 0
  read_state
  [[ "$ST" != "NoState" ]] && return 0
  open -ga Tailscale 2>/dev/null || open -a Tailscale 2>/dev/null || true
  for _ in 1 2 3; do
    local end=$((SECONDS + 20))
    while [[ "$SECONDS" -lt "$end" ]]; do read_state; [[ "$ST" != "NoState" ]] && return 0; sleep 1; done
    tty_ok || break
    printf '\nTailscale is starting. If macOS asks, allow its VPN configuration (and the system\nextension in System Settings > General > Login Items & Extensions), then press Enter. [Enter/s=skip]: ' > /dev/tty
    local a; IFS= read -r a < /dev/tty || a=s
    [[ "$a" == s || "$a" == S ]] && break
  done
  return 1
}

login() {
  local ref key_file args=()
  is_linux && args+=(--operator="$(id -un)")
  ref="$(private_field authkey_ref)"
  if [[ -n "$ref" ]] && command -v op >/dev/null 2>&1; then
    key_file="$(mktemp)"; chmod 600 "$key_file"
    if with_timeout "${OP_WAIT:-30}" op read "$ref" > "$key_file" 2>/dev/null && [[ -s "$key_file" ]]; then
      info "logging in with the auth key from 1Password"
      sudo_ts up --auth-key="file:$key_file" ${args[@]+"${args[@]}"} || true
      rm -f "$key_file"
      return 0
    fi
    rm -f "$key_file"
    warn "could not read the Tailscale auth key from 1Password; falling back to the browser"
  fi
  tty_ok || { warn "Tailscale needs a login; run 'just tailscale' from a terminal"; return 1; }
  info "log in through the browser (your tailnet uses GitHub; 1Password can fill it)"
  sudo_ts up ${args[@]+"${args[@]}"} < /dev/tty
}

cmd_up() {
  ensure_installed || { error "Tailscale is not installed"; return 1; }
  is_dry_run && { info "would start Tailscale, log in and check the tailnet"; return 0; }
  ensure_running || { warn "Tailscale did not start; open the Tailscale app, then run 'just tailscale'"; return 0; }
  local want
  want="$(private_field tailnet)"
  read_state
  if [[ "$ST" != "Running" ]]; then
    login || return 0
    read_state
  fi
  if [[ "$ST" != "Running" ]]; then
    warn "Tailscale is $ST; finish the login, then run 'just tailscale'"
    return 0
  fi
  if [[ -n "$want" && "$TAILNET" != *"$want"* ]]; then
    warn "logged in to tailnet '$TAILNET', expected '$want' (tailscale logout, then just tailscale)"
  else
    success "on tailnet ${TAILNET:-?} as $MACHINE"
  fi
  local -a sets=()
  local s
  while IFS= read -r s; do [[ -n "$s" ]] && sets+=("$s"); done < <(private_field set)
  if [[ ${#sets[@]} -gt 0 ]]; then
    sudo_ts set "${sets[@]}" && success "tailscale set ${sets[*]}"
  fi
}

cmd_status() {
  [[ -n "$(ts_bin)" ]] || { info "Tailscale: not installed"; return 0; }
  read_state
  info "Tailscale: $ST${TAILNET:+, tailnet $TAILNET}"
  [[ "$ST" != "Running" ]] || info "  this machine: $MACHINE $IPS"
}

case "${1:-status}" in
  up) cmd_up ;;
  status) cmd_status ;;
  -h|--help) sed -n '2,13p' "$0" ;;
  *) die "unknown command: $1 (up|status)" ;;
esac

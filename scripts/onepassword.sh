#!/usr/bin/env bash
# 1Password as the unlock for a new laptop: the 1Password SSH agent holds the GitHub key
# (so `just private` can clone the private layer), and API keys live in 1Password items
# that `just secrets-pull` reads. Values never pass through argv or this script's output.
#
#   scripts/onepassword.sh status          app integration, SSH agent, GitHub key, secret refs
#   scripts/onepassword.sh unlock          installer step: guide the one-time app settings, then
#       github-key; never fatal
#   scripts/onepassword.sh github-key      create (once) an Ed25519 "GitHub SSH (workstation)"
#       key in 1Password, write its public half to ~/.ssh/github-1password.pub and register it
#       on GitHub as an authentication key (needs gh scope admin:public_key)
#   scripts/onepassword.sh store-secrets   copy each secret export (name containing KEY, TOKEN,
#       SECRET or PASS) from ~/.config/secrets/env, or from ~/.zshenv before `just secrets-migrate`,
#       that has no 1Password item yet into one (API Credential), and record op:// references
#       in the private layer's secrets.refs (committed and pushed there, never here)
#
# Needs, once, in the 1Password app: Settings > Developer > "Integrate with 1Password CLI"
# (and "Use the SSH agent" for github-key).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

KEY_TITLE="${WB_OP_GITHUB_KEY_TITLE:-GitHub SSH (workstation)}"
PUB_FILE="$HOME/.ssh/github-1password.pub"
SECRETS_FILE="$HOME/.config/secrets/env"
REFS_FILE="$WB_PRIVATE_DIR/secrets.refs"
AGENT_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
[[ "$(uname -s)" == "Darwin" ]] || AGENT_SOCK="$HOME/.1password/agent.sock"
VAULT_ARGS=()
pick_vault() {  # explicit WB_OP_VAULT, else the personal vault when there is one (never a shared vault)
  local v="${WB_OP_VAULT:-}"
  if [[ -z "$v" ]]; then
    v="$(op vault list --format json 2>/dev/null | python3 -c 'import json,sys
names=[x.get("name") for x in json.load(sys.stdin)]
print(next((n for n in ("Personal","Private","Employee") if n in names), ""))' || true)"
  fi
  [[ -n "$v" ]] && VAULT_ARGS=(--vault "$v")
  return 0
}

# With the app integration `op whoami` reports "not signed in" until a real command asks the
# app, and a locked app waits for its approval prompt; so probe with a cheap read that gives up
# after OP_WAIT seconds (status uses a short wait, the installer a long one).
OP_WAIT="${OP_WAIT:-8}"
op_ready() { command -v op >/dev/null 2>&1 && with_timeout "$OP_WAIT" op vault list --format json >/dev/null 2>&1; }

need_op() {
  command -v op >/dev/null 2>&1 || die "1Password CLI (op) not installed (brew install --cask 1password-cli)"
  op_ready || die "op is not signed in. In the 1Password app turn on Settings > Developer > 'Integrate with 1Password CLI', then rerun (approve the prompt)"
  pick_vault
}

cmd_status() {
  if ! command -v op >/dev/null 2>&1; then warn "op not installed"; return 0; fi
  if op_ready; then success "op: signed in through the 1Password app"; else warn "op: no answer within ${OP_WAIT}s (app locked: approve its prompt; or turn on 'Integrate with 1Password CLI')"; fi
  if [[ -S "$AGENT_SOCK" ]]; then success "1Password SSH agent: on"; else warn "1Password SSH agent: off (Settings > Developer > 'Use the SSH agent')"; fi
  if [[ -f "$PUB_FILE" ]]; then info "GitHub key (public half): ${PUB_FILE/#$HOME/~}"; else info "GitHub key: not set up (just op-github-key)"; fi
  if [[ -f "$REFS_FILE" ]]; then info "secret references: $(grep -c '=op://' "$REFS_FILE" || true) in the private layer"; else info "secret references: none yet (just op-store-secrets)"; fi
}

github_ssh_ok() {  # GitHub accepts the 1Password key through the agent
  [[ -S "$AGENT_SOCK" && -f "$PUB_FILE" ]] || return 1
  # The macOS socket path contains a space, which ssh's -o IdentityAgent=PATH cannot take;
  # hand it over through SSH_AUTH_SOCK instead.
  local out
  out="$(SSH_AUTH_SOCK="$AGENT_SOCK" ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes \
    -o IdentityFile="$PUB_FILE" -o IdentityAgent=SSH_AUTH_SOCK -T git@github.com 2>&1 || true)"
  [[ "$out" == *"successfully authenticated"* ]]
}

# Returns 0 when GitHub SSH works through 1Password afterwards, 1 otherwise (with the fix).
cmd_github_key() {
  need_op
  if ! op item get "$KEY_TITLE" ${VAULT_ARGS[@]+"${VAULT_ARGS[@]}"} >/dev/null 2>&1; then
    info "creating an Ed25519 SSH key '$KEY_TITLE' in 1Password (the private half never leaves 1Password)"
    op item create --category "SSH Key" --title "$KEY_TITLE" --ssh-generate-key ed25519 \
      ${VAULT_ARGS[@]+"${VAULT_ARGS[@]}"} >/dev/null
  fi
  local pub
  pub="$(op item get "$KEY_TITLE" ${VAULT_ARGS[@]+"${VAULT_ARGS[@]}"} --fields 'label=public key')"
  [[ "$pub" == ssh-ed25519\ * ]] || die "could not read the public key of '$KEY_TITLE'"
  (umask 022; mkdir -p "$HOME/.ssh"; printf '%s\n' "$pub" > "$PUB_FILE")
  info "public key of '$KEY_TITLE' written to ${PUB_FILE/#$HOME/~}"
  if [[ ! -S "$AGENT_SOCK" ]]; then
    warn "1Password SSH agent is off: turn on Settings > Developer > 'Use the SSH agent'"
    return 1
  fi
  if github_ssh_ok; then
    success "GitHub SSH works through the 1Password agent"
    return 0
  fi
  # Not accepted yet: register the key (first machine only; later machines reuse it).
  if ! gh_ready; then
    warn "GitHub does not know this key yet and gh is not logged in: run 'gh auth login', then 'just op-github-key'"
    return 1
  fi
  if ! gh auth status 2>&1 | grep -q "admin:public_key"; then
    warn "gh needs the admin:public_key scope to register the key: run"
    warn "  gh auth refresh -h github.com -s admin:public_key   then 'just op-github-key'"
    return 1
  fi
  local material; material="$(awk '{print $2}' "$PUB_FILE")"
  if gh ssh-key list 2>/dev/null | grep -qF "$material"; then
    info "key already registered on GitHub"
  else
    gh ssh-key add "$PUB_FILE" --title "1Password (workstation)" --type authentication
    success "key registered on GitHub (authentication)"
  fi
  if github_ssh_ok; then
    success "GitHub SSH works through the 1Password agent"
    return 0
  fi
  warn "GitHub did not accept the 1Password key yet (approve the 1Password prompt, or check the key's vault is served by the agent)"
  return 1
}

can_ask() { { : </dev/tty; } 2>/dev/null; }

# Installer step on laptops: get 1Password ready (guiding the one-time app settings), then
# the GitHub key. Never fatal: without 1Password the installer falls back to gh login.
cmd_unlock() {
  if [[ "${BOOTSTRAP_DRY_RUN:-0}" == "1" ]]; then
    info "would guide the 1Password sign-in (app integration + SSH agent) and set up the GitHub key"
    return 0
  fi
  if ! command -v op >/dev/null 2>&1; then
    warn "1Password CLI not installed; skipping (GitHub access then comes from gh login)"
    return 0
  fi
  local tries=0 answer
  OP_WAIT=90
  if can_ask; then
    printf '\n1Password: approve the prompt from the 1Password app if one appears (Touch ID or password).\n' > /dev/tty
  fi
  until op_ready && [[ -S "$AGENT_SOCK" ]]; do
    tries=$((tries + 1))
    if ! can_ask || (( tries > 3 )); then
      warn "1Password is not ready; skipped (later: just op-github-key, just private, just secrets-pull)"
      return 0
    fi
    if [[ "$(uname -s)" == "Darwin" ]]; then open -a "1Password" >/dev/null 2>&1 || true; fi
    {
      printf '\n1Password (one time on this machine):\n'
      printf '  1. sign in to the 1Password app\n'
      printf '  2. Settings > Developer: turn on "Integrate with 1Password CLI" and "Use the SSH agent"\n'
      printf 'Press Enter when done (s to skip): '
    } > /dev/tty
    IFS= read -r answer < /dev/tty || answer=s
    if [[ "$answer" == s || "$answer" == S ]]; then
      warn "1Password skipped (later: just op-github-key, just private, just secrets-pull)"
      return 0
    fi
  done
  success "1Password ready (CLI integration and SSH agent)"
  cmd_github_key || warn "GitHub key through 1Password not ready; the installer will offer gh login instead"
  return 0
}

cmd_store_secrets() {
  need_op
  local src="$SECRETS_FILE"
  [[ -f "$src" ]] || src="$HOME/.zshenv"
  [[ -f "$src" ]] || die "no ${SECRETS_FILE/#$HOME/~} or ~/.zshenv to read secrets from"
  [[ -d "$WB_PRIVATE_DIR/.git" ]] || die "no private layer clone at ${WB_PRIVATE_DIR/#$HOME/~} (run 'just private' first)"
  info "reading secret exports from ${src/#$HOME/~} (names only are shown)"
  local names name created=0
  names="$(grep -Eo '^[[:space:]]*export[[:space:]]+[A-Za-z_][A-Za-z0-9_]*(KEY|TOKEN|SECRET|PASS)[A-Za-z0-9_]*=' "$src" \
    | sed -E 's/^[[:space:]]*export[[:space:]]+//; s/=$//' | sort -u)"
  for name in $names; do
    # Aliases such as ZAI_API_KEY="${Z_AI_API_KEY}" are rebuilt by secrets.sh; skip them.
    if grep -Eq "^[[:space:]]*export[[:space:]]+$name=\"?\\\$\\{" "$src"; then continue; fi
    if [[ -f "$REFS_FILE" ]] && grep -q "^$name=" "$REFS_FILE"; then
      info "$name already has a 1Password reference"
      continue
    fi
    local title="workstation $name" json ref
    if ! op item get "$title" ${VAULT_ARGS[@]+"${VAULT_ARGS[@]}"} >/dev/null 2>&1; then
      # The value goes from the secrets file to op on stdin, inside a JSON template.
      op item template get "API Credential" --format json \
        | WB_SECRET_NAME="$name" WB_ITEM_TITLE="$title" WB_SECRET_SRC="$src" python3 -c '
import json, os, re, shlex, sys
name, title = os.environ["WB_SECRET_NAME"], os.environ["WB_ITEM_TITLE"]
value = None
for line in open(os.environ["WB_SECRET_SRC"]):
    m = re.match(r"\s*export\s+" + re.escape(name) + r"=(.*)$", line.rstrip("\n"))
    if m:
        parts = shlex.split(m.group(1))
        value = parts[0] if parts else ""
if not value:
    sys.exit("no value for " + name)
tpl = json.load(sys.stdin)
tpl["title"] = title
hit = False
for field in tpl.get("fields", []):
    if field.get("id") == "credential":
        field["value"] = value
        hit = True
if not hit:
    sys.exit("API Credential template has no credential field")
json.dump(tpl, sys.stdout)
' | op item create ${VAULT_ARGS[@]+"${VAULT_ARGS[@]}"} - >/dev/null
      created=1
      success "stored $name in 1Password as '$title'"
    else
      info "$name: 1Password item '$title' exists; referencing it"
    fi
    json="$(op item get "$title" ${VAULT_ARGS[@]+"${VAULT_ARGS[@]}"} --format json)"
    ref="$(printf '%s' "$json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("op://%s/%s/credential" % (d["vault"]["id"], d["id"]))')"
    (umask 077; printf '%s=%s\n' "$name" "$ref" >> "$REFS_FILE")
  done
  if [[ -f "$REFS_FILE" ]] && [[ -n "$(git -C "$WB_PRIVATE_DIR" status --porcelain -- secrets.refs)" ]]; then
    chmod 600 "$REFS_FILE"
    git -C "$WB_PRIVATE_DIR" add secrets.refs
    git -C "$WB_PRIVATE_DIR" -c commit.gpgsign=false commit -q -m "Record 1Password references for workstation secrets"
    git -C "$WB_PRIVATE_DIR" push -q && success "secrets.refs committed and pushed to the private layer"
  fi
  [[ "$created" == "1" ]] && info "a new laptop now gets these with: just private && just secrets-pull"
  return 0
}

case "${1:-status}" in
  status) cmd_status ;;
  unlock) cmd_unlock ;;
  github-key) cmd_github_key ;;
  store-secrets) cmd_store_secrets ;;
  -h|--help) sed -n '2,19p' "$0" ;;
  *) die "unknown command: $1 (status|unlock|github-key|store-secrets)" ;;
esac

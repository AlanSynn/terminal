#!/usr/bin/env bash
# The private layer: ~/.config/terminal-private, a clone of the private GitHub repo
# AlanSynn/terminal-private. It holds what this public repo must not carry (ssh host
# aliases, users and addresses; personal agent trust text; private repo list; 1Password
# references). Nothing in it is published, not even encrypted; access is GitHub auth.
# chezmoi templates read the same fixed path (.chezmoitemplates/private-data).

WB_PRIVATE_DIR="$HOME/.config/terminal-private"
WB_PRIVATE_REPO="${WB_PRIVATE_REPO:-AlanSynn/terminal-private}"

# Let ssh/git in this process use the 1Password SSH agent when it is on, so GitHub works
# before ~/.ssh/config (which points at the agent on macOS) has been applied.
use_1password_agent() {
  local sock="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
  [[ "$(uname -s)" == "Darwin" ]] || sock="$HOME/.1password/agent.sock"
  if [[ -S "$sock" ]]; then export SSH_AUTH_SOCK="$sock"; fi
  return 0
}

# Run "$@" but give up after $1 seconds (macOS has no timeout(1) by default). The watcher's
# sleep can outlive the call, so it must not hold the caller's output open.
with_timeout() {
  local secs="$1" pid watcher rc
  shift
  "$@" & pid=$!
  ( sleep "$secs"; kill "$pid" ) >/dev/null 2>&1 & watcher=$!
  wait "$pid"; rc=$?
  kill "$watcher" 2>/dev/null; wait "$watcher" 2>/dev/null
  return "$rc"
}

gh_ready() { command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; }

# GitHub access through gh (https) or an SSH key (on disk or from the 1Password SSH agent).
github_access() {
  gh_ready && return 0
  # `ssh -T git@github.com` exits 1 even on success, so test its message, not a pipeline
  # status (callers run with pipefail).
  local out
  out="$(ssh -o BatchMode=yes -o ConnectTimeout=8 -T git@github.com 2>&1 || true)"
  [[ "$out" == *"successfully authenticated"* ]]
}

# owner/name from git@github.com:owner/name(.git), https://github.com/owner/name(.git) or owner/name.
github_slug() {
  local s="$1"
  s="${s#git@github.com:}"; s="${s#https://github.com/}"; s="${s#ssh://git@github.com/}"; s="${s%.git}"
  printf '%s\n' "$s"
}

# clone_github SOURCE DEST: gh when it is logged in (https), else git over SSH.
# A local path or other URL (tests) is cloned as is.
clone_github() {
  local src="$1" dest="$2" slug
  if [[ "$src" == /* || "$src" == file://* ]] || { [[ "$src" == *:* ]] && [[ "$src" != *github.com* ]]; }; then
    git clone --quiet "$src" "$dest"
    return
  fi
  slug="$(github_slug "$src")"
  if gh_ready; then
    gh repo clone "$slug" "$dest" -- --quiet
  else
    git clone --quiet "git@github.com:$slug.git" "$dest"
  fi
}

# One line per private repo in data.json, fields separated by \037:
# name, url, dir, clone_on (comma list of host classes), command, install_hint.
private_repos() {
  local data="$WB_PRIVATE_DIR/data.json"
  [[ -f "$data" ]] || return 0
  python3 - "$data" <<'PY'
import json, sys
for r in json.load(open(sys.argv[1])).get("repos", []):
    print("\x1f".join([r.get("name", ""), r.get("url", ""), r.get("dir", ""),
                       ",".join(r.get("clone_on", [])), r.get("command", ""), r.get("install_hint", "")]))
PY
}

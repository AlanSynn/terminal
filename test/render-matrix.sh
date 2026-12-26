#!/usr/bin/env bash
# Clean-home acceptance test: apply the repo into an empty temporary HOME for every host
# class and check what a fresh machine would get. Nothing outside the temp dirs is touched.
#
#   test/render-matrix.sh            with externals (tmux plugins, Catppuccin vim, oh-my-zsh)
#   WB_RENDER_EXTERNALS=0 test/render-matrix.sh   offline: skip externals and their checks
#
# Limits: chezmoi's OS facts come from the machine running the test, so on a Mac the
# laptop-ubuntu and cluster renders still take macOS branches (brew prefix, pbcopy, Library
# ignores). This checks host-class logic; Linux behaviour needs a Linux runner.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
command -v chezmoi >/dev/null 2>&1 || die "chezmoi is required"

EXTERNALS="${WB_RENDER_EXTERNALS:-1}"
work="$(mktemp -d "${TMPDIR:-/tmp}/wb-render-matrix.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cache="$work/cache"   # shared external download cache across classes
# render runs inside $(...), so failures are counted in a file a subshell can append to.
fail() { error "$1"; printf '%s\n' "$1" >> "$work/failures"; }
pyjson() { python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$1"; }

render() {  # name data-json [pre-hook]
  local name="$1" data="$2" home="$work/$1"
  mkdir -p "$home" "$work/$name-cfg"
  : > "$work/$name-cfg/chezmoi.toml"
  if [[ -n "${3:-}" ]]; then "$3" "$home"; fi
  local -a excl=(--exclude scripts)
  # shellcheck disable=SC2054  # one chezmoi argument: a comma-separated list
  [[ "$EXTERNALS" == "1" ]] || excl=(--exclude scripts,externals)
  # Remove any inherited secret-bearing env so rendered files cannot pick values up.
  # HOME must be the temp home too: templates use .chezmoi.homeDir, which follows $HOME,
  # not --destination.
  env -u Z_AI_API_KEY -u ZAI_API_KEY HOME="$home" chezmoi apply --source "$ROOT_DIR" --destination "$home" \
    --config "$work/$name-cfg/chezmoi.toml" --persistent-state "$work/$name-cfg/state.boltdb" \
    --cache "$cache" --override-data "$data" "${excl[@]}" --no-tty --force \
    > "$work/$name.log" 2>&1 || { cat "$work/$name.log" >&2; fail "$name: chezmoi apply failed"; return 1; }
  printf '%s\n' "$home"
}

pace_symlinks() {  # pre-create PACE-style links: chezmoi must not replace them
  local home="$1" store="$work/pace-project-store"
  mkdir -p "$store/.vim" "$store/.pi/agent" "$store/.local/bin"
  ln -s "$store/.vim" "$home/.vim"
  ln -s "$store/.pi" "$home/.pi"
  ln -s "$store/.local" "$home/.local"
}

private_fixture() {  # a stand-in private layer (dummy values only)
  local home="$1" p="$1/.config/terminal-private"
  mkdir -p "$p/ssh"
  printf 'Host fixture-host\n    HostName fixture.example.invalid\n' > "$p/ssh/fixture.conf"
  cat > "$p/data.json" <<'JSON'
{
  "claude": {"automode_environment": {"laptop": ["$defaults", "**Fixture**: private laptop trust text"]}},
  "skills": {"own-skill": "skills/own"},
  "repos": [{"name": "fixture", "url": "https://example.invalid/fixture.git", "dir": "fixture-repo",
             "clone_on": ["laptop-mac"], "skills": {"fixture-skill": "skills/fx"}}]
}
JSON
}

automode_env() {  # print autoMode.environment of a rendered settings.json as one line
  python3 -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["autoMode"]["environment"]))' "$1"
}

check_common() {  # name home
  local name="$1" home="$2" f
  for f in .config/shell/env.sh .config/shell/interactive.sh .tmux.conf .vimrc .gitconfig .config/starship.toml \
           .config/nvim/init.vim .claude/settings.json .codex/config.toml .config/coresearch/skills.json \
           .config/opencode/opencode.json .ccv.sh; do
    [[ -e "$home/$f" ]] || fail "$name: missing $f"
  done
  sh -n "$home/.config/shell/env.sh" || fail "$name: env.sh syntax"
  for f in get.sh install.sh bootstrap.sh Justfile README.md AGENTS.md scripts packages docs test; do
    [[ ! -e "$home/$f" ]] || fail "$name: repo tooling $f landed in the home directory"
  done
  for f in .claude/settings.json .config/coresearch/skills.json .config/opencode/opencode.json .config/opencode/cli.json; do
    pyjson "$home/$f" || fail "$name: $f is not valid JSON"
  done
  if [[ -e "$home/.pi/agent/settings.json" ]]; then pyjson "$home/.pi/agent/settings.json" || fail "$name: pi settings JSON"; fi
  if [[ -e "$home/.pi/agent/mcp.json" ]]; then
    pyjson "$home/.pi/agent/mcp.json" || fail "$name: pi mcp.json JSON"
    grep -q '\${Z_AI_API_KEY}' "$home/.pi/agent/mcp.json" || fail "$name: pi mcp.json lost its env indirection"
  fi
  local tomlpy; tomlpy="$(command -v python3.14 || command -v python3.13 || command -v python3.12 || command -v python3.11 || true)"
  if [[ -n "$tomlpy" ]]; then
    "$tomlpy" -c 'import tomllib,sys; tomllib.load(open(sys.argv[1],"rb"))' "$home/.codex/config.toml" || fail "$name: codex config.toml does not parse"
  fi
  # Rendering must not hard-code the source machine's home or carry secrets.
  if grep -rIl --exclude-dir=.oh-my-zsh --exclude-dir=plugins --exclude-dir=pack "/Users/alansynn" "$home" 2>/dev/null | grep -v '/\.git/' | head -1 | grep -q .; then
    fail "$name: rendered files contain the source Mac's home path: $(grep -rIl --exclude-dir=.oh-my-zsh --exclude-dir=plugins --exclude-dir=pack /Users/alansynn "$home" | head -3 | tr '\n' ' ')"
  fi
  if grep -rIEl --exclude-dir=.oh-my-zsh --exclude-dir=plugins --exclude-dir=pack '[A-Fa-f0-9]{32}\.[A-Za-z0-9]{16}|Bearer [A-Za-z0-9._-]{20,}' "$home" 2>/dev/null | head -1 | grep -q .; then
    fail "$name: secret-shaped string in rendered files"
  fi
  # A second apply must change nothing (modify_ merges are idempotent).
  local again
  again="$(HOME="$home" chezmoi diff --source "$ROOT_DIR" --destination "$home" --config "$work/$name-cfg/chezmoi.toml" \
    --persistent-state "$work/$name-cfg/state.boltdb" --cache "$cache" --override-data "$3" \
    --exclude scripts,externals --no-tty 2>&1 || true)"
  [[ -z "$again" ]] || { fail "$name: second apply is not a no-op"; printf '%s\n' "$again" | head -20 >&2; }
}

check_tmux_vim() {  # name home
  local name="$1" home="$2" sock="wb-render-$$-$1" out
  [[ "$EXTERNALS" == "1" ]] || return 0
  if command -v tmux >/dev/null 2>&1; then
    out="$(env -i HOME="$home" PATH="$PATH" TERM=xterm-256color tmux -L "$sock" -f "$home/.tmux.conf" \
      new-session -d -s t 'sleep 3' \; show-options -gv @catppuccin_flavor 2>&1 || true)"
    env -i HOME="$home" PATH="$PATH" tmux -L "$sock" kill-server >/dev/null 2>&1 || true
    [[ "$out" == *latte* ]] || fail "$name: tmux did not load catppuccin latte ($out)"
  fi
  out="$(env -i HOME="$home" PATH="$PATH" TERM=xterm-256color vim -Nu "$home/.vimrc" -es \
    -c 'redir! > /dev/stdout | echo get(g:, "colors_name", "none") | redir END' -c 'qa!' </dev/null 2>&1 || true)"
  [[ "$out" == *catppuccin_latte* ]] || fail "$name: vim colors are '$out', expected catppuccin_latte"
  if command -v nvim >/dev/null 2>&1; then
    out="$(env -i HOME="$home" PATH="$PATH" XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" \
      nvim --headless -c 'lua io.write(vim.g.colors_name or "none")' -c 'qa!' 2>&1 || true)"
    [[ "$out" == *catppuccin_latte* ]] || fail "$name: nvim colors are '$out'"
  fi
}

# ---- laptop-mac ----
data='{"hostclass":"laptop-mac","site":"","workspace_root":"/nonexistent/ws"}'
if home="$(render laptop-mac "$data")"; then
  check_common laptop-mac "$home" "$data"
  for f in .zshrc .zshenv .zprofile .config/ghostty/config.ghostty .local/bin/glm-latest-sync .orca/keybindings.json; do
    [[ -e "$home/$f" ]] || fail "laptop-mac: missing $f"
  done
  [[ ! -e "$home/.bashrc" ]] || fail "laptop-mac: .bashrc should stay unmanaged on laptops"
  zsh -n "$home/.zshrc" || fail "laptop-mac: .zshrc syntax"
  n="$(env -i HOME="$home" USER="${USER:-u}" PATH=/usr/bin:/bin /bin/zsh -c 'true' 2>&1 | wc -c | tr -d ' ')"
  [[ "$n" == 0 ]] || fail "laptop-mac: 'zsh -c true' printed $n bytes"
  grep -q '"hooks"' "$home/.claude/settings.json" && fail "laptop-mac: fresh settings.json should not invent hooks"
  check_tmux_vim laptop-mac "$home"
  success "laptop-mac rendered"
fi

# ---- laptop-mac with the private layer present ----
data='{"hostclass":"laptop-mac","site":"","workspace_root":"/nonexistent/ws"}'
if home="$(render laptop-mac-private "$data" private_fixture)"; then
  check_common laptop-mac-private "$home" "$data"
  grep -q 'Include ~/.config/terminal-private/ssh/\*.conf' "$home/.ssh/config" || fail "laptop-mac-private: ssh config does not include the private layer"
  automode_env "$home/.claude/settings.json" | grep -q 'private laptop trust text' || fail "laptop-mac-private: private trust text not used"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d=={"fixture-skill":"/nonexistent/ws/fixture-repo/skills/fx","own-skill":"~/.config/terminal-private/skills/own"} else 1)' \
    "$home/.config/coresearch/skills.json" || fail "laptop-mac-private: skills.json $(cat "$home/.config/coresearch/skills.json")"
  success "laptop-mac with private layer rendered"
fi

# ---- laptop-ubuntu ----
data='{"hostclass":"laptop-ubuntu","site":"","workspace_root":"/nonexistent/ws"}'
if home="$(render laptop-ubuntu "$data")"; then
  check_common laptop-ubuntu "$home" "$data"
  [[ -e "$home/.zshrc" ]] || fail "laptop-ubuntu: missing .zshrc"
  grep -q 'copy-selection-and-cancel' "$home/.tmux.conf" || fail "laptop-ubuntu: tmux should copy through OSC 52"
  # Without the private layer: public defaults only.
  [[ "$(cat "$home/.config/coresearch/skills.json")" == "{}" ]] || fail "laptop-ubuntu: skills.json should be {} without the private layer"
  automode_env "$home/.claude/settings.json" | grep -q 'Organization\*\*: None configured' || fail "laptop-ubuntu: expected the public generic trust text"
  # The private layer arrives later: the public text is upgraded once, then nothing changes.
  private_fixture "$home"
  if env -u Z_AI_API_KEY -u ZAI_API_KEY HOME="$home" chezmoi apply --source "$ROOT_DIR" --destination "$home" \
      --config "$work/laptop-ubuntu-cfg/chezmoi.toml" --persistent-state "$work/laptop-ubuntu-cfg/state.boltdb" \
      --cache "$cache" --override-data "$data" --exclude scripts,externals --no-tty --force > "$work/laptop-ubuntu-2.log" 2>&1; then
    automode_env "$home/.claude/settings.json" | grep -q 'private laptop trust text' || fail "laptop-ubuntu: public trust text was not upgraded to the private one"
    grep -q 'fixture-skill' "$home/.config/coresearch/skills.json" || fail "laptop-ubuntu: private skills not added after the private layer arrived"
  else
    cat "$work/laptop-ubuntu-2.log" >&2; fail "laptop-ubuntu: apply after adding the private layer failed"
  fi
  success "laptop-ubuntu rendered (public defaults, then private layer upgrade)"
fi

# ---- cluster (PACE overlay) with PACE-style symlinked dirs ----
data='{"hostclass":"cluster","site":"pace-phoenix","workspace_root":"/nonexistent/ws"}'
if home="$(render cluster-pace "$data" pace_symlinks)"; then
  check_common cluster-pace "$home" "$data"
  for d in .vim .pi .local; do
    [[ -L "$home/$d" ]] || fail "cluster-pace: ~/$d was a symlink and is no longer one"
  done
  for f in .zshrc .zshenv .zprofile .config/ghostty .orca; do
    [[ ! -e "$home/$f" ]] || fail "cluster-pace: $f should not be installed on clusters"
  done
  for f in .bashrc .bash_profile .config/shell/cache-ensure.sh .config/shell/ssh-agent.sh; do
    [[ -e "$home/$f" ]] || fail "cluster-pace: missing $f"
  done
  bash -n "$home/.bashrc" || fail "cluster-pace: .bashrc syntax"
  n="$(env -i HOME="$home" USER="${USER:-u}" PATH=/usr/bin:/bin /bin/bash -c '. ~/.bashrc; true' 2>&1 | wc -c | tr -d ' ')"
  [[ "$n" == 0 ]] || fail "cluster-pace: sourcing .bashrc non-interactively printed $n bytes (breaks scp/rsync)"
  grep -q 'bind -n M-n new-window' "$home/.tmux.conf" || fail "cluster-pace: PACE tmux bindings missing"
  grep -q 'tmux-continuum' "$home/.tmux.conf" || fail "cluster-pace: session plugins missing"
  if grep -rIl --exclude-dir=plugins --exclude-dir=pack -E 'orca-agent-hook|ORCA_AGENT_HOOK' "$home" 2>/dev/null | head -1 | grep -q .; then
    fail "cluster-pace: Orca artifacts rendered on a cluster"
  fi
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if "pace" not in d else 1)' "$home/.config/coresearch/skills.json" \
    || fail "cluster-pace: a private skill is listed although its repo is not cloned on this cluster"
  grep -q 'DISABLE_AUTOUPDATER' "$home/.claude/settings.json" || fail "cluster-pace: Claude auto-update should be off on shared homes"
  grep -q 'check_for_update_on_startup = false' "$home/.codex/config.toml" || fail "cluster-pace: Codex update check should be off"
  check_tmux_vim cluster-pace "$home"
  success "cluster (pace-phoenix) rendered; symlinked ~/.vim ~/.pi ~/.local preserved"
fi

# ---- cluster (generic) ----
data='{"hostclass":"cluster","site":"generic","workspace_root":"/nonexistent/ws"}'
if home="$(render cluster-generic "$data")"; then
  check_common cluster-generic "$home" "$data"
  grep -q 'Organization' "$home/.claude/settings.json" || fail "cluster-generic: autoMode environment missing"
  success "cluster (generic) rendered"
fi

failures=0
if [[ -f "$work/failures" ]]; then failures="$(wc -l < "$work/failures" | tr -d ' ')"; fi
if [[ "$failures" -gt 0 ]]; then
  die "render matrix failed with $failures problem(s)"
fi
success "render matrix passed (externals=$EXTERNALS)"

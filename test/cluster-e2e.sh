#!/usr/bin/env bash
# From-scratch acceptance for a cluster account: in a rootless Rocky 9 container, run the
# one-line installer (get.sh) with a real apply against a snapshot of this working tree, run it
# a second time, and check the result. Needs Docker and network (pinned binaries from
# packages/versions.json, vendor agent CLIs, coresearch). Nothing on this machine changes.
#
#   test/cluster-e2e.sh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || die "Docker is not running"

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-cluster-e2e.XXXXXX")"
trap 'rm -rf "$work"' EXIT
src="$work/src"
mkdir -p "$src"
(cd "$ROOT_DIR" && git ls-files -co --exclude-standard | while IFS= read -r f; do [[ -f "$f" ]] && printf '%s\n' "$f"; done) \
  | rsync -a --files-from=- "$ROOT_DIR/" "$src/"
git -C "$src" init -q -b main && git -C "$src" add -A
git -C "$src" -c user.name=e2e -c user.email=e2e@example.invalid -c commit.gpgsign=false commit -qm snapshot

image=wb-rocky9-cluster
docker build -q -t "$image" -f "$ROOT_DIR/test/docker/Dockerfile.rocky9-cluster" "$ROOT_DIR/test/docker" >/dev/null

cat > "$work/inside.sh" <<'INSIDE'
set -uo pipefail
fail=0; check() { if eval "$2"; then echo "[OK] $1"; else echo "[FAIL] $1"; fail=1; fi; }
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.directory GIT_CONFIG_VALUE_0='*'
# A laptop would have pushed this with `just cluster HOST`; dummy values only.
mkdir -p ~/.config/terminal-private && chmod 700 ~/.config/terminal-private
printf '{"claude":{"automode_environment":{"generic":["$defaults","**Fixture**: pushed cluster text"]}}}\n' \
  > ~/.config/terminal-private/data.json
run() { WB_REPO_URL=/src WB_INSTALL_ACTION=apply WB_INSTALL_ASSUME_YES=1 \
        /bin/bash -c "$(cat /src/get.sh)" < /dev/null; }
run > /tmp/run1.log 2>&1; rc1=$?
run > /tmp/run2.log 2>&1; rc2=$?
check "first one-line run exits 0 (rc=$rc1)" '[[ $rc1 == 0 ]]'
check "second one-line run exits 0 (rc=$rc2)" '[[ $rc2 == 0 ]]'
check "detected and used host class cluster" 'grep -q "hostclass=cluster" /tmp/run1.log'
check "no sudo was attempted" '! grep -qi "sudo" /tmp/run1.log'
for b in chezmoi starship uv uvx micromamba mamba gh just fzf rg; do check "~/.local/bin/$b installed" "[[ -x ~/.local/bin/$b ]]"; done
check "checkout and repos live under ~/Workspace" '[[ -d ~/Workspace/terminal/.git ]]'
check "micromamba runs" '~/.local/bin/micromamba --version >/dev/null'
check "no Tailscale or Orca step on a cluster" '! grep -qE "step [0-9]+ start: (Tailscale|Orca)" /tmp/run1.log'
check "second run reinstalls no pinned binary" '! grep -q "installing .* into\|^==> installing" /tmp/run2.log' 
for f in .bashrc .bash_profile .tmux.conf .vimrc .gitconfig .config/shell/env.sh .claude/settings.json; do
  check "~/$f applied" "[[ -e ~/$f ]]"
done
check "pre-apply backup of the stock dotfiles" 'ls ~/.local/state/workstation-bootstrap/backups/*-pre-apply/home.tar >/dev/null 2>&1'
check "non-interactive bash prints nothing (scp/rsync safe)" '[[ -z "$(bash -c ". ~/.bashrc; true" 2>&1)" ]]'
check "login shell prints nothing" '[[ -z "$(bash -lc true 2>&1)" ]]'
check "starship on the login PATH" 'bash -lc "command -v starship" >/dev/null'
check "pushed private trust text used" 'grep -q "pushed cluster text" ~/.claude/settings.json'
check "Claude auto-update off on the cluster" 'grep -q DISABLE_AUTOUPDATER ~/.claude/settings.json'
check "coresearch cloned and host install ran" '[[ -d ~/Workspace/coresearch/.git && -e ~/.claude/CLAUDE.md ]]'
check "coresearch host check clean" 'grep -q "All managed files match this checkout" /tmp/run1.log'
check "coresearch instructions for every agent" '[[ -s ~/.codex/AGENTS.md && -s ~/.pi/agent/AGENTS.md && -s ~/.config/opencode/AGENTS.md ]]'
for d in .claude/skills .codex/skills .pi/agent/skills; do
  check "coresearch skills linked in ~/$d" "[[ \"\$(readlink ~/$d/coresearch)\" == \"\$HOME/Workspace/coresearch/skills/coresearch\" ]]"
done
check "second run checks coresearch for updates" 'grep -q "coresearch up to date" /tmp/run2.log'
check "tmux loads catppuccin latte" '[[ "$(tmux -L e2e -f ~/.tmux.conf new-session -d -s t "sleep 2" \; show-options -gv @catppuccin_flavor 2>&1)" == *latte* ]]'
check "vim colorscheme catppuccin_latte" '[[ "$(TERM=xterm-256color vim -Nu ~/.vimrc -es -c "redir! > /dev/stdout | echo get(g:, \"colors_name\", \"none\") | redir END" -c "qa!" </dev/null 2>&1)" == *catppuccin_latte* ]]'
for c in claude codex opencode; do check "$c on the login PATH" "bash -lc 'command -v $c' >/dev/null"; done
export PATH="$HOME/.local/bin:$PATH"   # the test shell is not a login shell
chezmoi status --exclude scripts,externals > /tmp/status.txt 2>&1
check "after two runs chezmoi has nothing left to change" '[[ ! -s /tmp/status.txt ]]'
[[ -s /tmp/status.txt ]] && { echo "---- chezmoi status"; cat /tmp/status.txt; chezmoi diff --exclude scripts,externals 2>&1 | head -60; }
check "setup summary printed" 'grep -q "Left for you" /tmp/run1.log'
if [[ $fail != 0 ]]; then echo "---- run1 tail"; tail -40 /tmp/run1.log; echo "---- run2 tail"; tail -15 /tmp/run2.log; fi
exit $fail
INSIDE

info "running the one-liner twice in a fresh rootless Rocky 9 account"
docker run --rm -v "$src:/src:ro" -v "$work/inside.sh:/inside.sh:ro" "$image" \
  bash /inside.sh
success "cluster from-scratch acceptance passed"

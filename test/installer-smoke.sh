#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

./install.sh --help > "$tmp_dir/help.txt"
grep -Fq 'Usage: ./install.sh' "$tmp_dir/help.txt"
grep -Fq 'choose everything from the terminal interface' "$tmp_dir/help.txt"
grep -Fq 'Every run prints a run id, planned flow, and [FLOW] progress markers.' "$tmp_dir/help.txt"
for flag in --tier --profile --hostclass --audit --apply --dry-run --plan-only --yes; do
  if grep -q -- "$flag" "$tmp_dir/help.txt"; then
    echo "install help should not expose user-facing install flag: $flag" >&2
    exit 1
  fi
done

for rejected in '--tier cli' '--profile personal' '--hostclass cluster' '--audit standard' '--apply' '--dry-run' '--plan-only' '--yes'; do
  read -r -a args <<< "$rejected"
  if ./install.sh "${args[@]}" > "$tmp_dir/flag.txt" 2>&1; then
    echo "expected install flag to be rejected: $rejected" >&2
    exit 1
  fi
  grep -Fq 'selected through the interface' "$tmp_dir/flag.txt"
done

if command -v just >/dev/null 2>&1; then
  just --dry-run > "$tmp_dir/just-dry-run.txt" 2>&1
  grep -Fq './install.sh' "$tmp_dir/just-dry-run.txt"
  WB_INSTALL_ACTION=plan-only \
  WB_INSTALL_HOSTCLASS=laptop-mac \
  WB_INSTALL_TIER=cli \
  WB_INSTALL_AUDIT=none \
  WB_INSTALL_RUN_ID=just-smoke \
    just > "$tmp_dir/just-plan.txt"
  grep -Fq 'run id:   just-smoke' "$tmp_dir/just-plan.txt"
  grep -Fq 'action:   plan-only' "$tmp_dir/just-plan.txt"
  grep -Fq 'plan rendered; no changes made (run id: just-smoke)' "$tmp_dir/just-plan.txt"
fi

WB_INSTALL_ACTION=plan-only \
WB_INSTALL_HOSTCLASS=laptop-mac \
WB_INSTALL_TIER=cli \
WB_INSTALL_AUDIT=standard \
WB_INSTALL_RUN_ID=smoke-plan \
  ./install.sh > "$tmp_dir/plan.txt"
grep -Fq 'action:   plan-only' "$tmp_dir/plan.txt"
grep -Fq 'Planned flow' "$tmp_dir/plan.txt"
grep -Fq 'run id:   smoke-plan' "$tmp_dir/plan.txt"
grep -Fq '1. selection       complete; hostclass=laptop-mac tier=cli audit=standard action=plan-only' "$tmp_dir/plan.txt"
grep -Fq '2. preflight       secret scan + private risk audit' "$tmp_dir/plan.txt"
grep -Fq '3. bootstrap       not executed; plan only' "$tmp_dir/plan.txt"
grep -Fq './bootstrap.sh --hostclass laptop-mac --tier cli' "$tmp_dir/plan.txt"
grep -Fq 'just private-risk-audit' "$tmp_dir/plan.txt"

if WB_INSTALL_ACTION=apply \
   WB_INSTALL_HOSTCLASS=laptop-mac \
   WB_INSTALL_TIER=minimal \
   WB_INSTALL_AUDIT=none \
   ./install.sh < /dev/null > "$tmp_dir/apply-no-yes.txt" 2>&1; then
  echo 'expected non-interactive apply without explicit automation approval to fail' >&2
  exit 1
fi
grep -Fq 'real apply requires interactive APPLY confirmation' "$tmp_dir/apply-no-yes.txt"

WB_INSTALL_ACTION=dry-run \
WB_INSTALL_HOSTCLASS=laptop-mac \
WB_INSTALL_TIER=ci \
WB_INSTALL_AUDIT=none \
WB_INSTALL_RUN_ID=smoke-dry-run \
  ./install.sh > "$tmp_dir/dry-run.txt"
grep -Fq 'action:   dry-run' "$tmp_dir/dry-run.txt"
grep -Fq 'installer complete' "$tmp_dir/dry-run.txt"
grep -Fq '[FLOW 1/3] preflight audits skipped' "$tmp_dir/dry-run.txt"
grep -Fq '[FLOW 2/3] bootstrap engine: hostclass=laptop-mac tier=ci action=dry-run' "$tmp_dir/dry-run.txt"
grep -Fq '[FLOW 3/3] installer complete: run id smoke-dry-run' "$tmp_dir/dry-run.txt"

# Interactive menu under a real pseudo-terminal (regression: the menu used to test -t 1
# inside $(...) and silently fell back to defaults).
if command -v expect >/dev/null 2>&1; then
  cat > "$tmp_dir/menu.exp" <<'EXP'
set timeout 20
spawn ./install.sh
expect "Choice \\\[Enter\\\]: " { send "c\r" }
expect "Choose 1-3 \\\[" { send "3\r" }
expect "Choose 1-4 \\\[cli\\\]: " { send "1\r" }
expect "Choose 1-3 \\\[standard\\\]: " { send "3\r" }
expect "Choose 1-4 \\\[dry-run\\\]: " { send "3\r" }
expect eof
EXP
  expect "$tmp_dir/menu.exp" | tr -d '\r' > "$tmp_dir/menu.txt"
  grep -Fq 'host:     cluster' "$tmp_dir/menu.txt"
  grep -Fq 'action:   plan-only' "$tmp_dir/menu.txt"
  grep -Fq './bootstrap.sh --hostclass cluster --tier minimal' "$tmp_dir/menu.txt"
  # The first screen: one keypress sets everything up; q leaves without doing anything.
  cat > "$tmp_dir/quick.exp" <<'EXP'
set timeout 20
spawn ./install.sh
expect "Choice \\\[Enter\\\]: " { send "q\r" }
expect eof
EXP
  expect "$tmp_dir/quick.exp" | tr -d '\r' > "$tmp_dir/quick.txt"
  grep -Fq 'Enter  set up everything' "$tmp_dir/quick.txt"
  grep -Fq 'Will set up:' "$tmp_dir/quick.txt"
  grep -Fq 'aborted before any action' "$tmp_dir/quick.txt"
else
  echo '[WARN] expect not installed; skipped the interactive menu check' >&2
fi

# get.sh (the one-line entry) clones the repo and hands over to install.sh, both as
# `bash -c "$(curl ...)"` and as `curl ... | bash`. A local snapshot of the working tree
# stands in for GitHub; plan-only keeps it from doing anything.
src="$tmp_dir/get-src"
mkdir -p "$src"
git ls-files -co --exclude-standard | while IFS= read -r f; do [[ -f "$f" ]] && printf '%s\n' "$f"; done \
  | rsync -a --files-from=- "$ROOT_DIR/" "$src/"
git -C "$src" init -q -b main
git -C "$src" add -A
git -C "$src" -c user.name=smoke -c user.email=smoke@example.invalid -c commit.gpgsign=false commit -qm snapshot
get_env=(WB_REPO_URL="$src" WB_INSTALL_ACTION=plan-only WB_INSTALL_HOSTCLASS=laptop-mac WB_INSTALL_TIER=minimal WB_INSTALL_AUDIT=none)
env "${get_env[@]}" WB_DIR="$tmp_dir/get-a/terminal" bash -c "$(cat "$ROOT_DIR/get.sh")" < /dev/null > "$tmp_dir/get-a.txt" 2>&1
[[ -d "$tmp_dir/get-a/terminal/.git" ]] || { echo "get.sh (bash -c) did not clone" >&2; exit 1; }
grep -Fq 'not executed; plan only' "$tmp_dir/get-a.txt" || { cat "$tmp_dir/get-a.txt" >&2; exit 1; }
env "${get_env[@]}" WB_DIR="$tmp_dir/get-b/terminal" bash < "$ROOT_DIR/get.sh" > "$tmp_dir/get-b.txt" 2>&1
[[ -d "$tmp_dir/get-b/terminal/.git" ]] || { echo "get.sh (piped) did not clone" >&2; exit 1; }
grep -Fq 'not executed; plan only' "$tmp_dir/get-b.txt"
env "${get_env[@]}" WB_DIR="$tmp_dir/get-a/terminal" bash -c "$(cat "$ROOT_DIR/get.sh")" < /dev/null > "$tmp_dir/get-c.txt" 2>&1
grep -Fq 'using the existing checkout' "$tmp_dir/get-c.txt"

echo '[OK] installer smoke checks passed'

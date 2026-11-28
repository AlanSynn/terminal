#!/usr/bin/env bash
# The friendly installer and the one-line entry: no flags, a one-key first screen, a
# customize menu, safe non-interactive behaviour, and get.sh cloning then handing over.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

./install.sh --help > "$tmp_dir/help.txt"
grep -Fq 'Usage: ./install.sh' "$tmp_dir/help.txt"
grep -Fq 'Enter  set up everything' "$tmp_dir/help.txt"
for flag in --tier --profile --hostclass --audit --apply --dry-run --plan-only --yes; do
  if grep -q -- "$flag" "$tmp_dir/help.txt"; then
    echo "install help should not expose an install flag: $flag" >&2
    exit 1
  fi
done
for rejected in '--hostclass cluster' '--apply' '--dry-run' '--yes'; do
  read -r -a args <<< "$rejected"
  if ./install.sh "${args[@]}" > "$tmp_dir/flag.txt" 2>&1; then
    echo "expected install flag to be rejected: $rejected" >&2
    exit 1
  fi
  grep -Fq 'install choices are made on screen' "$tmp_dir/flag.txt"
done

if command -v just >/dev/null 2>&1; then
  just --dry-run > "$tmp_dir/just-dry-run.txt" 2>&1
  grep -Fq './install.sh' "$tmp_dir/just-dry-run.txt"
  WB_INSTALL_ACTION=plan-only WB_INSTALL_HOSTCLASS=laptop-mac WB_INSTALL_RUN_ID=just-smoke \
    just > "$tmp_dir/just-plan.txt"
  grep -Fq 'run id:   just-smoke' "$tmp_dir/just-plan.txt"
  grep -Fq 'plan rendered; no changes made (run id: just-smoke)' "$tmp_dir/just-plan.txt"
fi

WB_INSTALL_ACTION=plan-only WB_INSTALL_HOSTCLASS=cluster WB_INSTALL_RUN_ID=smoke-plan \
  ./install.sh > "$tmp_dir/plan.txt"
grep -Fq 'action:   plan-only' "$tmp_dir/plan.txt"
grep -Fq 'engine:   ./bootstrap.sh --hostclass cluster' "$tmp_dir/plan.txt"

# Without a terminal a real apply needs the explicit automation switch.
if WB_INSTALL_ACTION=apply WB_INSTALL_HOSTCLASS=laptop-mac ./install.sh < /dev/null > "$tmp_dir/apply-no-yes.txt" 2>&1; then
  echo 'expected a non-interactive apply without WB_INSTALL_ASSUME_YES to fail' >&2
  exit 1
fi
grep -Fq 'needs WB_INSTALL_ASSUME_YES=1' "$tmp_dir/apply-no-yes.txt"

# Default without a terminal: preview only.
WB_INSTALL_HOSTCLASS="$( . scripts/lib/os.sh; detect_hostclass )" WB_INSTALL_RUN_ID=smoke-dry-run \
  ./install.sh < /dev/null > "$tmp_dir/dry-run.txt" 2>&1 || { tail -30 "$tmp_dir/dry-run.txt" >&2; exit 1; }
grep -Fq 'action:   dry-run' "$tmp_dir/dry-run.txt"
grep -Fq 'bootstrap flow complete' "$tmp_dir/dry-run.txt"
grep -Fq 'installer complete (run id: smoke-dry-run)' "$tmp_dir/dry-run.txt"

# Interactive screens under a real pseudo-terminal (regression: the menu once tested -t 1
# inside $(...) and silently fell back to defaults).
if command -v expect >/dev/null 2>&1; then
  cat > "$tmp_dir/menu.exp" <<'EXP'
set timeout 20
spawn ./install.sh
expect "Choice \\\[Enter\\\]: " { send "c\r" }
expect "Choose 1-3 \\\[" { send "3\r" }
expect "Choose 1-4 \\\[dry-run\\\]: " { send "3\r" }
expect eof
EXP
  expect "$tmp_dir/menu.exp" | tr -d '\r' > "$tmp_dir/menu.txt"
  grep -Fq 'host:     cluster' "$tmp_dir/menu.txt"
  grep -Fq 'action:   plan-only' "$tmp_dir/menu.txt"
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
  echo '[WARN] expect not installed; skipped the interactive screen checks' >&2
fi

# get.sh clones the repo and hands over to install.sh, both as `bash -c "$(curl ...)"` and
# as `curl ... | bash`. A local snapshot stands in for GitHub; plan-only changes nothing.
src="$tmp_dir/get-src"
mkdir -p "$src"
git ls-files -co --exclude-standard | while IFS= read -r f; do [[ -f "$f" ]] && printf '%s\n' "$f"; done \
  | rsync -a --files-from=- "$ROOT_DIR/" "$src/"
git -C "$src" init -q -b main
git -C "$src" add -A
git -C "$src" -c user.name=smoke -c user.email=smoke@example.invalid -c commit.gpgsign=false commit -qm snapshot
get_env=(WB_REPO_URL="$src" WB_INSTALL_ACTION=plan-only WB_INSTALL_HOSTCLASS=laptop-mac)
env "${get_env[@]}" WB_DIR="$tmp_dir/get-a/terminal" bash -c "$(cat "$ROOT_DIR/get.sh")" < /dev/null > "$tmp_dir/get-a.txt" 2>&1
[[ -d "$tmp_dir/get-a/terminal/.git" ]] || { echo "get.sh (bash -c) did not clone" >&2; exit 1; }
grep -Fq 'plan rendered; no changes made' "$tmp_dir/get-a.txt" || { cat "$tmp_dir/get-a.txt" >&2; exit 1; }
env "${get_env[@]}" WB_DIR="$tmp_dir/get-b/terminal" bash < "$ROOT_DIR/get.sh" > "$tmp_dir/get-b.txt" 2>&1
[[ -d "$tmp_dir/get-b/terminal/.git" ]] || { echo "get.sh (piped) did not clone" >&2; exit 1; }
grep -Fq 'plan rendered; no changes made' "$tmp_dir/get-b.txt"
env "${get_env[@]}" WB_DIR="$tmp_dir/get-a/terminal" bash -c "$(cat "$ROOT_DIR/get.sh")" < /dev/null > "$tmp_dir/get-c.txt" 2>&1
grep -Fq 'using the existing checkout' "$tmp_dir/get-c.txt"

echo '[OK] installer smoke checks passed'

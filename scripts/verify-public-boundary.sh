#!/usr/bin/env bash
# Public/private boundary check. This repo is public; personal hosts, users, addresses,
# private repo URLs and personal agent trust text live in the private layer
# (~/.config/terminal-private, see scripts/lib/private.sh). Fails when a file git would
# publish (tracked, or untracked and not ignored):
#   1. contains a value from the local private layer: an ssh Host alias, HostName or User,
#      a private repo's owner/name, or a trust-text line that is not also in the public data
#      (skipped when this machine has no private layer, e.g. CI);
#   2. carries an ssh HostName/User directive (other than the public github entry) or an
#      IPv4 address literal outside the allowlist.
# Findings name the file and a 3-character prefix, never the whole value.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"
cd "$ROOT_DIR"

WB_BOUNDARY_PRIVATE_DIR="${WB_BOUNDARY_PRIVATE_DIR:-$WB_PRIVATE_DIR}"
work="$(mktemp -d "${TMPDIR:-/tmp}/wb-boundary.XXXXXX")"
chmod 700 "$work"
trap 'rm -rf "$work"' EXIT

files="$work/files"
git ls-files -co --exclude-standard -z | while IFS= read -r -d '' f; do
  [[ -f "$f" ]] && LC_ALL=C grep -Iq . "$f" 2>/dev/null && printf '%s\n' "$f"
done > "$files"

failures=0
report() { error "public-boundary: $1"; failures=$((failures + 1)); }

# 1. Values from the private layer (word match for ssh tokens, literal for the rest).
if [[ -d "$WB_BOUNDARY_PRIVATE_DIR" ]]; then
  python3 - "$WB_BOUNDARY_PRIVATE_DIR" "$ROOT_DIR/home/.chezmoidata/agents.json" "$work" <<'PY'
import glob, json, os, sys
priv, public_agents, work = sys.argv[1], sys.argv[2], sys.argv[3]
# The public repo owner's handle (also the macOS user name) is public by definition.
generic = {"*", "git", "github", "github.com", "ubuntu", "root", "localhost", "alansynn"}
words = set()
for path in glob.glob(os.path.join(priv, "ssh", "*.conf")):
    for line in open(path, encoding="utf-8", errors="replace"):
        parts = line.split()
        if len(parts) >= 2 and parts[0].lower() in ("host", "hostname", "user"):
            for value in parts[1:]:
                if not any(c in value for c in "*?!") and value.lower() not in generic and len(value) >= 4:
                    words.add(value)
literals = set()
data_path = os.path.join(priv, "data.json")
if os.path.exists(data_path):
    data = json.load(open(data_path))
    for repo in data.get("repos", []):
        url = repo.get("url", "")
        slug = url.split("github.com", 1)[-1].lstrip(":/") if "github.com" in url else url
        slug = slug[:-4] if slug.endswith(".git") else slug
        if slug:
            literals.add(slug)
    public_lines = set()
    for texts in json.load(open(public_agents))["agents"]["claude"]["automode_environment"].values():
        public_lines.update(texts)
    for texts in data.get("claude", {}).get("automode_environment", {}).values():
        for line in texts:
            if line not in public_lines and len(line) >= 40:
                literals.add(line)
open(os.path.join(work, "words"), "w").write("\n".join(sorted(words)) + ("\n" if words else ""))
open(os.path.join(work, "literals"), "w").write("\n".join(sorted(literals)) + ("\n" if literals else ""))
PY
  while IFS= read -r f; do
    if [[ -s "$work/words" ]]; then
      while IFS= read -r hit; do
        report "$f: private ssh value '${hit:0:3}…'"
      done < <(LC_ALL=C grep -owF -f "$work/words" "$f" 2>/dev/null | sort -u)
    fi
    if [[ -s "$work/literals" ]]; then
      while IFS= read -r hit; do
        report "$f: private-layer text '${hit:0:3}…'"
      done < <(LC_ALL=C grep -oF -f "$work/literals" "$f" 2>/dev/null | sort -u)
    fi
  done < "$files"
  info "checked $(wc -l < "$files" | tr -d ' ') publishable files against the private layer ($(wc -l < "$work/words" | tr -d ' ') ssh values, $(wc -l < "$work/literals" | tr -d ' ') other values)"
else
  info "no private layer on this machine: value check skipped (structural checks still run)"
fi

# 2. Structural: ssh routing directives and address literals.
while IFS= read -r f; do
  while IFS= read -r line; do
    case "$line" in
      *[Hh]ost[Nn]ame*github.com*|*[Uu]ser*git) continue ;;
    esac
    report "$f: ssh directive '${line:0:12}…' (ssh host data belongs in the private layer)"
  done < <(LC_ALL=C grep -E '^[[:space:]]*(HostName|User)[[:space:]]+[^[:space:]{]' "$f" 2>/dev/null || true)
  while IFS= read -r ip; do
    # Loopback, wildcard, broadcast, and 1.2.3.N, the usual example (a version in .github/scripts).
    case "$ip" in 127.0.0.1|0.0.0.0|255.255.255.255|1.2.3.*) continue ;; esac
    report "$f: IPv4 literal '${ip%%.*}.…'"
  done < <(LC_ALL=C grep -oE '(^|[^0-9.])([0-9]{1,3}\.){3}[0-9]{1,3}([^0-9.]|$)' "$f" 2>/dev/null \
            | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | sort -u || true)
done < "$files"

if [[ "$failures" -gt 0 ]]; then
  die "public boundary check failed with $failures finding(s)"
fi
success "public boundary check passed"

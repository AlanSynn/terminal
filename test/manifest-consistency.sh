#!/usr/bin/env bash
# Shape checks for every install and backup manifest (no network, nothing installed).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"

python3 - "$ROOT_DIR" <<'PY'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
pk = root / "packages"
problems = []

def brew_entries(path):
    out = []
    for n, line in enumerate(path.read_text().splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        m = re.match(r'^(tap|brew|cask|mas|vscode|uv|npm|cargo|go)\s+"([^"]+)"', line)
        if not m:
            problems.append("%s:%d: not a Brewfile entry: %s" % (path.name, n, line))
            continue
        out.append(m.groups())
    dupes = {e for e in out if out.count(e) > 1}
    if dupes:
        problems.append("%s: duplicate entries %s" % (path.name, sorted(dupes)))
    return set(out)

essentials = brew_entries(pk / "Brewfile")
if (pk / "Brewfile.apps").exists():
    overlap = essentials & brew_entries(pk / "Brewfile.apps")
    if overlap:
        problems.append("Brewfile.apps repeats essentials: %s" % sorted(overlap))
if any(e == ("tap", "homebrew/bundle") for e in essentials):
    problems.append("Brewfile taps homebrew/bundle (deprecated; bundle is built in)")

apt = [l.strip() for l in (pk / "apt.txt").read_text().splitlines() if l.strip() and not l.startswith("#")]
if len(apt) != len(set(apt)):
    problems.append("apt.txt has duplicates")

v = json.loads((pk / "versions.json").read_text())
hexlen = {"sha256": 64, "sha512": 128}
platforms = {"linux-x86_64", "linux-aarch64", "darwin-x86_64", "darwin-arm64"}

def check_assets(where, e):
    for plat in e.get("assets", {}):
        if plat not in platforms:
            problems.append("versions.json %s: unknown platform %s" % (where, plat))
        d = e.get("digests", {}).get(plat, "")
        algo, _, h = d.partition(":")
        if algo not in hexlen or not re.fullmatch(r"[0-9a-f]{%d}" % hexlen.get(algo, 0), h):
            problems.append("versions.json %s: bad digest for %s" % (where, plat))

for group in ("binaries", "apps"):
    for name, e in v[group].items():
        for k in ("base" if "base" in e else "repo", "tag", "version", "assets", "checksums", "digests"):
            if not e.get(k):
                problems.append("versions.json %s.%s: missing %s (run just bump)" % (group, name, k))
        check_assets("%s.%s" % (group, name), e)
        if group == "binaries" and not e.get("bins"):
            problems.append("versions.json binaries.%s: no bins" % name)
for name, e in v["agents"].items():
    needed = ("command", "bin", "version", "assets", "digests") if e.get("style") == "binary" else ("command", "installer", "style")
    for k in needed:
        if not e.get(k):
            problems.append("versions.json agents.%s: missing %s" % (name, k))
    if e.get("style") == "binary":
        check_assets("agents." + name, e)
        if not all(u.startswith("https://") for u in e.get("assets", {}).values()):
            problems.append("versions.json agents.%s: assets must be https URLs" % name)
    if e.get("style") != "none" and not re.match(r"^\d+\.\d+\.\d+", e.get("version", "")):
        problems.append("versions.json agents.%s: no pinned version" % name)
# Intel Macs get no Homebrew bottles, so each essential formula needs a pinned darwin-x86_64
# binary; git comes with the Command Line Tools.
pinned_intel = {n for n, e in v["binaries"].items() if "darwin-x86_64" in e.get("assets", {})}
for kind, name in sorted(essentials):
    if kind == "brew" and name not in pinned_intel | {"git"}:
        problems.append("Brewfile: %s has no Intel Mac path (pin a darwin-x86_64 binary in versions.json)" % name)
for name, e in v["git"].items():
    if not re.fullmatch(r"[0-9a-f]{40}", e.get("commit", "")) or e.get("track") not in ("tag", "head"):
        problems.append("versions.json git.%s: needs track tag|head and a 40-hex commit" % name)

for n, line in enumerate((pk / "orca-plugins.txt").read_text().splitlines(), 1):
    if line.strip() and not line.startswith("#") and not re.fullmatch(r"[\w.-]+\.[\w.-]+ (official|community)", line.strip()):
        problems.append("orca-plugins.txt:%d: expected '<publisher.plugin> official|community'" % n)

data = json.loads((root / "backup" / "user-dirs.json").read_text())
assert data["tool"] == "rsync" and data["defaultDelete"] is False
ids = set()
for item in data["sets"]:
    if item["id"] in ids:
        problems.append("backup: duplicate id %s" % item["id"])
    ids.add(item["id"])
    if item["dest"].startswith("/") or ".." in pathlib.PurePosixPath(item["dest"]).parts or not item["platforms"]:
        problems.append("backup: unsafe or incomplete set %s" % item["id"])
    for exclude in item.get("excludeFiles", []):
        if not (root / "backup" / "excludes" / exclude).is_file():
            problems.append("backup: missing exclude file %s" % exclude)

for p in problems:
    print("[ERROR] " + p)
sys.exit(1 if problems else 0)
PY
success "manifest consistency checks passed"

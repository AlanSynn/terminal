#!/usr/bin/env bash
# Orca settings seeding, end to end: in a fresh Ubuntu container, install the pinned Orca
# server, let scripts/orca.sh seed captured settings (a dummy fixture), start Orca once and
# check its database took them. Orca has no settings command, so this is the check that its
# first-start import still works after `just bump`. Needs Docker and network.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1 || die "Docker is not running"

work="$(mktemp -d "${TMPDIR:-/tmp}/wb-orca-seed.XXXXXX")"
trap 'rm -rf "$work"' EXIT
cat > "$work/inside.sh" <<'INSIDE'
set -u
apt-get update -qq >/dev/null && apt-get install -y -qq python3 curl ca-certificates sqlite3 >/dev/null 2>&1
arch=x86_64; [[ "$(uname -m)" == aarch64 ]] && arch=aarch64
python3 /repo/scripts/versions.py fetch apps.orca-server "linux-$arch" /tmp/server.tgz >/dev/null || exit 1
mkdir -p ~/.local/opt/orca-server && tar -xzf /tmp/server.tgz -C ~/.local/opt/orca-server --strip-components=1
mkdir -p ~/.config/terminal-private/orca
printf '{"terminalFontFamily": "Fixture Mono", "terminalFontSize": 17, "theme": "light"}\n' > ~/.config/terminal-private/orca/settings.json
WB_WORKSPACE_ROOT=/root/Workspace bash /repo/scripts/orca.sh setup || exit 1
timeout 25 ~/.local/opt/orca-server/bin/orca-ide serve --no-pairing --port 47999 > /tmp/serve.log 2>&1
got="$(sqlite3 ~/.config/orca/profiles/local-default/profile-state.db \
  "select json_extract(payload,'$.terminalFontFamily')||'|'||json_extract(payload,'$.terminalFontSize')||'|'||json_extract(payload,'$.workspaceDir') from profile_state_documents where domain='settings'")"
echo "settings in Orca's database: $got"
[[ "$got" == "Fixture Mono|17|/root/Workspace" ]] || { tail -20 /tmp/serve.log; exit 1; }
# A second setup must leave an existing profile alone.
bash /repo/scripts/orca.sh setup | grep -q 'seeded' && { echo "seeded an existing profile"; exit 1; }
exit 0
INSIDE
docker run --rm -v "$ROOT_DIR:/repo:ro" -v "$work/inside.sh:/inside.sh:ro" ubuntu:24.04 bash /inside.sh
success "Orca took the seeded settings on its first start"

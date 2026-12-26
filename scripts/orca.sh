#!/usr/bin/env bash
# Orca (stablyai): the desktop app on laptops, its plugins, skills and settings, and the
# headless server for a machine that should keep agents running for other devices.
#
#   scripts/orca.sh install          laptops: the pinned app (packages/versions.json) if missing
#   scripts/orca.sh setup            plugins from packages/orca-plugins.txt, Orca skills,
#                                    settings from the private layer (see below)
#   scripts/orca.sh capture          this machine -> repo: plugin list (public), settings
#                                    (private layer); keybindings are a chezmoi file
#   scripts/orca.sh settings-diff    captured settings that differ here (names and values)
#   scripts/orca.sh serve [--dry-run]   on the server itself: run `orca serve` as a user
#                                    service bound to this machine's Tailscale address
#   scripts/orca.sh pair HOST [NAME] on a client: pair this Orca with HOST's server over ssh
#
# Settings: Orca keeps them in its own database and has no command to set them. Captured
# settings (secrets, accounts, ids and paths removed) live in the private layer as
# orca/settings.json. A fresh install gets them seeded before Orca's first start; an
# existing install is only compared (settings-diff), never edited behind Orca's back.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/os.sh
. "$ROOT_DIR/scripts/lib/os.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

PLUGINS="$ROOT_DIR/packages/orca-plugins.txt"
PRIVATE_SETTINGS="$WB_PRIVATE_DIR/orca/settings.json"
PORT="${WB_ORCA_PORT:-6768}"

orca_bin() {
  local c
  for c in orca orca-ide; do command -v "$c" >/dev/null 2>&1 && { command -v "$c"; return 0; }; done
  for c in /Applications/Orca.app/Contents/Resources/bin/orca "$HOME/Applications/Orca.app/Contents/Resources/bin/orca" \
           /opt/orca-server/bin/orca-ide "$HOME/.local/opt/orca-server/bin/orca-ide"; do
    [[ -x "$c" ]] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}

orca_data_root() {
  if is_macos; then printf '%s\n' "$HOME/Library/Application Support/orca"; else printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/orca"; fi
}

# On a Mac the app puts `orca` on PATH only from a button in its settings.
link_command() {
  local app
  is_macos && [[ ! -e /usr/local/bin/orca ]] || return 0
  for app in /Applications/Orca.app "$HOME/Applications/Orca.app"; do
    [[ -x "$app/Contents/Resources/bin/orca" ]] || continue
    run_or_echo mkdir -p "$HOME/.local/bin"
    run_or_echo ln -sfn "$app/Contents/Resources/bin/orca" "$HOME/.local/bin/orca"
    return 0
  done
}

cmd_install() {
  if orca_bin >/dev/null; then
    success "Orca present: $(orca_bin)"
    link_command
    seed_settings
    return 0
  fi
  local platform version tmp
  version="$(python3 "$ROOT_DIR/scripts/versions.py" get apps.orca.version)"
  case "$(detect_os)/$(detect_arch)" in
    darwin/arm64) platform=darwin-arm64 ;;
    darwin/amd64) platform=darwin-x86_64 ;;
    linux/amd64) platform=linux-x86_64 ;;
    linux/arm64) platform=linux-aarch64 ;;
    *) warn "no Orca build for $(detect_os)/$(detect_arch)"; return 0 ;;
  esac
  if is_dry_run; then
    printf '[dry-run] install Orca %s (%s) from its pinned, verified release asset\n' "$version" "$platform"
    return 0
  fi
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' RETURN
  if is_macos; then
    python3 "$ROOT_DIR/scripts/versions.py" fetch apps.orca "$platform" "$tmp/orca.zip"
    ditto -x -k "$tmp/orca.zip" "$tmp/app"
    local dest=/Applications
    [[ -w "$dest" ]] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
    rm -rf "$dest/Orca.app"
    mv "$tmp/app/Orca.app" "$dest/Orca.app"
    link_command
    success "Orca $version installed in $dest (it updates itself from here on)"
  else
    python3 "$ROOT_DIR/scripts/versions.py" fetch apps.orca "$platform" "$tmp/orca.deb"
    chmod 644 "$tmp/orca.deb"
    sudo apt-get install -y "$tmp/orca.deb"
    success "Orca $version installed (orca-ide)"
  fi
  seed_settings   # before anything starts Orca: it imports these only into a new profile
}

cmd_setup() {
  local orca
  orca="$(orca_bin)" || { warn "Orca is not installed; skipping its plugins and skills"; return 0; }
  seed_settings
  if is_dry_run; then
    printf '[dry-run] %s skills update --all; install plugins from %s\n' "$orca" "${PLUGINS#"$ROOT_DIR"/}"
    return 0
  fi
  if "$orca" skills update --all >/dev/null 2>&1; then
    success "Orca skills up to date"
  else
    info "Orca skills not updated (Orca not running yet?); 'just orca' later"
  fi
  local installed key catalog rc out
  installed="$("$orca" plugin list --json 2>/dev/null | python3 -c 'import json,sys
try: print("\n".join(p["pluginKey"] for p in json.load(sys.stdin)["result"]["plugins"]))
except Exception: pass' || true)"
  [[ -n "$installed" ]] || { info "Orca is not running; plugins are installed the next time ('just orca')"; return 0; }
  while read -r key catalog; do
    [[ -z "$key" || "$key" == \#* ]] && continue
    grep -qx "$key" <<< "$installed" && continue
    set +e
    out="$("$orca" plugin install "$key" --catalog "${catalog:-official}" --json 2>&1)"; rc=$?
    set -e
    case "$rc" in
      0) success "Orca plugin $key installed" ;;
      3) warn "Orca plugin $key runs code and needs your approval: $orca plugin install $key --catalog ${catalog:-official} (then --approve as it prints)" ;;
      *) warn "Orca plugin $key not installed: $(printf '%s' "$out" | tail -n1 | cut -c1-120)" ;;
    esac
  done < "$PLUGINS"
}

# Settings that are about this person's taste, not identity or state. Everything matching
# the patterns below stays out of the capture (it is also kept out of the private repo).
settings_filter_py='
import json, re, sys
DROP_RE = re.compile(r"(key|token|cookie|secret|password|credential|auth|account|session|Ids?$|IdsBy|Migrated|Defaulted|ForAllUsers|Prompted|Dismissed|telemetry)", re.I)
DROP = {"machineName", "workspaceDir", "workspaceDirHistory", "floatingTerminalCwd",
        "floatingTerminalTrustedCwds", "githubProjects", "devPluginPaths", "httpProxyUrl",
        "httpProxyBypassRules", "androidSdkPath", "mobilePairingCustomAddress",
        "mobilePairingCustomAddresses", "pluginConsents", "prBotAuthorOverrides",
        "defaultRepoSelection", "defaultLinearTeamSelection", "mobileEmulatorDefaultDeviceUdid",
        "localAccountWslDistro", "terminalWindowsWslDistro", "minimaxEndpoint", "minimaxUsageModels",
        "agentDefaultEnv"}
def keep(settings):
    return {k: v for k, v in sorted(settings.items()) if k not in DROP and not DROP_RE.search(k)}
'

profile_db() { printf '%s\n' "$(orca_data_root)/profiles/local-default/profile-state.db"; }

# Print this machine's Orca settings JSON. Read from a copy: SQLite cannot open Orca's WAL
# database read-only while Orca has it closed, and nothing here may write to the original.
current_settings() {
  local db f tmp rc=0
  db="$(profile_db)"
  tmp="$(mktemp -d)"
  for f in "$db" "$db-wal"; do
    if [[ -f "$f" ]]; then cp "$f" "$tmp/"; fi
  done
  sqlite3 "$tmp/profile-state.db" "select payload from profile_state_documents where domain='settings'" || rc=1
  rm -rf "$tmp"
  return "$rc"
}

cmd_capture() {
  local orca
  orca="$(orca_bin)" || die "Orca is not installed here"
  # shellcheck disable=SC2016  # Python source; the backticks are text
  "$orca" plugin list --json 2>/dev/null | python3 -c '
import json, sys
plugins = json.load(sys.stdin)["result"]["plugins"]
print("# Orca plugins to install on every laptop: <plugin> <catalog>. Refreshed by `just capture`")
print("# (bundled and disabled plugins are left out). Plugins that run code need a one-time")
print("# approval in Orca; setup prints the command.")
for p in sorted(plugins, key=lambda p: p["pluginKey"]):
    if p.get("bundled") or p.get("status") == "disabled":
        continue
    ref = p.get("source", {}).get("reference", "")
    print(p["pluginKey"], "community" if "community" in ref else "official")
' > "$PLUGINS.tmp" && mv "$PLUGINS.tmp" "$PLUGINS"
  success "plugins: $(grep -cv '^#' "$PLUGINS") in ${PLUGINS#"$ROOT_DIR"/}"
  local json
  [[ -f "$(profile_db)" ]] || { warn "no Orca profile database here; settings not captured"; return 0; }
  json="$(current_settings)" || die "could not read the settings in $(profile_db)"
  [[ -d "$WB_PRIVATE_DIR/.git" ]] || { warn "no private layer clone; Orca settings not captured (just private)"; return 0; }
  (umask 077; mkdir -p "$(dirname "$PRIVATE_SETTINGS")")
  printf '%s' "$json" | python3 -c "$settings_filter_py"'
s = keep(json.load(sys.stdin))
json.dump(s, open(sys.argv[1], "w"), indent=2, sort_keys=True); open(sys.argv[1], "a").write("\n")
print("[OK] settings: %d captured into the private layer (orca/settings.json)" % len(s))' "$PRIVATE_SETTINGS"
  chmod 600 "$PRIVATE_SETTINGS"
  info "commit and push the private layer to share it: git -C ${WB_PRIVATE_DIR/#$HOME/~} add -A && git -C ${WB_PRIVATE_DIR/#$HOME/~} commit -m 'Orca settings' && git -C ${WB_PRIVATE_DIR/#$HOME/~} push"
}

cmd_settings_diff() {
  [[ -f "$PRIVATE_SETTINGS" ]] || { info "no captured Orca settings in the private layer"; return 0; }
  local json
  [[ -f "$(profile_db)" ]] || { info "Orca has no profile here yet; settings are seeded on first setup"; return 0; }
  json="$(current_settings)" || die "could not read the settings in $(profile_db)"
  printf '%s' "$json" | python3 -c "$settings_filter_py"'
here = keep(json.load(sys.stdin)); want = json.load(open(sys.argv[1]))
diff = [k for k in want if here.get(k) != want[k]]
for k in diff:
    print("%s: %s -> %s" % (k, json.dumps(here.get(k))[:50], json.dumps(want[k])[:50]))
print("[OK] Orca settings match the captured ones" if not diff else
      "[INFO] %d Orca setting(s) differ; change them in Orca Settings (Orca owns its database)" % len(diff))' "$PRIVATE_SETTINGS"
}

# A fresh install reads a legacy orca-data.json on its first start and moves it into its
# database; that is the only supported way in, so it is used only before Orca ever ran.
seed_settings() {
  local root profile
  root="$(orca_data_root)"; profile="$root/profiles/local-default"
  [[ -f "$PRIVATE_SETTINGS" ]] || return 0
  if [[ -e "$profile/profile-state.db" || -e "$profile/profile-state.db.authority" || -e "$profile/orca-data.json" ]]; then
    return 0
  fi
  if is_dry_run; then
    printf '[dry-run] seed Orca settings from the private layer into %s\n' "${profile/#$HOME/~}"
    return 0
  fi
  (umask 077; mkdir -p "$profile")
  python3 - "$PRIVATE_SETTINGS" "$profile/orca-data.json" "${WB_WORKSPACE_ROOT:-$HOME/Workspace}" <<'PY'
import json, sys
settings = json.load(open(sys.argv[1]))
settings["workspaceDir"] = sys.argv[3]
json.dump({"schemaVersion": 1, "settings": settings}, open(sys.argv[2], "w"), indent=2)
PY
  success "Orca settings seeded for its first start (${profile/#$HOME/~}/orca-data.json)"
}

tailnet_address() {  # print "ip dnsname" of this machine on the tailnet
  command -v tailscale >/dev/null 2>&1 || return 1
  tailscale status --json 2>/dev/null | python3 -c '
import json, sys
s = json.load(sys.stdin)["Self"]
ips = [i for i in s.get("TailscaleIPs", []) if "." in i]
print(ips[0] if ips else "", s.get("DNSName", "").rstrip("."))'
}

cmd_serve() {
  local dry="" orca ip name
  [[ "${1:-}" == "--dry-run" ]] && dry="--dry-run"
  read -r ip name < <(tailnet_address) || true
  [[ -n "${ip:-}" ]] || die "this machine is not on the tailnet; run 'just tailscale' first"
  if ! orca="$(orca_bin)"; then
    is_linux || die "install Orca first (just orca-install)"
    install_server
    orca="$(orca_bin)" || die "Orca server not found after install"
  fi
  "$orca" serve service install --port "$PORT" --bind "$ip" --pairing-address "${name:-$ip}" --refuse-public $dry
  if is_linux && [[ -z "$dry" ]] && command -v loginctl >/dev/null 2>&1; then
    loginctl show-user "$(id -un)" -p Linger 2>/dev/null | grep -q 'yes' \
      || warn "the service stops at logout until lingering is on: sudo loginctl enable-linger $(id -un)"
  fi
  [[ -n "$dry" ]] || success "Orca serves on $name:$PORT for your tailnet only; pair a client with: just orca-pair $(hostname -s)"
}

install_server() {  # Linux server without the desktop app: pinned headless build
  local platform dest="$HOME/.local/opt/orca-server" tmp
  case "$(detect_arch)" in amd64) platform=linux-x86_64 ;; arm64) platform=linux-aarch64 ;; *) die "unsupported arch" ;; esac
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' RETURN
  python3 "$ROOT_DIR/scripts/versions.py" fetch apps.orca-server "$platform" "$tmp/server.tgz"
  rm -rf "$dest.new"; mkdir -p "$dest.new"
  tar -xzf "$tmp/server.tgz" -C "$dest.new" --strip-components=1
  rm -rf "$dest"; mv "$dest.new" "$dest"
  success "Orca server installed in ${dest/#$HOME/~}"
}

cmd_pair() {
  local host="${1:?usage: scripts/orca.sh pair HOST [NAME]}" name="${2:-$1}" orca link
  orca="$(orca_bin)" || die "Orca is not installed here"
  # The access link is a credential: it goes from the server straight into Orca, never to
  # the screen or a file.
  link="$(ssh -o BatchMode=yes "$host" 'cd ~/Workspace/terminal 2>/dev/null && scripts/orca.sh pair-offer' \
    | python3 -c 'import re,sys; m=re.search(r"orca://pair\?[^\s\"]+", sys.stdin.read()); print(m.group(0) if m else "")')"
  [[ -n "$link" ]] || die "no pairing offer from $host (is 'just orca-serve' set up there?)"
  "$orca" environment add --name "$name" --pairing-code "$link" >/dev/null
  success "paired with $host as '$name' (Settings > Remote Orca Servers)"
}

cmd_pair_offer() {  # on the server: print an access link for its tailnet address
  local orca ip name
  orca="$(orca_bin)" || die "Orca is not installed here"
  read -r ip name < <(tailnet_address) || die "not on the tailnet"
  "$orca" pair --address "${name:-$ip}" --json
}

case "${1:-}" in
  install) cmd_install ;;
  setup) cmd_setup ;;
  capture) cmd_capture ;;
  settings-diff) cmd_settings_diff ;;
  serve) shift; cmd_serve "${1:-}" ;;
  pair) shift; cmd_pair "$@" ;;
  pair-offer) cmd_pair_offer ;;
  -h|--help|"") sed -n '2,20p' "$0" ;;
  *) die "unknown command: $1" ;;
esac

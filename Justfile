set shell := ["bash", "-uc"]
set positional-arguments

# Set up or update this machine (the same as the one-line command)
[group('setup')]
default:
    @./install.sh

# Pull the repo, set up again, upgrade packages and fast-forward coresearch
[group('setup')]
update:
    git pull --ff-only
    ./bootstrap.sh --yes --upgrade

# Show every setup step for this machine; nothing changes
[group('setup')]
preview:
    ./bootstrap.sh --dry-run

# Check the tools a new login shell sees
[group('setup')]
doctor:
    scripts/doctor.sh

# Install the optional macOS set (packages/Brewfile.apps)
[group('setup')]
apps:
    scripts/install-packages.sh --apps

# Install missing agent CLIs (claude, codex, opencode, pi, agy)
[group('setup')]
agent-clis:
    scripts/install-agent-clis.sh

# Reinstall the agent layer (coresearch, private skill repos)
[group('setup')]
agents:
    scripts/agent-layer.sh

# Copy this Mac's state into the repo: macos | apps | orca | dotfiles | all
[group('capture')]
capture part="all":
    scripts/capture.sh {{part}}

# Dotfiles that differ from the repo (status letters, no values)
[group('capture')]
drift:
    chezmoi status --source . --exclude externals,scripts || true

# Dotfile diff, secret-shaped values redacted
[group('capture')]
chezmoi-diff:
    chezmoi diff --source . --exclude externals | (. scripts/lib/redact.sh; redact_stream) || true

# macOS preferences that differ from the repo
[group('capture')]
macos-diff:
    scripts/macos-defaults.py diff

# Pinned versions (packages/versions.json)
[group('versions')]
versions:
    scripts/versions.py show

# Move pins to their newest releases (all, or the named ones); then test and commit
[group('versions')]
bump *names:
    scripts/versions.py bump {{names}}

# Install Tailscale if needed, log in, check the tailnet
[group('tailscale & orca')]
tailscale:
    scripts/tailscale.sh up

# Tailscale state and this machine's tailnet name
[group('tailscale & orca')]
tailscale-status:
    scripts/tailscale.sh status

# Orca plugins, skills and (on a fresh install) settings
[group('tailscale & orca')]
orca:
    scripts/orca.sh setup

# Install the pinned Orca app if it is missing
[group('tailscale & orca')]
orca-install:
    scripts/orca.sh install

# Captured Orca settings that differ here
[group('tailscale & orca')]
orca-diff:
    scripts/orca.sh settings-diff

# On a server: serve Orca on this machine's tailnet address
[group('tailscale & orca')]
orca-serve:
    scripts/orca.sh serve

# On a client: pair this Orca with HOST's server over ssh
[group('tailscale & orca')]
orca-pair HOST NAME="":
    scripts/orca.sh pair '{{HOST}}' {{NAME}}

# Set up or update a cluster account from this laptop
[group('cluster & private layer')]
cluster HOST:
    scripts/cluster-setup.sh {{HOST}}

# Fetch the private layer (needs GitHub access)
[group('cluster & private layer')]
private:
    scripts/private-layer.sh pull

# Private layer status
[group('cluster & private layer')]
private-status:
    scripts/private-layer.sh status

# Copy the private layer's data.json to a cluster
[group('cluster & private layer')]
private-push HOST:
    scripts/private-layer.sh push {{HOST}}

# 1Password: app integration, SSH agent, GitHub key, references (no values)
[group('secrets')]
op-status:
    scripts/onepassword.sh status

# Create the GitHub SSH key in 1Password and register it (once)
[group('secrets')]
op-github-key:
    scripts/onepassword.sh github-key

# Store secrets from ~/.config/secrets/env in 1Password
[group('secrets')]
op-store-secrets:
    scripts/onepassword.sh store-secrets

# Fill ~/.config/secrets/env from 1Password
[group('secrets')]
secrets-pull:
    scripts/secrets.sh pull

# Copy ~/.config/secrets/env to a cluster account
[group('secrets')]
secrets-push HOST:
    scripts/secrets.sh push '{{HOST}}'

# Secrets file: names, modes, plaintext leftovers (never values)
[group('secrets')]
secrets-status:
    scripts/secrets.sh status

# Move plaintext secret exports out of ~/.zshenv and pi's mcp.json
[group('secrets')]
secrets-migrate:
    scripts/secrets.sh migrate

# Every check that needs no network or Docker (CI runs this)
[group('checks')]
verify: secret-scan public-boundary shell-syntax manifest-check backup-smoke installer-smoke render-matrix-offline

# Every host class rendered into an empty home, themes included (network)
[group('checks')]
render-matrix:
    test/render-matrix.sh

# Managed terminal files against this Mac's live home
[group('checks')]
terminal-parity:
    test/terminal-parity.sh

# The one-liner twice in a rootless Rocky 9 container (Docker, network)
[group('checks')]
cluster-e2e:
    test/cluster-e2e.sh

# The Ubuntu laptop preview in a container (Docker)
[group('checks')]
ubuntu-smoke:
    docker build -f test/docker/Dockerfile.ubuntu -t workstation-bootstrap-ubuntu-smoke .

# Orca imports seeded settings on first start (Docker, network)
[group('checks')]
orca-seed:
    test/orca-seed.sh

# Privacy review of tracked files and history (warnings)
[group('checks')]
public-audit:
    scripts/audit-public-readiness.sh --report

# Lint every shell script (warnings and errors; CI runs it)
[group('checks')]
shellcheck:
    if command -v shellcheck >/dev/null 2>&1; then shellcheck -S warning -x get.sh install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh; else echo "shellcheck not installed; skipping"; fi

# Preview a backup of the user folders to an external drive
[group('backup')]
backup-plan DRIVE:
    scripts/backup-user-dirs.sh --drive '{{DRIVE}}' --dry-run

# Back up the user folders to an external drive (marks the drive once)
[group('backup')]
backup-apply DRIVE:
    scripts/backup-user-dirs.sh --drive '{{DRIVE}}' --apply --init-marker

# Preview a restore from an external drive into a staging folder
[group('backup')]
restore-plan DRIVE:
    scripts/restore-user-dirs.sh --drive '{{DRIVE}}' --dry-run

# ---- parts of the checks above, and helpers ----------------------------------------

[private]
list:
    @just --list

[private]
secret-scan:
    scripts/verify-no-secrets.sh

[private]
public-boundary:
    scripts/verify-public-boundary.sh

[private]
public-audit-strict:
    scripts/audit-public-readiness.sh --strict

[private]
shell-syntax:
    for f in get.sh install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh; do bash -n "$f" || exit 1; done
    python3 -m py_compile scripts/*.py scripts/agents/*.py

[private]
manifest-check:
    test/manifest-consistency.sh

[private]
installer-smoke:
    test/installer-smoke.sh

[private]
render-matrix-offline:
    WB_RENDER_EXTERNALS=0 test/render-matrix.sh

[private]
backup-smoke:
    test/backup-plan-dry-run.sh

[private]
agents-dry-run:
    scripts/agent-layer.sh --dry-run

[private]
chezmoi-diff-full:
    chezmoi diff --source . | (. scripts/lib/redact.sh; redact_stream) || true

[private]
chezmoi-data:
    chezmoi data --source .

[private]
chezmoi-apply:
    chezmoi apply --source .

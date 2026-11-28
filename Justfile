set shell := ["bash", "-uc"]
set positional-arguments

# Set up or update this machine (the same as the one-line command)
default:
    @./install.sh

# Show commands
list:
    @just --list

# ---- daily use -------------------------------------------------------------------

# Pull the repo, then set up again and upgrade packages and agent CLIs
update:
    git pull --ff-only
    ./bootstrap.sh --yes --upgrade

# Preview every setup step for this machine; nothing changes
preview:
    ./bootstrap.sh --dry-run

# What this machine has, as a new login shell sees it
doctor:
    scripts/doctor.sh

# Copy this machine's state into the repo: macos | apps | orca | dotfiles (default: all)
capture part="all":
    scripts/capture.sh {{part}}

# Install the optional macOS set in packages/Brewfile.apps (apps, App Store, VS Code, tools)
apps:
    scripts/install-packages.sh --apps

# What chezmoi would change here, without values (status letters only)
drift:
    chezmoi status --source . --exclude externals,scripts || true

# ---- versions --------------------------------------------------------------------

# Pinned versions (packages/versions.json)
versions:
    scripts/versions.py show

# Move pins to the newest releases (all, or the named ones); then test and commit
bump *names:
    scripts/versions.py bump {{names}}

# Install agent CLIs that are missing (claude, codex, opencode, pi)
agent-clis:
    scripts/install-agent-clis.sh

# ---- network and Orca ------------------------------------------------------------

# Tailscale: install if needed, log in to the tailnet, apply its settings
tailscale:
    scripts/tailscale.sh up

tailscale-status:
    scripts/tailscale.sh status

# Orca plugins, skills and (on a fresh install) settings
orca:
    scripts/orca.sh setup

# Install the pinned Orca app if it is missing
orca-install:
    scripts/orca.sh install

# Captured Orca settings that differ on this machine
orca-diff:
    scripts/orca.sh settings-diff

# On a server: run Orca as a service on this machine's tailnet address
orca-serve:
    scripts/orca.sh serve

# On a client: pair this Orca with HOST's server over ssh
orca-pair HOST NAME="":
    scripts/orca.sh pair '{{HOST}}' {{NAME}}

# macOS preferences that differ from the repo
macos-diff:
    scripts/macos-defaults.py diff

# ---- private layer, 1Password, secrets, clusters ---------------------------------

# Set up or update a cluster account: push secrets + private data, run the installer there
cluster HOST:
    scripts/cluster-setup.sh {{HOST}}

# Private layer (AlanSynn/terminal-private): clone or fast-forward with GitHub auth
private:
    scripts/private-layer.sh pull

private-status:
    scripts/private-layer.sh status

# Copy the private layer's data.json to a cluster (no GitHub credential needed there)
private-push HOST:
    scripts/private-layer.sh push {{HOST}}

# 1Password: app integration, SSH agent, GitHub key and secret references (no values)
op-status:
    scripts/onepassword.sh status

# Create the GitHub SSH key in 1Password (once), write its public half, register it on GitHub
op-github-key:
    scripts/onepassword.sh github-key

# Copy secrets from ~/.config/secrets/env into 1Password and record op:// references privately
op-store-secrets:
    scripts/onepassword.sh store-secrets

# Secrets file status: names, modes, plaintext leftovers (never values)
secrets-status:
    scripts/secrets.sh status

# Move plaintext secret exports out of ~/.zshenv and the literal key out of pi mcp.json
secrets-migrate:
    scripts/secrets.sh migrate

# Fill ~/.config/secrets/env from the private layer's 1Password references
secrets-pull:
    scripts/secrets.sh pull

# Copy ~/.config/secrets/env to a cluster account over ssh
secrets-push HOST:
    scripts/secrets.sh push '{{HOST}}'

# Reconcile the agent layer (coresearch host install, private repos); safe to re-run
agents:
    scripts/agent-layer.sh

agents-dry-run:
    scripts/agent-layer.sh --dry-run

# ---- chezmoi ---------------------------------------------------------------------

chezmoi-data:
    chezmoi data --source .

# Dotfile diff without external archives (secret-shaped values redacted)
chezmoi-diff:
    chezmoi diff --source . --exclude externals | (. scripts/lib/redact.sh; redact_stream) || true

# Dotfile diff including external archives (secret-shaped values redacted)
chezmoi-diff-full:
    chezmoi diff --source . | (. scripts/lib/redact.sh; redact_stream) || true

chezmoi-apply:
    chezmoi apply --source .

# ---- checks ----------------------------------------------------------------------

# Every repo check that needs no network or Docker
verify: secret-scan public-boundary shell-syntax manifest-check backup-smoke installer-smoke render-matrix-offline

shell-syntax:
    bash -n get.sh install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh
    python3 -m py_compile scripts/*.py scripts/agents/*.py

shellcheck:
    if command -v shellcheck >/dev/null 2>&1; then shellcheck get.sh install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh; else echo "shellcheck not installed; skipping"; fi

# High-confidence secrets in tracked files
secret-scan:
    scripts/verify-no-secrets.sh

# Fail if a value from the local private layer appears in this public repo
public-boundary:
    scripts/verify-public-boundary.sh

# Privacy review of tracked content; findings are warnings
public-audit:
    scripts/audit-public-readiness.sh --report

public-audit-strict:
    scripts/audit-public-readiness.sh --strict

manifest-check:
    test/manifest-consistency.sh

installer-smoke:
    test/installer-smoke.sh

# Clean-home acceptance: every host class rendered into a temp HOME (downloads externals)
render-matrix:
    test/render-matrix.sh

render-matrix-offline:
    WB_RENDER_EXTERNALS=0 test/render-matrix.sh

# Managed terminal dotfiles against this Mac's live home
terminal-parity:
    test/terminal-parity.sh

# From scratch: the one-liner twice in a rootless Rocky 9 container (Docker, network)
cluster-e2e:
    test/cluster-e2e.sh

# Orca still imports seeded settings on first start (Docker, network; run after bumping Orca)
orca-seed:
    test/orca-seed.sh

# Ubuntu laptop preview in Docker
ubuntu-smoke:
    docker build -f test/docker/Dockerfile.ubuntu -t workstation-bootstrap-ubuntu-smoke .

# ---- external-drive backup --------------------------------------------------------

backup-smoke:
    test/backup-plan-dry-run.sh

# Dry-run important user directory backup to an external drive root
backup-plan DRIVE:
    scripts/backup-user-dirs.sh --drive '{{DRIVE}}' --dry-run

# Initialize marker and apply important user directory backup to an external drive root
backup-apply DRIVE:
    scripts/backup-user-dirs.sh --drive '{{DRIVE}}' --apply --init-marker

# Dry-run restoring user directory backup into a staging directory
restore-plan DRIVE:
    scripts/restore-user-dirs.sh --drive '{{DRIVE}}' --dry-run

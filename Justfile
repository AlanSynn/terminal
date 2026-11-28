set shell := ["bash", "-uc"]
set positional-arguments

# Run the friendly installer menu/wrapper
default:
    @./install.sh

# Show commands
list:
    @just --list

# Dry-run minimal bootstrap
bootstrap-dry-run:
    ./bootstrap.sh --dry-run --tier minimal

# Dry-run CLI bootstrap
bootstrap-cli-dry-run:
    ./bootstrap.sh --dry-run --tier cli

# Full bootstrap (non-dry-run)
bootstrap tier="cli":
    ./bootstrap.sh --tier {{tier}}

# Run the friendly installer menu/wrapper
install:
    @./install.sh

# Smoke-test the friendly installer wrapper
installer-smoke:
    test/installer-smoke.sh

# Run environment diagnostics
doctor:
    scripts/doctor.sh

# Audit current machine into inventories/current-machine
audit:
    scripts/audit-current-machine.sh


# Build inventory curation report
curate-inventory:
    scripts/curate-inventory.sh

# Audit current machine and build curation report
inventory: audit curate-inventory

# Verify scripts, manifests, backup plan, installer UX, and secret hygiene
verify: secret-scan public-boundary shell-syntax manifest-check backup-smoke private-risk-audit-self-test installer-smoke render-matrix-offline
    scripts/verify-new-machine.sh --tier ci

# Check shell syntax
shell-syntax:
    bash -n install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh
    python3 -m py_compile scripts/agents/merge_json.py scripts/agents/merge_toml.py

# Run shellcheck if available
shellcheck:
    if command -v shellcheck >/dev/null 2>&1; then shellcheck install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh; else echo "shellcheck not installed; skipping"; fi

# Scan repository for high-confidence secrets
secret-scan:
    scripts/verify-no-secrets.sh

# Preview sanitized import from old Init
import-init-dry-run:
    scripts/sanitize-import.sh --from /Users/alansynn/Workspace/src/github.com/AlanSynn/Init --dry-run

# Apply sanitized import from old Init
import-init:
    scripts/sanitize-import.sh --from /Users/alansynn/Workspace/src/github.com/AlanSynn/Init --apply

# Chezmoi data rendering
chezmoi-data:
    chezmoi data --source .

# Chezmoi diff without large external archive contents, non-fatal while repo is under construction
chezmoi-diff:
    chezmoi diff --source . --exclude externals | (. scripts/lib/redact.sh; redact_stream) || true

# Full chezmoi diff including external archives (secret-shaped values redacted)
chezmoi-diff-full:
    chezmoi diff --source . | (. scripts/lib/redact.sh; redact_stream) || true

# Apply dotfiles from this repo through chezmoi
chezmoi-apply:
    chezmoi apply --source .

# Apply dotfiles and run the chezmoi postinstall verification hook
chezmoi-apply-verify:
    CHEZMOI_VERIFY=1 chezmoi apply --source .

# Clean-home acceptance test: render every host class into a temp HOME (downloads externals)
render-matrix:
    test/render-matrix.sh

# Same, offline (no externals)
render-matrix-offline:
    WB_RENDER_EXTERNALS=0 test/render-matrix.sh

# Reconcile the agent layer (coresearch host install, private repos from the private layer); safe to re-run
agents:
    scripts/agent-layer.sh

# Preview the agent layer reconciliation
agents-dry-run:
    scripts/agent-layer.sh --dry-run

# Install missing agent CLIs (claude, codex, opencode, pi) with vendor installers
agent-clis:
    scripts/install-agent-clis.sh

# Secrets file status: names, modes, plaintext leftovers (never values)
# from-scratch acceptance: the one-liner twice in a rootless Rocky 9 container (Docker, network)
cluster-e2e:
    test/cluster-e2e.sh

# set up or update a cluster account in one go: push secrets + private data, run the installer there
cluster HOST:
    scripts/cluster-setup.sh {{HOST}}

# private layer (AlanSynn/terminal-private): clone or fast-forward with GitHub auth
private:
    scripts/private-layer.sh pull

private-status:
    scripts/private-layer.sh status

# copy the private layer's data.json to a cluster (no GitHub credential needed there)
private-push HOST:
    scripts/private-layer.sh push {{HOST}}

# fail if a value from the local private layer appears in this public repo
public-boundary:
    scripts/verify-public-boundary.sh

# 1Password: app integration, SSH agent, GitHub key and secret references (no values)
op-status:
    scripts/onepassword.sh status

# create the GitHub SSH key in 1Password (once), write its public half, register it on GitHub
op-github-key:
    scripts/onepassword.sh github-key

# copy secrets from ~/.config/secrets/env into 1Password and record op:// references privately
op-store-secrets:
    scripts/onepassword.sh store-secrets

secrets-status:
    scripts/secrets.sh status

# Move plaintext secret exports out of ~/.zshenv and the literal key out of pi mcp.json
secrets-migrate:
    scripts/secrets.sh migrate

# Fill ~/.config/secrets/env from 1Password references in ~/.config/secrets/refs
secrets-pull:
    scripts/secrets.sh pull

# Copy ~/.config/secrets/env to a cluster account over ssh
secrets-push HOST:
    scripts/secrets.sh push '{{HOST}}'

# What chezmoi would change here, without values (status letters only)
drift:
    chezmoi status --source . --exclude externals,scripts || true

# Check curated manifests and backup manifest consistency
manifest-check:
    test/manifest-consistency.sh

# Exercise dry-run user-data backup and restore safety checks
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

# Build Ubuntu Docker smoke image
ubuntu-smoke:
    docker build -f test/docker/Dockerfile.ubuntu -t workstation-bootstrap-ubuntu-smoke .

# Compare managed terminal dotfiles against the current Mac home directory
terminal-parity:
    test/terminal-parity.sh

# Audit whether tracked content is safe to publish publicly; privacy findings are warnings
public-audit:
    scripts/audit-public-readiness.sh --report

# Strict public audit; fails on privacy/public-surface findings too
public-audit-strict:
    scripts/audit-public-readiness.sh --strict

# Audit operational risks that matter even when the repo remains private
private-risk-audit:
    scripts/audit-private-risk.sh --report

# Run private-risk audit parser regression tests
private-risk-audit-self-test:
    scripts/audit-private-risk.sh --self-test

# Strict private risk audit; fails while HIGH operational risks remain
private-risk-audit-strict:
    scripts/audit-private-risk.sh --strict

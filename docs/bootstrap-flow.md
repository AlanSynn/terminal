# Bootstrap Flow

A new machine starts with `get.sh` (`/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"`), which clones this public repo (installing the Xcode Command Line Tools first on a fresh Mac), prints the commit it runs and hands the terminal to `./install.sh`; rerunning it fast-forwards a clean checkout. The first screen of `./install.sh` sets up everything for the detected machine with one Enter (`p` previews, `c` opens the detailed menu, `q` quits); with `WB_INSTALL_*` preselected or without a terminal it shows no screens (no terminal means preview unless `WB_INSTALL_ASSUME_YES=1`). For clusters, `just cluster HOST` on a laptop pushes the secrets file and the private `data.json` and runs `get.sh` there non-interactively. The friendly entrypoint is `./install.sh`; it presents an interface-first terminal menu, prints a run id plus planned flow, emits `[FLOW]` progress markers for wrapper phases, and wraps `./bootstrap.sh`, which remains the deterministic engine. The flow is intentionally staged so a fresh machine can start with one command, choose a safe dry-run/plan/apply action in the interface, see what will run, and then graduate to real install tiers. After a successful interactive preview, the wrapper offers to continue into the same apply plan so the human does not need to restart the installer.

## Tiers

- `minimal`: native prerequisites, Homebrew/Linuxbrew availability, common CLI manifest, chezmoi diff/apply, verification.
- `cli`: `minimal` plus shared Linuxbrew package layer and language tool manifests.
- `full`: `cli` plus macOS GUI casks, MAS apps, and explicit OS defaults.
- `ci`: dry-run/container-friendly validation path.

## Host classes

The first menu question is the host class (`docs/environment-architecture.md`): `laptop-mac`, `laptop-ubuntu` or
`cluster`. The wrapper detects a default; the engine takes `--hostclass` and exports `WB_HOSTCLASS`. `laptop-ubuntu`
requires a positively identified Ubuntu before apt/Linuxbrew run. A cluster also gets a site (`generic` or
`pace-phoenix`), detected from the filesystem.

## Order

1. `scripts/doctor.sh` reports OS, architecture, and tool availability.
2. Tools:
   - **Laptops**
     1. `scripts/install-system-packages.sh` handles macOS CLT or Ubuntu native prerequisites.
     2. `scripts/install-homebrew.sh` detects or installs Homebrew/Linuxbrew.
     3. `scripts/install-packages.sh` applies tier-aware Brewfiles and MAS apps. `brew bundle` is used as a built-in
        Homebrew command; the deprecated `homebrew/bundle` tap is intentionally absent. Bundle installs run with the
        no-upgrade path so existing machines do not look stuck in unrelated upgrades.
     4. `scripts/install-language-tools.sh` applies npm/bun/uv/cargo manifests for CLI/full/CI tiers.
     5. For the `full` tier, `scripts/install-vscode-extensions.sh` applies the VS Code extension manifest when the
        `code` CLI is available.
   - **Clusters (rootless)**: `scripts/install-userland.sh` installs pinned, sha256-verified chezmoi, starship and
     uv into `~/.local/bin` from `packages/userland-linux.txt`. No sudo, no Homebrew; system tmux, vim, git and bash
     are used.
3. For the `cli` and `full` tiers, `scripts/install-agent-clis.sh` installs missing `claude`, `codex`, `opencode` and
   `pi` through their vendor installers (`packages/agent-clis.txt`). Clusters get pinned versions and self-update off.
4. 1Password (laptops): `scripts/onepassword.sh unlock` waits, with instructions, until the app is signed in with its
   CLI integration and SSH agent on (or the person skips), then writes the public half of the 1Password GitHub key
   and checks GitHub accepts it, registering it once with gh if needed. The rest of the run uses the 1Password agent.
5. Private layer: on laptops `scripts/private-layer.sh pull` clones `AlanSynn/terminal-private` into
   `~/.config/terminal-private` when GitHub access works (gh login, or an SSH key such as the 1Password agent's) and
   and otherwise offers a gh browser login on a terminal, then warns and continues; clusters only report its status
   (it is pushed from a laptop).
6. On laptops, `scripts/secrets.sh setup` first migrates: it moves plaintext `export *KEY*=` lines out of `~/.zshenv`
   into `~/.config/secrets/env` (0600) before the managed `.zshenv` replaces it, and swaps the literal key in pi's
   `mcp.json` for `${Z_AI_API_KEY}`. It then fills the file from 1Password through the private layer's
   `secrets.refs`, keeping secrets that have no reference. A preview only lists names.
7. chezmoi:
   - **Preview**: `chezmoi diff` with the selected host class, excluding externals and scripts, piped through
     `scripts/lib/redact.sh` into a 0600 temp file. Output longer than 240 lines is truncated on screen. When
     chezmoi is not installed yet, the preview says so instead of claiming an empty diff.
   - **Apply**: `chezmoi init --source <repo> --promptDefaults` records the host class, site, workspace root
     (`WB_WORKSPACE_ROOT` overrides it) and `sourceDir` in `~/.config/chezmoi/chezmoi.toml` without asking anything.
     Every existing file chezmoi is about to change is copied into
     `~/.local/state/workstation-bootstrap/backups/<UTC time>-pre-apply/home.tar` (0600), then `chezmoi apply` runs
     (with `--force` when the installer's one-Enter setup or `WB_INSTALL_ASSUME_YES=1` chose it). It fetches pinned externals (oh-my-zsh on zsh
     hosts, Catppuccin tmux and vim, tmux plugins) and runs the agent layer
     (`.chezmoiscripts/run_onchange_after_40-agent-layer.sh.tmpl` → `scripts/agent-layer.sh`: clone coresearch,
     private repos from the private layer on laptops with GitHub access, then `coresearch.py host install`).

   The engine reloads the Homebrew/Linuxbrew shell environment after package installation so a newly installed
   `chezmoi` is found in the same run.
8. OS defaults run only for explicit target/tier branches.
9. `scripts/verify-new-machine.sh` runs final safety and syntax checks, and a real run ends with
   `scripts/next-steps.sh`: what is in place and what only a person can do (agent CLI logins, a new terminal; on a
   cluster without the private layer, `just cluster HOST` from a laptop).

When the menu action is preview/dry-run, the wrapper calls the engine in dry-run mode. Dry-run mode sets `BOOTSTRAP_DRY_RUN=1`; install scripts print the commands they would run rather than mutating the host. The wrapper trace is intentionally screen-only by default: it gives run-level orientation without creating persistent runtime logs in the repo.

## Chezmoi-only path

For a cloned repo on a machine that already has `chezmoi`, the direct dotfile path is:

```bash
just chezmoi-diff
just chezmoi-apply
```

Both diff recipes redact secret-shaped values. Use `just chezmoi-diff-full` to include external archive contents, `just drift` to list managed files that differ from the repo, and `just chezmoi-apply-verify` when you also want the chezmoi postinstall verification hook. This is a convenience path only; new-machine setup should still start at `./install.sh` so native prerequisites, Homebrew PATH loading, package manifests, and final verification happen in order.


## Clean-home acceptance

`test/render-matrix.sh` renders every host class (`laptop-mac`, `laptop-ubuntu`, a PACE-style cluster with symlinked
`~/.local`, `~/.vim`, `~/.pi`, `~/.cache`, and a generic cluster) into an empty temporary HOME and checks: expected
files present or absent, shell syntax, silent non-interactive shells, JSON/TOML parsing, no source-machine paths or
secret-shaped strings, no Orca hooks off the Mac, preserved symlinks, Catppuccin Latte in tmux and vim, and an idempotent
second apply. `just render-matrix-offline` skips externals and is part of `just verify`.

## Inventory curation

Use `just inventory` on the source machine to write names-only inventory files and `inventories/current-machine/curation-report.md`. Treat inventory-only entries as review candidates; do not automatically promote every discovered GUI app or global package into the canonical manifests. Raw command dumps are written under `inventories/current-machine/raw/`, which is ignored and skipped by the secret scanner.

## User-data backup

Large user directories are not managed by chezmoi or git. Use `backup/user-dirs.json`, `scripts/backup-user-dirs.sh`, and `scripts/restore-user-dirs.sh` to dry-run rsync mirrors into sibling directories at an external drive root. See `docs/emergency-backup-layout.md`.

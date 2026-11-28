# AGENTS.md — workstation-bootstrap

The operating contract for agents working in this repository (root and all child paths unless a deeper `AGENTS.md`
overrides it). Design and decision record: `docs/architecture.md`. Commands and flow: `docs/operations.md`.

## Mission

Reproduce Alan's source-Mac terminal, dotfile, tool and AI-agent environment on a new macOS or Ubuntu laptop or a
rootless cluster account from one pasted line:

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
```

Maintainability comes first: one obvious place for each fact, the fewest moving parts that do the job, and history
kept in git rather than in the tree.

## Layout and boundaries

- `get.sh` only clones or fast-forwards `~/Workspace/terminal` and hands over to `install.sh`. No install logic.
- `install.sh` is the friendly front: Enter on its first screen sets up everything for the detected machine
  (decided 2026-11-27), `p` previews, `c` picks host class and action (a customized apply needs `APPLY`). No install
  flags; `WB_INSTALL_*` variables preselect for automation. Without a terminal it previews unless
  `WB_INSTALL_ACTION=apply WB_INSTALL_ASSUME_YES=1`.
- `bootstrap.sh` is the engine: one ordered list of idempotent steps per host class (`--dry-run`, `--yes`,
  `--upgrade`). There are no tiers (removed 2026-11-28).
- `home/` is the chezmoi source (`/.chezmoiroot`); everything else is tooling and never lands in `~`.
- `packages/` is the install surface: `Brewfile` (macOS essentials, kept short), `Brewfile.apps` (optional, generated
  by `just capture`), `apt.txt`, `versions.json` (every pinned download), `orca-plugins.txt`.
- Host classes are `laptop-mac`, `laptop-ubuntu`, `cluster`. Linux laptops mean Ubuntu only. Clusters are rootless:
  never sudo, Homebrew, Tailscale or Orca; pinned binaries go to `~/.local/bin`. Every class keeps repositories under
  `~/Workspace`.
- The source Mac is the source of truth. `just capture` copies its state into the repo; per-host differences live in
  `home/.chezmoidata/hostclasses.yaml` and unifying them is the user's decision.
- A real apply backs up every existing file chezmoi will change
  (`~/.local/state/workstation-bootstrap/backups/*-pre-apply/home.tar`) before it may use `--force`. Keep that order.

## Change discipline

- Preserve behavior first: run or add the narrowest check that proves current behavior before refactoring.
- Prefer deletion, reuse and simpler boundaries over new abstractions. Do not add dependencies without the user or a
  clear safety/reproducibility reason.
- Historical material is deleted, not archived in the tree (decided 2026-11-28); git history keeps it. Live docs
  describe the current state only.
- Keep commits small and scoped even when a change is broad.
- Do not remove shell aliases, functions or settings as cleanup without proving they are unused or retired.

## Versions

- Everything the repo downloads itself is pinned with the digest its project publishes, in `packages/versions.json`
  only. Move pins with `just bump` (`scripts/versions.py`), then run the checks below and commit. Never hand-edit a
  digest; never add a download that bypasses `versions.py fetch`/`install-binaries`.
- Homebrew and apt install their current packages; `just update` upgrades them.
- Agent CLIs install at their pin when missing; laptops let them update themselves, clusters follow the pins.

## Terminal parity

- High-sensitivity files (all under `home/`): `private_dot_config/shell/**` (shared by zsh and cluster bash),
  `dot_zshrc.tmpl`, `dot_zprofile.tmpl`, `private_dot_zshenv`, `dot_bashrc.tmpl`, `dot_bash_profile`,
  `dot_tmux.conf.tmpl`, `dot_vimrc`, `dot_gitconfig.tmpl`, `private_dot_ssh/**`, `private_dot_gnupg/**`, and agent
  settings `dot_claude/**`, `dot_codex/**`, `dot_pi/**`, `private_dot_config/opencode/**`,
  `private_dot_config/coresearch/**`, `private_dot_orca/**`.
- Shell files sourced before an interactive guard stay silent, fast and offline (scp, rsync, `ssh host cmd`, agent
  shells and Slurm jobs pass through them).
- Never manage files below a directory that may be a symlink on a cluster home (PACE links `~/.local`, `~/.vim`,
  `~/.pi`, `~/.cache`); `home/.chezmoiignore` skips them and cluster files live under `~/.config`.
- Settings files other programs also write (`~/.claude/settings.json`, `~/.codex/config.toml`,
  `~/.pi/agent/settings.json`) are fill-only `modify_` merges that emit the input unchanged when nothing is missing.
  Do not turn them into whole-file templates.
- Orca keeps its settings in its own database: capture them (filtered) to the private layer, seed only a fresh install,
  never write Orca's database.
- macOS preferences are copied only through the catalog in `scripts/macos-defaults.py`.

## Security and privacy

- `AlanSynn/terminal` is PUBLIC (decided 2026-11-27). Personal metadata never enters it, not even encrypted: ssh
  aliases, users, addresses, allocation paths, trust text, private repo names, 1Password references, tailnet
  name/id and Orca settings live in the private layer (`AlanSynn/terminal-private` at `~/.config/terminal-private`).
  Public templates read it only through `home/.chezmoitemplates/private-data` or ssh `Include` and must render with
  public defaults without it. Clusters receive `data.json` by `just private-push HOST`; no GitHub credential on shared
  hosts.
- Never commit private keys, tokens, raw credentials or password-manager exports. Secrets live only in
  `~/.config/secrets/env` (0600, `scripts/secrets.sh`); tool configs reference environment variables. Previews go
  through `scripts/lib/redact.sh`.
- Before commits that touch secrets, ssh, backups, captured state or the public surface run `just secret-scan`,
  `just public-boundary` and `just public-audit`. Never weaken a check to make a commit pass.
- Running on a shared host (a cluster) or pushing to it needs the user's go-ahead.

## Verification

Use the smallest check that proves the claim, then widen with the risk:

```bash
just verify            # always: secrets, boundary, syntax, manifests, backup, installer + get.sh, offline render
just render-matrix     # dotfile/agent changes, tmux/vim pins: every host class with externals
just terminal-parity   # terminal dotfile changes, on the source Mac
just cluster-e2e       # installer, bootstrap, versions or cluster changes (Docker)
just orca-seed         # Orca pin or Orca settings changes (Docker)
just ubuntu-smoke      # Ubuntu laptop path (Docker)
```

Report expected warnings (missing optional tools, an unapplied source Mac) instead of hiding them.

## Documentation

- Everything is in English, short and current (decided 2026-11-28). `README.md` is the front door;
  `docs/architecture.md` the design and dated decisions; `docs/operations.md` the flow and commands;
  `docs/security.md`, `docs/backup.md`, `docs/agent-environment.md` their topics. Each fact lives in one of them;
  others link.
- When first-run behavior changes, update README and `docs/operations.md` in the same change.

## Commit protocol

Lore-format messages:

```text
<intent line: why the change was made, not what changed>

Constraint: <external constraint that shaped the decision>
Rejected: <alternative considered> | <reason for rejection>
Confidence: <low|medium|high>
Scope-risk: <narrow|moderate|broad>
Directive: <forward-looking warning for future modifiers>
Tested: <what was verified>
Not-tested: <known gaps in verification>
```

Report results with changed files, simplifications, verification evidence and remaining risks.

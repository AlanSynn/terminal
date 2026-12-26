<div align="center">

# terminal

**My whole workstation from one line.**<br>
Shell, dotfiles, tools and AI agents on macOS, Ubuntu and rootless HPC clusters.

[![verify](https://github.com/AlanSynn/terminal/actions/workflows/verify.yml/badge.svg)](https://github.com/AlanSynn/terminal/actions/workflows/verify.yml)

</div>

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
```

Press <kbd>Enter</kbd> to set up everything for the detected machine, <kbd>p</kbd> to preview first, or
<kbd>c</kbd> to choose another host class. A fresh Mac may ask to install the Command Line Tools; a fresh Ubuntu may
need `sudo apt install curl` first. Run the same line again at any time to update.

## What you get

| | macOS laptop | Ubuntu laptop | Cluster account |
| :-- | :-- | :-- | :-- |
| Packages | Homebrew essentials (Intel: pinned binaries) | apt + pinned binaries | pinned binaries, no root |
| Shell | zsh | zsh | the site's bash |
| Apps | 1Password · Tailscale · Ghostty · Orca | Tailscale · Orca | – |
| Desktop settings | macOS preferences · Orca | Orca | – |

Everywhere: chezmoi · just · gh · fzf · ripgrep · starship · uv · micromamba; git, tmux and Vim configured in
Catppuccin Latte; Claude Code · Codex · opencode · pi · Antigravity (`agy`), which share one set of instructions and
skills from [coresearch](https://github.com/AlanSynn/coresearch). Repositories live in `~/Workspace`.

## Day to day

From `~/Workspace/terminal`:

```bash
just                # set up or update this machine
just update         # also upgrade packages and fast-forward coresearch
just preview        # show every step, change nothing
just doctor         # check what a new shell sees
just capture        # refresh the repo from this Mac
just bump           # move every pin to its latest release
just cluster HOST   # set up a cluster account over ssh
```

`just --list` shows the rest, grouped by task.

## How it stays reproducible

- **Pinned.** [`packages/versions.json`](packages/versions.json) pins binaries and apps with their published
  checksums, plugins by commit and agent CLIs by version. `just bump` moves them all; every machine follows.
- **Captured.** The source Mac is the reference: `just capture` refreshes its preferences, app list and Orca setup in
  the repo and lists dotfiles that drifted. Extra apps stay optional in `packages/Brewfile.apps`.
- **Checked.** CI renders every host class into an empty home and scans for secrets on each push. Every week it runs
  the one line for real on fresh macOS (Apple silicon and Intel), Ubuntu and cluster machines.
- **Safe to rerun.** Steps converge, and dotfiles that would change are backed up first; if the backup fails,
  nothing is applied. A failed step does not stop the others: downloads retry, and the closing summary names what is
  unfinished with the command that finishes it.

## Public by design

The repo is public so one `curl` can start it, and the public setup works on its own. Personal pieces come from a
private layer and 1Password when they are available:

| This repo | Private layer | Secrets |
| :-- | :-- | :-- |
| scripts, templates, package lists, preferences | ssh hosts, trust text, private skills, tailnet, Orca settings | API keys, filled from 1Password |
| `AlanSynn/terminal` | `~/.config/terminal-private` | `~/.config/secrets/env` |

Setup asks only for what needs a person: your password, a one-time 1Password setting, a Tailscale login through
GitHub and agent logins. Warnings say what was skipped; the closing summary lists what is left.

## Layout

```text
get.sh  install.sh  bootstrap.sh  Justfile    entry · menu · engine · commands
home/        dotfiles (chezmoi source)
packages/    Brewfile · Brewfile.apps · apt.txt · versions.json · orca-plugins.txt
scripts/     one script per job
test/        checks
backup/      external-drive backup manifest
docs/        design and reference
```

<sub>[Architecture](docs/architecture.md) · [Operations](docs/operations.md) · [Security](docs/security.md) ·
[Backup](docs/backup.md) · [Agent environment](docs/agent-environment.md) · [Agent rules](AGENTS.md)</sub>

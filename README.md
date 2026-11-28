# workstation-bootstrap

My terminal, dotfiles, tools and AI agents on any new machine, from one line.

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
```

Press **Enter** on the first screen. `p` previews, `c` customizes, `q` quits.

## What you get

| | macOS laptop | Ubuntu laptop | Cluster (rootless) |
| --- | --- | --- | --- |
| Packages | Homebrew essentials | apt + pinned binaries | pinned binaries, no sudo |
| Tools | git · gh · chezmoi · just · tmux · nvim · fzf · rg · starship · uv · micromamba | same | same |
| Agents | Claude Code · Codex · opencode · pi + the [coresearch](https://github.com/AlanSynn/coresearch) harness | same | same, pinned |
| Apps | 1Password · Tailscale · Ghostty · Orca | Tailscale · Orca | – |
| Settings | dotfiles · macOS preferences · Orca | dotfiles · Orca | dotfiles |

Repositories live in `~/Workspace`; this one is `~/Workspace/terminal`. The rest of the source Mac (App Store apps,
VS Code extensions, extra formulae) is in `packages/Brewfile.apps`, installed only by `just apps`.

## How it works

- **Safe to rerun.** The same line, or `just`, updates and reapplies. Files that would change are backed up first.
- **You do only what needs a person.** Your password, a one-time 1Password setting (CLI integration and SSH agent),
  a Tailscale login through GitHub, and agent logins. The closing summary lists what is left.
- **Clusters come from the laptop.** `just cluster <ssh-alias>` sends the private data and runs the same setup there.
- **The Mac is the source.** `just capture` copies its preferences, apps and Orca setup back into the repo.

## Commands

| | |
| --- | --- |
| `just` | set up or update this machine |
| `just update` | also upgrade packages and fast-forward coresearch |
| `just preview` | show every step, change nothing |
| `just doctor` | check the tools a new login shell sees |
| `just capture` | copy this Mac's state into the repo |
| `just bump` | move every pin to its latest release |
| `just tailscale` | join the tailnet |
| `just orca-serve` · `just orca-pair HOST` | serve Orca over the tailnet · pair a client |
| `just cluster HOST` | set up or update a cluster account |
| `just verify` | run the repo checks |

`just list` shows the rest. Steps and details: [docs/operations.md](docs/operations.md).

## Versions

Every download the repo makes itself is pinned with its published checksum in one file,
[`packages/versions.json`](packages/versions.json). `just bump` moves them all to the latest release; commit, and
every machine follows on its next run. Homebrew and apt stay current through `just update`.

## Public by design

This repo is public so one `curl` can start it. Personal data never enters it, not even encrypted.

| Public repo | Private layer | Secrets |
| --- | --- | --- |
| scripts, dotfile templates, package lists, macOS preferences | ssh hosts, agent trust text, private repos, tailnet, Orca settings | API keys, filled from 1Password |
| `AlanSynn/terminal` | `~/.config/terminal-private` | `~/.config/secrets/env` (0600) |

`just verify` fails if a private value reaches a public file. See [docs/security.md](docs/security.md).

## Layout

```text
get.sh · install.sh · bootstrap.sh · Justfile    entry, menu, engine, commands
home/        everything that lands in ~ (chezmoi source)
packages/    Brewfile · Brewfile.apps · apt.txt · versions.json · orca-plugins.txt
scripts/     one script per job
test/        checks
backup/      external-drive backup manifest
docs/        architecture · operations · security · backup · agent-environment
```

## Docs

[Architecture](docs/architecture.md) · [Operations](docs/operations.md) · [Security](docs/security.md) ·
[Backup](docs/backup.md) · [Agent environment](docs/agent-environment.md) · [Agent rules](AGENTS.md)

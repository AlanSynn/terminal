# AGENTS.md

This repository reproduces Alan's terminal, dotfiles, tools and AI-agent setup on a new macOS or Ubuntu laptop or a
rootless cluster account from one pasted line (see `README.md`). The source Mac is the reference. Design and dated
decisions are in `docs/architecture.md`, including the open decisions that are the user's; setup steps and commands
are in `docs/operations.md`.

You maintain the tooling (scripts, tests, Justfile, docs): within a requested change, restructure it when that leaves
fewer moving parts or one place for a fact. The files under `home/` reproduce the user's working environment, so the
source Mac's interactive behavior and the deliberate per-host differences stay unless the request changes them, and
removing an alias, function or setting as cleanup needs evidence that it is unused.

## How it fits together

- `get.sh` clones `~/Workspace/terminal` and opens `install.sh`, which only chooses. `bootstrap.sh` owns the order of
  the setup steps for every host class; chezmoi scripts in `home/.chezmoiscripts` own the actions that follow a
  change in their inputs. chezmoi deploys only from `home/` (`.chezmoiroot`); repo tooling never becomes a dotfile.
- A failed step does not stop the run, so a step checks what it needs itself, retries what is transient, and exits
  non-zero exactly when its job is not done: the closing summary is built from those exit statuses.
- `packages/versions.json` pins what the repo downloads itself: release binaries and apps with the digest their
  project publishes (fetched only through `scripts/versions.py`, which verifies it), tmux and Vim plugins by commit,
  agent CLIs by version. oh-my-zsh updates itself. `just bump` moves the pins. Intel Macs get no Homebrew bottles,
  so every Brewfile formula also needs a pin for them; `just verify` fails until it has one.
- The macOS path runs on the stock `/bin/bash` 3.2 with `set -u`: no `mapfile` or associative arrays, guard
  expansions of arrays that can be empty, and do not rely on `USER`. Python on clusters may be 3.6, standard library
  only.
- Host classes are `laptop-mac`, `laptop-ubuntu` and `cluster`. Clusters are shared, rootless hosts: no sudo,
  Homebrew, Tailscale or Orca, and tools go to `~/.local/bin`. Working repositories live in `~/Workspace`.

## Invariants

- **Nothing personal in this public repo** beyond the git author identity. ssh hosts and users, addresses, agent
  trust text, private repo names, 1Password references, the tailnet and Orca settings live in the private layer
  (`~/.config/terminal-private`), not even encrypted here. Templates read it only through
  `home/.chezmoitemplates/private-data` or an ssh `Include` and render with public defaults without it. Shell API
  keys live only in `~/.config/secrets/env` (0600); tools keep their own logins.
- **No forced apply without a backup.** Setup archives every existing dotfile chezmoi will change; if that fails,
  nothing is applied.
- **Settings that tools also write keep what the tools wrote.** `~/.claude/settings.json`, `~/.codex/config.toml`
  and `~/.pi/agent/settings.json` are `modify_` merges that return their input unchanged when nothing is missing;
  `docs/agent-environment.md` lists each file's owner and the few targeted repairs.
- **A linked directory stays linked.** PACE links `~/.local`, `~/.vim`, `~/.pi` and `~/.cache` to project storage,
  and chezmoi would replace a link with a real directory, so `home/.chezmoiignore` skips any of them that is a link;
  cluster-only files go under `~/.config`.
- **Noninteractive startup stays silent, fast and offline:** output breaks scp and rsync, and remote commands and
  batch jobs depend on the environment it sets.
- **Apps keep their own state.** Captured Orca settings are staged for a new profile before Orca first starts and are
  never written to its database. The catalog in `scripts/macos-defaults.py` defines which macOS preferences the repo
  owns; capture and apply touch nothing else.

## Done

A change is done when `just verify` and `just shellcheck` pass (CI runs both on every push to `main`) and a check
exercises the behavior that changed:

| Changed behavior | Check |
| --- | --- |
| rendered dotfiles, external plugins, themes | `just render-matrix` |
| terminal files the source Mac uses | `just terminal-parity`, on the source Mac |
| installing or rerunning on a cluster | `just cluster-e2e` |
| Ubuntu setup | `just ubuntu-smoke` (a preview) |
| installing on a laptop | push to a `setup-*` branch: `setup.yml` runs the one line on fresh Mac and Ubuntu runners |
| Orca's first-start import | `just orca-seed` |
| anything that could expose private data | read the publishable diff, new files included, then `just public-boundary` and `just public-audit` |

Fix the regressions a change causes. Report drift that predates it, such as `terminal-parity` on an unapplied source
Mac, with the evidence; never apply to the live home just to make a check pass, and never weaken a check.

## Writing

Repository content is in English, short, and describes the current state; retired designs stay in git history.
`README.md` is the front door, each fact lives in one file under `docs/`, and a change to first-run behavior updates
the README and `docs/operations.md` with it.

Commits are small and scoped, in Lore format, with the trailers that apply:

```text
<intent: why the change was made>

Constraint: <external constraint that shaped it>
Rejected: <alternative> | <why not>
Confidence: low | medium | high
Scope-risk: narrow | moderate | broad
Directive: <what a future editor must know>
Tested: <what was verified>
Not-tested: <known gaps>
```

Report the outcome, the changed files, the checks run and the remaining risks.

# Architecture

How the repo is built and why. Day-to-day commands are in [operations.md](operations.md); secrets and the
public/private boundary in [security.md](security.md); agent file ownership in
[agent-environment.md](agent-environment.md).

## Goal

One public repository reproduces the source Mac's terminal, dotfile, tool and agent environment on a new macOS or
Ubuntu laptop and on a rootless HPC account (PACE Phoenix today: RHEL 9, bash, 20 GB NFS home, Lustre scratch, Slurm),
starting from one pasted line. The current Mac is the source of truth; `just capture` copies its state back into the
repo.

## Layout

```text
get.sh  install.sh  bootstrap.sh  Justfile   entry, menu, engine, commands (`just --list`, grouped)
AGENTS.md            the agents' contract (CLAUDE.md imports it)
.github/workflows/   `just verify` on every push and pull request; the one line on fresh machines every week
home/                chezmoi source: everything that lands in ~ (/.chezmoiroot = home)
  .chezmoidata/      hostclasses.yaml (per host class), agents.json (agent defaults),
                     macos_defaults.json (captured macOS preferences)
  .chezmoiscripts/   macOS preferences, agent layer, glm LaunchAgent (run when inputs change)
packages/            Brewfile (macOS essentials), Brewfile.apps (optional, captured), apt.txt (Ubuntu),
                     versions.json (every pinned download), orca-plugins.txt
scripts/             one script per job; scripts/lib shared helpers
test/                checks (see operations.md, "Checks")
backup/              external-drive backup manifest and excludes
docs/                this page, operations, security, backup, agent environment
```

Repo tooling never lands in `~`: chezmoi only sees `home/`. `test/render-matrix.sh` fails if it does.

## Host classes

| Class | Shell | Packages | Desktop pieces |
| --- | --- | --- | --- |
| `laptop-mac` | zsh + oh-my-zsh + starship | Homebrew: `packages/Brewfile` (Intel: pinned binaries + casks) | 1Password, Tailscale, Orca, Ghostty, macOS preferences |
| `laptop-ubuntu` | zsh (login shell set by setup) | apt `packages/apt.txt` (sudo) + pinned binaries | Tailscale, Orca (.deb); 1Password when installed |
| `cluster` | the site's bash | pinned binaries only; never sudo, never Homebrew | none |

Detected (`home/.chezmoitemplates/hostclass`: macOS, Slurm present, else Ubuntu), confirmed once by `chezmoi init`
and remembered in `~/.config/chezmoi/chezmoi.toml`. Per-class behaviour lives in `home/.chezmoidata/hostclasses.yaml`.
Cluster sites (`generic`, `pace-phoenix`) add overlays such as the scratch link. Every class keeps its repositories under
`~/Workspace` (this checkout is `~/Workspace/terminal`).

## Layers

| Layer | Where | Holds | Reaches a new machine by |
| --- | --- | --- | --- |
| Public repo | GitHub `AlanSynn/terminal` | everything shareable | `get.sh` (curl) |
| Private layer | `~/.config/terminal-private`, private repo `AlanSynn/terminal-private` | ssh host files, `data.json` (agent trust text, private repo list, tailnet), `secrets.refs`, Orca settings | GitHub auth on laptops; `just cluster HOST` pushes `data.json` |
| Secrets | `~/.config/secrets/env` (0600) | API keys | 1Password (`secrets.refs`) on laptops; pushed to clusters |
| Machine-local | `~/.config/shell/local.sh`, tool logins, app state | per-machine values | never synced |

Public templates render with public defaults when the private layer is absent and read it only through
`home/.chezmoitemplates/private-data` or ssh `Include`.

## Decisions

| Date | Decision | Rejected |
| --- | --- | --- |
| 2026-11-27 | **Public repo + private layer.** Personal metadata is not published at all, not even encrypted; the public history was rewritten to drop ssh configs. `just public-boundary` guards it. | age-encrypted files in public (ciphertext stays public forever); one private repo (needs auth before anything runs, also on clusters). |
| 2026-11-27 | **One pasted line applies everything.** `get.sh` → `install.sh` (Enter = set up all) → `bootstrap.sh`. Existing files chezmoi changes are backed up first. | Preview-first default (preview stays one key away, and is the default without a terminal). |
| 2026-11-27 | **Clusters are rootless and set up from the laptop** (`just cluster HOST`). | Linuxbrew in a quota-limited NFS home. |
| 2026-11-27 | **1Password unlocks a laptop:** its SSH agent holds the GitHub key; API keys are 1Password items referenced from the private layer. | chezmoi `onepasswordRead` templates (every apply would need a session; impossible on clusters). |
| 2026-11-27 | **Shared settings files are fill-only merges** (`modify_`), emitting the input unchanged when nothing is missing. | Owning them whole (loses `/config` changes the tools make). |
| 2026-11-28 | **Dotfiles in `home/`** via `.chezmoiroot`, tooling at the root. | Mixed root (a long ignore list; `get.sh` was being copied into `~`). |
| 2026-11-28 | **One essential set, no tiers.** `packages/Brewfile` is short; everything else the Mac has is the optional `Brewfile.apps` (`just apps`), regenerated by `just capture` from `brew bundle dump`. | minimal/cli/full/ci tiers (more code paths and screens). |
| 2026-11-28 | **Pinned versions with `just bump`.** Every download the repo does itself (release binaries, agent CLIs, Orca, tmux/vim plugins) is pinned with the digest its project publishes, in one file, `packages/versions.json`. `just bump` moves all of them to the newest release. Homebrew and apt install their current packages (`just update` upgrades them). | Latest at install time (machines drift apart; nothing to review). |
| 2026-11-28 | **No Linuxbrew.** Ubuntu laptops use apt for system packages and the same pinned binaries as clusters in `~/.local/bin`. | Linuxbrew on Ubuntu (a second method to maintain). |
| 2026-11-28 | **macOS preferences are copied by a catalog** (`scripts/macos-defaults.py`): chosen keys only, captured from the source Mac, applied by chezmoi when the data changes; a key absent on the source resets to the default. | `defaults export` of whole domains (window positions, caches, identity). |
| 2026-11-28 | **Orca settings stay Orca's.** Orca keeps them in its own database and offers no command to set them. Captured settings (secrets, accounts, ids and paths removed) live in the private layer; a fresh install is seeded through Orca's first-start import (checked by `test/orca-seed.sh`), an existing one is only compared (`just orca-diff`). Keybindings are a chezmoi file; plugins a list. | Writing Orca's SQLite database directly. |
| 2026-11-28 | **Tailscale on laptops and Orca servers, never on clusters.** Login through the tailnet's identity provider (GitHub) or an auth key from 1Password. Clusters are reached over ssh (Orca SSH targets). | A userspace tailscaled on shared login nodes (policy risk, nodes change). |
| 2026-11-28 | **coresearch follows `just update`.** coresearch and the private skill repos are cloned once, then fast-forwarded by `just update` and by every cluster run, clean checkouts only; chezmoi reinstalls the agent layer when their HEAD moves. | Never pulling (machines stay on their first clone); pulling on every laptop run (those checkouts are working repositories with local edits). |
| 2026-11-28 | **English, short, current.** README is the front door, each fact lives in one document, and `AGENTS.md` holds only what an agent cannot infer from the code: context, invariants with their reasons, the done checks. | A Korean README beside English docs (two languages to keep in step); long rule lists with emphasis (current models over-apply them). |
| 2026-11-28 | **CI runs `just verify` and `just shellcheck`** on GitHub's Ubuntu runner with the pinned tools from `versions.py`; it checks out with plain git, so there is no third-party action to pin. | `actions/checkout` (a second pin to maintain outside `versions.json`). |
| 2026-12-02 | **A failed step does not stop the run.** Every step reports and the run goes on; later steps check what they need, the summary names each unfinished step with its rerun, and a rerun repeats only what is missing. Preflight stops a real run without network before anything changes. | Stopping at the first failure (one flaky download left a half-set-up machine and hid the rest). |
| 2026-12-02 | **Intel Macs take command-line tools from the pins.** Homebrew moved Intel to support tier 3 in September 2026 and builds no new Intel bottles; 14 of the 15 essential formulae had none (checked 2026-12-02), so each would compile from source. The pinned binaries gained macOS assets, tmux, Neovim and fd included; Homebrew keeps only the casks there. Its installer has refused Intel since September 2026, so setup uses the last version that did not. Homebrew itself will stop running on Intel in or after September 2027; the apps then need pins too. | Source builds through Homebrew (an hour or more, and fragile); a second Brewfile for Intel. |
| 2026-12-02 | **Antigravity's `agy` is an agent CLI like the others,** pinned as a release binary with the sha512 its update manifest publishes (its installer takes no version and edits shell profiles), instructions and skills from coresearch, auto-update off on clusters. | The vendor installer (unpinned; rewrites `~/.zshrc`); Homebrew's cask (macOS only). |
| 2026-12-26 | **The one line runs on fresh machines every week** (`setup.yml`: macOS on Apple silicon and Intel, Ubuntu, the cluster container), and on a `setup-*` branch before a change to the setup reaches `main`. micromamba replaced the files of a published release on 2026-12-18; every Linux setup failed from then on, and nothing here noticed until the next push. | Container tests run by hand (no Mac, and only when somebody remembers); accepting a changed file under a pinned version. |
| 2026-11-28 | **History lives in git.** Retired dotfiles, the Init import tools, inventories and planning documents were deleted; `git log` keeps them. | Keeping them in the tree. |

## Behaviour preserved per host

Preserved: the Mac's interactive zsh PATH order, oh-my-zsh plugins, starship, mamba hook, cache-prune block, `ccv`,
gitconfig, the agent settings files, and each host's tmux bindings and status modules (Mac `M-c`/`M-k`, PACE
`M-n`/`M-c`). Deliberate changes: `zsh -c` gets Homebrew, bun and `~/.local/bin` on PATH; tmux `M-r` reloads
`~/.tmux.conf`, plugins load from pinned archives (no TPM), Linux copies through OSC 52; vim uses Catppuccin Latte from
`~/.config/vim/pack` everywhere; cluster bash resolves `claude`/`codex` the same way in interactive and `ssh host cmd`
shells; `~/.pi/agent/mcp.json` is 0600.

Cluster homes may link `~/.local`, `~/.vim`, `~/.pi`, `~/.cache` to project storage. chezmoi would replace a linked
directory with a real one, so `home/.chezmoiignore` skips any top-level directory that is a symlink on the target and
cluster files live under `~/.config`.

## Open decisions (the user's)

1. Which always-on machine runs `orca serve` (another MacBook or a Mac mini, later).
2. Unifying the two tmux binding sets.
3. Whether private skill repos are cloned on clusters (needs a read-only GitHub credential there).
4. A tailnet ACL policy kept in the private layer (today the tailnet's default policy applies).

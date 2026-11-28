# Environment architecture: any laptop, any cluster

Status: implemented and pushed on 2026-11-27; verified in clean homes, on copies of the source Mac's home and, for
clusters, in a rootless Rocky 9 container. Not yet applied to the source Mac itself or to PACE.
This page records the design, the review that shaped it, and what is still open.

## Goal

One repository reproduces the source Mac's terminal and agent environment on:

- a new macOS laptop (primary) or Ubuntu laptop, and
- a rootless HPC account (PACE Phoenix today: RHEL 9, bash login shell, 20 GB NFS home quota, Lustre scratch purged
  after 60 idle days, Slurm, tmux 3.2a, vim 8.2; NCSA Delta is a likely second site).

The current Mac is the source of truth. The repo's earlier dotfiles (imported from the old Init repo in May 2026) had
drifted for six months and now live in `legacy/`.

## How the design was reached

Three independent reads were run before implementation and reconciled here:

1. a bootstrap/dotfile architect (host classes, rootless provisioning, shell layering, drift control),
2. an agent-environment architect (Claude Code, Codex, opencode, pi, coresearch, private skill repos; file ownership,
   secrets),
3. a cross-family red-team review of the merged design (Codex), which changed the plan in five places: the installer
   menu bug below, secret leaks through previews, keeping each host's current tmux bindings, fill-only merges instead
   of continuous key ownership, and clean-home acceptance tests in phase 1.

A workspace survey classified every directory under `~/Workspace` (see "Workspace integration" below).

## Decisions

| Area | Decision | Rejected alternative |
| --- | --- | --- |
| Host model | `hostclass` = `laptop-mac` / `laptop-ubuntu` / `cluster`, plus `site` = `generic` / `pace-phoenix` for clusters. Detected (`.chezmoitemplates/hostclass`), confirmed once by `chezmoi init` (`promptChoiceOnce`), saved with `sourceDir` in `~/.config/chezmoi/chezmoi.toml`. Per-class behaviour lives in `.chezmoidata/hostclasses.yaml`. | Detection only (an Ubuntu lab box looks like a laptop); prompting only (error-prone). |
| One-line setup | `get.sh` (Homebrew-style `bash -c "$(curl ...)"`) clones or fast-forwards the repo and opens `install.sh`, whose first screen sets up everything for the detected machine with one Enter: packages (full tier on a Mac), agent CLIs, 1Password unlock (guided once), private layer, secrets, dotfiles with a pre-apply backup, agent layer, and a closing list of what only a person can do. Clusters: `just cluster HOST` from a laptop pushes secrets and private data and runs the same installer there without questions. `test/cluster-e2e.sh` runs the one-liner twice in a rootless Rocky 9 container. | Preview-first default (the user wants one pasted line to apply everything; preview stays one key away and is still the default without a terminal). |
| Installer | First menu question is Host class (detected default) instead of the unused Profile. `laptop-ubuntu` requires a positively identified Ubuntu before apt/Linuxbrew run. | Keeping Profile as a fifth question. |
| Clusters | No sudo, no Homebrew. `scripts/install-userland.sh` installs pinned, sha256-checked chezmoi, starship and uv into `~/.local/bin` from `packages/userland-linux.txt`. System tmux, vim, git, bash. | Linuxbrew in a quota-limited NFS home; mise/pixi for everything (extra layer on the prompt path). |
| Shells | `~/.config/shell/env.sh` (POSIX, silent, idempotent PATH via move-to-front) is sourced by zsh (`.zshenv`, `.zprofile`, `.zshrc`) and cluster bash (`.bashrc`). `interactive.sh` holds shared aliases and `ccv`. `local.sh` / `local-interactive.sh` are unmanaged. Clusters stay on bash; everything above the interactive guard is silent (scp, rsync, `ssh host cmd`, Slurm). | Installer-appended lines kept via `modify_` (hides drift). |
| Themes | Catppuccin Latte. tmux is one template; plugins are pinned archives in `~/.config/tmux/plugins` loaded with `run` (no TPM). vim uses `catppuccin/vim` as a native package in `~/.config/vim/pack` (vim 8.2 and nvim; 256-colour fallback; default scheme if missing). | Runtime `curl` of vim-plug on first launch. |
| Symlinked homes | chezmoi replaces a symlinked directory with a real one when it manages anything under it (verified with chezmoi 2.74). `.chezmoiignore` skips any top-level directory that is a symlink on the target (PACE links `~/.local`, `~/.vim`, `~/.pi`, `~/.cache`), and cluster files live under `~/.config`. | Managing `~/.local/lib/cache-ensure.sh` in place. |
| Visibility and private data | The repo stays public so a new machine starts with one line (`get.sh`, same form as the Homebrew installer). Personal metadata is not published at all, not even encrypted: it lives in the private repo `AlanSynn/terminal-private`, cloned with GitHub auth to `~/.config/terminal-private` (laptops) or pushed as `data.json` from a laptop (clusters, which hold no GitHub credential). Public templates fall back to public defaults without it. `just public-boundary` (in `just verify`) fails when a private value, an ssh HostName/User directive or an IPv4 literal reaches a publishable file. The public history was rewritten on 2026-11-27 to drop the ssh configs. | age-encrypted files in the public repo (works offline with one passphrase, but ciphertext stays public forever: a leaked key or passphrase exposes every past version and cannot be revoked; X25519 is not post-quantum). A private repo for everything (needs GitHub auth before anything runs, also on clusters). |
| 1Password | The unlock for a new laptop: the 1Password SSH agent holds a GitHub key created inside 1Password (`just op-github-key`), and API keys are 1Password items referenced from the private layer's `secrets.refs` (`just op-store-secrets`, `just secrets-pull`). Needs the app's CLI integration and SSH agent switched on once. | chezmoi `onepasswordRead` templates (every apply needs a 1Password session; impossible on clusters). |
| Secrets | One unmanaged `~/.config/secrets/env` (0600) sourced by `env.sh`. `scripts/secrets.sh migrate` moves plaintext exports out of `~/.zshenv` and the literal key out of pi's `mcp.json` (pi reads `${Z_AI_API_KEY}`, documented in pi 1.6.0 `docs/mcp.md`). `pull` fills it from 1Password references, `push HOST` copies it to a cluster. chezmoi never needs 1Password. Previews redact secret-shaped values. | Templating keys into each tool's config; a 1Password service-account token on a shared login node. |
| Agents | coresearch stays the single source of instructions and skills: `scripts/agent-layer.sh` clones coresearch, and the private repos the private layer lists on the host classes it names when GitHub access works, if missing, then runs `coresearch.py host install` (no `--replace`). Shared settings files get fill-only `modify_` merges. Agent CLIs on new machines come from vendor installers (`packages/agent-clis.txt`); clusters pin versions and disable self-update. | Copying coresearch content; owning shared settings files whole (they lose `/config` and `/effort` changes). |
| Drift | `chezmoi init` with `sourceDir` makes `chezmoi status`/`re-add` usable; `just drift`; `test/terminal-parity.sh` covers the new file set; `test/render-matrix.sh` renders every host class into an empty HOME. | A second inventory tool. |

## Behaviour preserved per host (and what changes)

Preserved exactly: the Mac's interactive zsh PATH order (deduplicated, measured against a recorded baseline), its
oh-my-zsh plugin set, starship, mamba hook, cache-prune block, `ccv`, gitconfig settings (compared with
`git config --list`), Claude/Codex/pi/opencode settings files (byte-identical after a merge pass), and each host's tmux
key bindings and status modules.

Changes on purpose:

- `zsh -c` (non-interactive, used by scripts and agents) now gets Homebrew, bun and `~/.local/bin` on PATH; before it
  only had cargo and the system paths.
- tmux: `M-r` reloads `~/.tmux.conf` (it pointed at a missing file on both hosts); plugins load from pinned copies
  instead of TPM; on Linux, copy goes through OSC 52 (PACE called `pbcopy`, which does not exist there).
- vim: a new Catppuccin Latte config for every host. On PACE it replaces the dracula `~/.vimrc` that points into the
  old `AlanSynn/slurm` checkout (the vim-plug demo plugin list is dropped).
- Cluster bash: `claude`/`codex` resolve to the same copies in interactive and `ssh host cmd` shells (today PACE picks
  bun's copies interactively but `~/.local/bin`/nvm copies non-interactively).
- `~/.pi/agent/mcp.json` becomes mode 0600.

## Workspace integration

| Item | Action |
| --- | --- |
| coresearch (public) | Agent layer hook; `~/.config/coresearch/skills.json` rendered by chezmoi. |
| Private skill repos | Listed (URL, directory, host classes, skills, CLI hint) in the private layer's `data.json`; cloned on laptops when GitHub access works and their skills registered in `~/.config/coresearch/skills.json`. A repo's own CLI build is reported, not run. |
| `glm-latest-sync` | Existed in no repo; now `private_dot_local/bin/executable_glm-latest-sync` plus a macOS LaunchAgent script. |
| present, onote | Candidates for phase 2 (macOS-heavy / small static binary). |
| Clone-on-demand projects | Not bootstrapped. A repos list would belong in the private layer, not this public repo. |
| `harness`, stale `agy`, `pace.bak.*` in `~/.local/bin` | Cleanup only; not integrated. |

## Open decisions (the user's)

1. Resolved 2026-11-27: public repo plus the private layer (see Decisions). Still open: GitHub keeps serving the
   pre-rewrite commits by SHA until it garbage-collects them; deleting and recreating the repo, or a GitHub Support
   request, removes them sooner.
2. tmux bindings: the Mac uses `M-c` new window / `M-k` kill pane, PACE uses `M-n` new window / `M-c` kill pane. Phase 1
   keeps both; unify on one.
3. tmux resurrect/continuum on the Mac (declared there but never installed; phase 1 keeps them off).
4. Laptop update policy for agent CLIs (auto-update on laptops, pinned on clusters is the default here).
5. Whether private skill repos are cloned on clusters (needs a GitHub credential there, e.g. a read-only deploy key)
   so their skills are linked there.

## Phase 2

Rocky 9 rootless container smoke (Docker was not running on the source Mac), apply on PACE with a second session open
(compare `.bashrc` behaviour, then `chezmoi verify`), cluster state links for agent transcripts to project storage,
closed-world package manifest check, consolidating the duplicate
`claude`/`codex` installs on PACE, `present` and `onote`.

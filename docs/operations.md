# Operations

Every command a person or an agent runs, and what the setup does step by step. Design reasons are in
[architecture.md](architecture.md).

## First setup

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh)"
```

`get.sh` installs the Xcode Command Line Tools on a fresh Mac (or `git` and `python3` with apt on Ubuntu) if needed,
clones (or fast-forwards a clean) checkout at `~/Workspace/terminal`, retrying a failed clone, and opens `install.sh`.
Its first screen: **Enter** sets up everything, **p** previews, **c** picks the host class and action, **q** quits.
Without a terminal it only previews. A cluster is set up from the laptop with `just cluster HOST`.

`bootstrap.sh` first checks what would make most steps fail: no connection to github.com stops a real run before
anything changes; low disk space, an Intel Mac and a Mac account without administrator rights are named; Ubuntu asks
for the sudo password once. Then it runs these steps; each is idempotent. A failed step does not stop the run: each
later step checks what it needs itself, and the summary lists every unfinished step with its rerun command and exits
1. Only two dependencies are hard: nothing runs without the workspace directories, and the dotfiles are skipped when
the secrets migration failed (the managed `~/.zshenv` would replace one that may still export keys). Downloads retry:
curl four times, a failed agent installer, `brew bundle` and `chezmoi apply` once more, apt waits up to ten minutes for
the package lock that unattended upgrades hold on a fresh Ubuntu.

| # | Step | laptop-mac | laptop-ubuntu | cluster |
| --- | --- | --- | --- | --- |
| 1 | workspace | `~/Workspace`, `~/.local/bin` | same | same |
| 2 | packages | Homebrew + `packages/Brewfile`; Intel Macs: pinned binaries + casks | `sudo apt` `packages/apt.txt` + pinned binaries | pinned binaries |
| 3 | agent CLIs | missing ones at the pinned version (claude, codex, opencode, pi, agy) | same | follows the pins (`--upgrade`) |
| 4 | 1Password | guided unlock (CLI integration + SSH agent) | same, when installed | – |
| 5 | private layer | clone/fast-forward with GitHub auth | same | status of the pushed copy |
| 6 | secrets | migrate plaintext exports, fill from 1Password | same | status of the pushed file |
| 7 | Tailscale | start the app, log in, check the tailnet | install (apt repo), log in | – |
| 8 | Orca app | pinned app if missing, `orca` on PATH; seed captured settings before its first start | `.deb` | – |
| 9 | dotfiles | `chezmoi init` + backup + `apply`; runs macOS preferences, agent layer, LaunchAgent | same (no macOS parts) | same |
| 10 | Orca plugins and skills | starts Orca once, installs listed plugins | same | – |
| 11 | login shell | – | zsh (`sudo chsh`) | – |
| 12 | doctor | tools as a new login shell sees them | same | same |

With `--upgrade` (`just update`), and on every cluster run, an extra step before the dotfiles fast-forwards coresearch
and the private skill repos (see [agent-environment.md](agent-environment.md)).

The closing summary lists what only a person can do (agent logins, a Tailscale browser login, approvals).

Pinned binaries (from `packages/versions.json`, checksum-verified, into `~/.local/bin`): chezmoi, starship, uv/uvx,
micromamba (+ `mamba` link), gh, just, fzf, rg, jq, git-lfs and Node.js LTS (in `~/.local/opt/node`, linked); for a Mac
also tmux, Neovim and fd. Linux hosts always use them. A Mac uses them where Homebrew cannot serve: on an Intel Mac,
because Homebrew has built no Intel bottles since September 2026 and every formula would compile from source (tmux alone
for longer than 20 minutes), and on an account that cannot install Homebrew (not an administrator). There Homebrew
installs only casks, and git comes from the Command Line Tools. One failed download leaves the others installed. A stamp
per tool in `~/.local/state/workstation-bootstrap/versions/` makes reruns skip unchanged ones.

Variables for automation (the menu needs none of them):

| Variable | Effect |
| --- | --- |
| `WB_DIR`, `WB_REF`, `WB_REPO_URL` | `get.sh`: checkout directory (default `~/Workspace/terminal`), branch, repo |
| `WB_INSTALL_HOSTCLASS`, `WB_INSTALL_ACTION` (`apply`/`dry-run`/`plan-only`) | preselect and skip the screens |
| `WB_INSTALL_ASSUME_YES=1` | allow a real apply without a terminal |
| `WB_WORKSPACE_ROOT` | workspace directory (default `~/Workspace`) |
| `WB_SITE` | cluster site overlay (`generic`, `pace-phoenix`) |
| `WB_PRIVATE_REPO` | private layer repo (tests use a local path) |
| `WB_SKIP_AGENT_LAYER=1` | skip the coresearch agent layer during `chezmoi apply` |

`./bootstrap.sh --dry-run | --yes | --upgrade [--hostclass CLASS]` is the same engine for scripts and tests.

## Daily

| Command | What it does |
| --- | --- |
| `just` | the one-line setup again from this checkout (converges; upgrades pinned binaries after a bump) |
| `just update` | `git pull`, then setup with Homebrew/apt upgrades, agent CLIs moved up to their pins, and coresearch and the private skill repos fast-forwarded (clean checkouts only) |
| `just preview` | every step as a preview |
| `just doctor` | what a new login shell finds; dotfile drift; Brewfile state |
| `just drift` / `just chezmoi-diff` | dotfiles that differ from the repo (status letters / redacted diff) |
| `just capture [macos\|apps\|orca\|dotfiles]` | copy this Mac's state into the repo (see below) |
| `just apps` | install the optional `packages/Brewfile.apps` |
| `just versions` / `just bump [NAME...]` | show pins / move them to the newest releases |

### Capture: the source Mac to the repo

| Part | Goes to | Applied on other machines by |
| --- | --- | --- |
| macOS preferences (catalog in `scripts/macos-defaults.py`) | `home/.chezmoidata/macos_defaults.json` | chezmoi script when the data changes; `just macos-diff` shows differences |
| Homebrew state beyond the essentials, without uv tools installed from a local checkout | `packages/Brewfile.apps` | `just apps` (optional) |
| Orca plugins | `packages/orca-plugins.txt` | setup step 10 / `just orca` |
| Orca keybindings | `home/private_dot_orca/keybindings.json` | chezmoi |
| Orca settings (filtered) | private layer `orca/settings.json` | seeded on a fresh install; `just orca-diff` elsewhere |
| dotfiles | listed only; `chezmoi re-add ~/PATH` copies one back | chezmoi |
| agent defaults (models, effort, theme) | listed only; edit `home/.chezmoidata/agents.json` | fill-only merges: a new machine gets them, an existing value stays |

Review with `git diff`, commit, push. The private layer is its own repo: commit and push there too.

To copy one more macOS preference, add its key to `CATALOG` in `scripts/macos-defaults.py` and run
`just capture macos` (`scripts/macos-defaults.py discover` lists candidates).

### Bump: newer pinned versions

```bash
just bump              # or: just bump orca uv
just verify && just render-matrix
git commit -am "Move pinned tools to their newest releases"   # plus Lore trailers (AGENTS.md)
git push origin HEAD:setup-bump   # fresh machines run it (setup.yml); push main when they pass, then delete the branch
```

`just bump` resolves the newest release from GitHub's `/releases/latest` redirect (no API, no token), records the
digest from the project's own checksum file (or, where it has none, GitHub's record of the upload), and rewrites
`packages/versions.json`. Agent CLI versions come from their vendors' version endpoints; tmux and Vim plugins from
`git ls-remote`.

## Clusters

```bash
just cluster HOST      # from the laptop: push secrets + data.json, run the one-liner there (no questions)
```

No sudo, no Homebrew, no Tailscale. The pushed `data.json` carries trust text and the private repo list; no GitHub
credential is placed on the shared host. `just private-push HOST` and `just secrets-push HOST` do the two halves alone.

## Tailscale

`just tailscale` installs it if needed (Ubuntu: official apt repository), starts it (macOS: the app; allow its VPN
configuration and system extension once), logs in and checks the tailnet named in the private layer (`data.json` →
`tailscale.tailnet`).
Login goes through the browser to the tailnet's identity provider (GitHub). To log in without the browser, put an auth
key in 1Password and its reference in `data.json` → `tailscale.authkey_ref` (`op://...`); the key is passed as
`--auth-key=file:` from a 0600 temp file. `tailscale.set` lists flags for `tailscale set`. `just tailscale-status` shows
the state.

## Orca

| Command | Where | What |
| --- | --- | --- |
| `just orca-install` | laptop | pinned app (`versions.json` → `apps.orca`) if missing; it updates itself afterwards |
| `just orca` | laptop | plugins from `packages/orca-plugins.txt`, Orca skills, settings seed on a fresh install |
| `just orca-diff` | laptop | captured settings that differ here (set them in Orca Settings) |
| `just orca-serve` | the server | `orca serve` as a user service (LaunchAgent / systemd) bound to the tailnet address, `--refuse-public`; Linux without the app gets the pinned headless server |
| `just orca-pair HOST [NAME]` | a client | asks HOST for an access link over ssh and adds it to this Orca without printing it |

Plugins that run code need a one-time approval in Orca; setup prints the command. Clusters need no Orca server: Orca
reaches them as SSH targets.

## Agents

`just agent-clis` installs missing agent CLIs; `just agents` (re)runs the coresearch agent layer; `just private` fetches
the private layer. File ownership: [agent-environment.md](agent-environment.md).

## Checks

| Command | Checks | Needs |
| --- | --- | --- |
| `just verify` | secret scan, public boundary, shell syntax, manifests, backup dry-run, installer and `get.sh`, every host class rendered into an empty HOME; CI runs it on every push | nothing |
| `just shellcheck` | shell warnings and errors in every script; CI runs it too | shellcheck |
| `just render-matrix` | the same render with externals (tmux and Vim themes load) | network |
| `just terminal-parity` | managed terminal files against this Mac's live home | the source Mac |
| `just cluster-e2e` | the one-liner twice in a rootless Rocky 9 container | Docker, network |
| `just orca-seed` | Orca imports seeded settings on first start | Docker, network |
| `just ubuntu-smoke` | Ubuntu laptop preview in a container | Docker |
| `just public-audit` | privacy review of tracked files (warnings) | nothing |
| push to a `setup-*` branch (`.github/workflows/setup.yml`; also weekly) | the one line, twice, on macOS (Apple silicon and Intel, without the runner's Homebrew) and Ubuntu; `just cluster-e2e`; `just orca-seed` | GitHub |

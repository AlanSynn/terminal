# AGENTS.md — workstation-bootstrap

This file is the operating contract for agents working in this repository. It
applies to the repo root and all child paths unless a deeper `AGENTS.md`
overrides it.

## Mission

Build and maintain Alan's workstation bootstrap repo so a new laptop (macOS,
Ubuntu) or a rootless cluster account can reproduce the terminal, dotfile,
tooling and AI-agent environment of the source Mac with one friendly command:

```bash
./install.sh
```

When `just` is already installed, plain `just` is an equivalent shortcut to
`./install.sh`; keep `just list` as the command-discovery path.

The human first-run experience must stay simple and menu-driven. The lower-level
engine, manifests, tests, and docs exist to make that one command safe,
auditable, and reproducible.

## Core boundaries

- `get.sh` is the one-line entry for a new machine
  (`/bin/bash -c "$(curl -fsSL .../get.sh)"`): it only clones and hands over to
  `install.sh`. Keep it small and free of install logic.
- `install.sh` is the friendly interface. Its first screen sets up everything
  for the detected machine with one Enter (decided by the user on 2026-11-27:
  one pasted line should apply the whole environment); `p` previews, `c` opens
  the detailed menu, whose real apply still needs `APPLY`. Without a terminal
  it previews unless `WB_INSTALL_ASSUME_YES=1`. Keep it free of user-facing
  install flags; `WB_INSTALL_*` variables preselect for automation.
- A real apply backs up every existing file chezmoi will change
  (`~/.local/state/workstation-bootstrap/backups/*-pre-apply/home.tar`)
  before it may use `--force`. Keep that ordering.
- `just cluster HOST` is the laptop-side one-liner for clusters: push secrets
  and private `data.json`, then run `get.sh` there non-interactively.
- `bootstrap.sh` is the deterministic automation engine. Use it for CI,
  tests, and scripted/debug flows.
- Host classes are `laptop-mac`, `laptop-ubuntu` and `cluster` (see
  `docs/environment-architecture.md`). Linux laptops mean Ubuntu only. Clusters
  are distribution-agnostic but rootless: never sudo, never Homebrew; pinned,
  checksum-verified binaries go to `~/.local/bin`. The cluster class was added
  on 2026-11-27 at the user's explicit request; do not broaden Fedora/Arch/Nix
  laptop scope unless asked.
- The current source Mac is the source of truth for dotfiles. Per-host
  differences live in `.chezmoidata/hostclasses.yaml` and preserve what each
  host runs today; unifying them is the user's decision.
- `legacy/` holds retired dotfiles (chezmoi-ignored, nothing deleted).
- `packages/` is the canonical install manifest surface.
- `inventories/current-machine/` is observed source-machine evidence. Do not
  treat inventory snapshots as automatic install requirements.
- `.omx/` is runtime state and is ignored. Do not treat it as source material
  for commits except when citing workflow evidence.

## Cleanup and change discipline

- Preserve behavior first. Before cleanup/refactor work, run or add the
  narrowest regression check that proves the current behavior.
- Prefer deletion, reuse, and simpler boundaries before new abstractions.
- Keep diffs small and scoped. Avoid broad rewrites of bootstrap, dotfiles, and
  docs in one commit.
- Do not add dependencies unless the user explicitly asks or there is a clear
  safety/reproducibility reason.
- If something looks duplicated, classify it before deleting:
  - intentional: `inventories/current-machine/*` vs `packages/*`
  - wrapper/engine boundary: `install.sh` vs `bootstrap.sh`
  - test convenience vs real implementation
  - historical planning vs live docs
- Keep legacy Init import helpers (`scripts/sanitize-import.sh`, `import-init*`)
  until the repo has been proven on real macOS and Ubuntu apply runs, unless the
  user explicitly retires them.

## Terminal parity rules

- Treat terminal dotfiles as high-sensitivity behavior:
  - `private_dot_config/shell/**` (shared by zsh and cluster bash)
  - `dot_zshrc.tmpl`, `dot_zprofile.tmpl`, `private_dot_zshenv`
  - `dot_bashrc.tmpl`, `dot_bash_profile` (clusters; also read by `ssh host cmd`)
  - `dot_tmux.conf.tmpl`, `dot_vimrc`
  - `dot_gitconfig.tmpl`
  - `private_dot_ssh/**`
  - `private_dot_gnupg/**`
  - agent settings: `dot_claude/**`, `dot_codex/**`, `dot_pi/**`,
    `private_dot_config/opencode/**`, `private_dot_config/coresearch/**`
- For terminal/dotfile changes, run template/syntax checks,
  `test/render-matrix.sh` (clean-home acceptance for every host class) and,
  when on the source machine, `test/terminal-parity.sh`.
- Shell files sourced before an interactive guard must stay silent, fast and
  offline: scp, rsync, `ssh host cmd`, agent tool shells and Slurm jobs pass
  through them.
- Never manage files below a directory that may be a symlink on a cluster home
  (PACE links `~/.local`, `~/.vim`, `~/.pi`, `~/.cache`): chezmoi replaces a
  symlinked directory with a real one. `.chezmoiignore` skips such directories;
  put cluster files under `~/.config`.
- Settings files that other programs also write (`~/.claude/settings.json`,
  `~/.codex/config.toml`, `~/.pi/agent/settings.json`) are fill-only `modify_`
  merges that emit the input unchanged when nothing is missing. Do not turn them
  into whole-file templates.
- Do not remove shell aliases/functions/settings as "cleanup" without proving
  they are unused or intentionally retired.
- Keep generated or secret-bearing runtime files out of git.

## Security and privacy rules

- Never commit private keys, tokens, service account files, raw credentials, or
  password-manager exports.
- Prefer templates, placeholders, and password-manager references over
  plaintext secret values.
- SSH host/user/routing metadata lives only in the private layer (see above).
- `AlanSynn/terminal` is PUBLIC by the user's decision (2026-11-27), so a new
  machine can start with one `curl` line. Its history was rewritten on
  2026-11-27 to drop the ssh host configs.
- Personal metadata never enters this repo, not even encrypted: ssh host aliases,
  users and addresses, allocation or project paths, personal agent trust text,
  private repo names/URLs and 1Password references live in the private layer,
  the private repo `AlanSynn/terminal-private` cloned to
  `~/.config/terminal-private` (`scripts/lib/private.sh`,
  `scripts/private-layer.sh`). Public templates read it only through
  `.chezmoitemplates/private-data` or ssh `Include`, and must render with
  public defaults when it is absent. Clusters receive `data.json` by
  `just private-push HOST`; do not put GitHub credentials on shared hosts.
- `just public-boundary` (part of `just verify`) fails when a value from the
  local private layer, an ssh HostName/User directive or an IPv4 literal shows
  up in a publishable file. Never weaken it to make a commit pass.
- Secrets live only in `~/.config/secrets/env` (0600, managed by
  `scripts/secrets.sh`, never by chezmoi). Tool configs reference them through
  environment variables (`${Z_AI_API_KEY}`). Previews must go through
  `scripts/lib/redact.sh`.
- Before commits that touch secrets, SSH, backup, inventory, or public-readiness
  surfaces, run:

```bash
scripts/verify-no-secrets.sh
just public-boundary
just private-risk-audit
just public-audit
```

## Backup and migration rules

- Large user directories (`Downloads`, `Documents`, `Workspace`, media, etc.)
  are not managed by git or chezmoi.
- Use `backup/user-dirs.json` plus `scripts/backup-user-dirs.sh` and
  `scripts/restore-user-dirs.sh` for external-drive migration.
- Always dry-run backup/restore first.
- Assume backup destinations may contain sensitive data; prefer encrypted
  APFS/LUKS/FileVault-protected drives and physical custody.

## Verification commands

Use the smallest check that proves the claim, then widen when risk is higher.

Common checks:

```bash
bash -n install.sh bootstrap.sh scripts/*.sh scripts/lib/*.sh test/*.sh
test/installer-smoke.sh
test/smoke-bootstrap.sh
scripts/verify-no-secrets.sh
just verify
```

Additional checks by change type:

```bash
test/manifest-consistency.sh        # package/app/extension manifest changes
test/backup-plan-dry-run.sh         # backup/restore changes
test/terminal-parity.sh             # terminal dotfile changes on source Mac
test/render-matrix.sh               # dotfile/agent changes: every host class in an empty HOME
test/cluster-e2e.sh                 # installer/cluster changes: one-liner twice in a rootless Rocky 9 container
just public-audit                   # public/private surface changes
just public-boundary                # anything that might carry personal metadata
just private-risk-audit             # operational security changes
```

Expected non-blocking warnings on the current source machine may include
optional missing `shellcheck`, `chezmoi init` guidance, and incomplete local
Homebrew bundle state. Report them, but do not hide them.

## Documentation rules

- Keep `README.md` as the polished front door.
- Keep `docs/bootstrap-flow.md` as the implementation flow reference.
- Keep `docs/environment-architecture.md` as the design and decision record for
  host classes, clusters, secrets and agents, and `docs/agent-environment.md` as
  the agent file ownership table.
- Keep `docs/repo-surface-review.md` as the source of truth for retained legacy
  surfaces and cleanup candidates.
- Treat `masterplan.md` as historical Init v2 planning context, not the daily
  guide.
- If changing first-run behavior, update both README and the relevant docs.

## Commit protocol

Use Lore-format commit messages:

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

Report final results with changed files, simplifications, verification evidence,
and remaining risks.

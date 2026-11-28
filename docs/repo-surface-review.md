# Repo Surface Review

This review answers whether workstation-bootstrap currently has unnecessary legacy code, strange scripts, or too much documentation.

## Verdict

The repo is not fundamentally bloated, but its **first-run surface was too noisy**: README mixed quick start, migration policy, backup layout, terminal parity, and verification details. The right cleanup is to make `install.sh` + README the polished front door and keep detailed docs as references.

Latest cleanup pass:

- Added root `AGENTS.md` so future agents have repo-specific best practices,
  verification gates, security rules, terminal parity rules, and Lore commit
  guidance without re-deriving them from chat history.
- Removed `test/verify-no-secrets.sh`, which was only a one-line wrapper around
  `scripts/verify-no-secrets.sh`. The canonical entrypoints are now the script
  itself and `just secret-scan`.
- 2026-11-27: re-based the dotfiles on the current source Mac. The May 2026 Init
  dotfiles that neither the Mac nor the PACE account used (`dot_zshrc.tmpl`,
  `dot_zshrc.alan.tmpl`, `dot_shell.alan`, `dot_zshenv.tmpl`, `dot_tmux.conf`,
  `dot_tmux.conf.local`, `dot_vimrc`, `dot_fzf.zsh`, `dot_gitignore`, the old
  opencode and `llm` configs) moved to `legacy/` with per-file evidence in
  `legacy/README.md`. Nothing was deleted.

## Keep as first-class surfaces

| Surface | Why keep |
| --- | --- |
| `get.sh` | One-line entry for a new machine: clone or fast-forward, print the commit, hand over to `install.sh`. |
| `scripts/cluster-setup.sh`, `scripts/next-steps.sh`, `test/cluster-e2e.sh` | `just cluster HOST` (laptop-side one-liner for clusters), the closing "left for you" summary, and the from-scratch container acceptance. |
| `scripts/private-layer.sh`, `scripts/lib/private.sh`, `scripts/onepassword.sh`, `scripts/verify-public-boundary.sh` | The public/private split: private layer fetch and push, 1Password unlock, boundary check. |
| `install.sh` | Interface-first entrypoint: one command, numbered menu choices, dry-run default, no normal install flags. |
| `bootstrap.sh` | Deterministic install engine used by the wrapper and scripts. |
| `AGENTS.md` | Repo-local operating contract for future coding agents. |
| `Justfile` | Discoverable local task index. |
| `packages/` | Declarative install manifests for Homebrew, MAS, apt, VS Code, npm/bun/uv/cargo. |
| `.chezmoi*`, `dot_*`, `private_dot_*` | Core terminal parity and dotfile render source. |
| `.chezmoidata/`, `.chezmoitemplates/` | Host-class data, pins and agent defaults; detection partials. |
| `scripts/agents/`, `scripts/agent-layer.sh`, `scripts/secrets.sh` | Fill-only settings merges, coresearch agent layer with private repos from the private layer, the one secrets file. |
| `scripts/install-*`, `scripts/setup-*` | Stage-specific install implementation. |
| `scripts/verify-*`, audit scripts, `test/` | Safety and regression checks. |
| `backup/`, `scripts/backup-user-dirs.sh`, `scripts/restore-user-dirs.sh` | External-drive emergency migration flow. |

## Keep, but do not feature in quick start

| Surface | Classification | Reason |
| --- | --- | --- |
| `masterplan.md` | Historical planning record | Useful context from Init v2 design, but too long for daily use. README should point to it only as history. |
| `scripts/sanitize-import.sh` | Legacy/re-import utility | Useful if importing from old Init again; not part of normal install. |
| `import-init*` Just recipes | Legacy/re-import utility | Hide below first-run workflow; keep until the new repo has been proven on real machines. |
| `legacy/` | Retired dotfiles | chezmoi-ignored; kept with evidence so functions worth salvaging can be ported to `~/.config/shell/interactive.sh`. |
| `docs/nix-phase2.md` | Deferred note | Tiny and harmless; keep as explicit non-goal until Nix is revisited. |
| `docs/linux-support.md`, `docs/macos-support.md` | Platform reference shards | Small, useful scope boundaries; possible future consolidation. |
| `docs/public-repo-readiness.md`, `docs/private-repo-security-review.md`, `docs/secrets-policy.md` | Security policy | Important because public/private safety is not obvious from README alone. |

## Future cleanup candidates

Do not delete these in this pass; revisit after a real macOS/Ubuntu apply:

1. Archive `masterplan.md` under `docs/history/` once the repo is proven.
2. Remove or archive `scripts/sanitize-import.sh` and `import-init*` after no more Init imports are expected.
3. Consolidate tiny platform notes into `docs/bootstrap-flow.md` if they stop changing.
4. Decide whether Nix remains a phase-2 note or should be removed entirely.
5. Add a generated command reference if `Justfile` grows further.
6. Revisit stale non-behavioral comments in terminal dotfiles only with a
   terminal-parity check, because even harmless dotfile edits can create noisy
   source-machine diffs.

## Apparent duplicates that are intentional

| Pattern | Why it stays |
| --- | --- |
| `inventories/current-machine/*.txt` and `packages/*.txt` | Inventory files are observed current-machine evidence; package files are curated canonical manifests. |
| `install.sh` and `bootstrap.sh` | Wrapper/engine boundary: human TTY UX vs deterministic automation. |
| Security docs split across public/private/secrets files | Each file covers a different failure mode: accidental public exposure, private-repo operational risk, and high-confidence secret prevention. |

## Why not delete more now?

- The repo is still migration-critical; deleting provenance or import safety tools too early makes recovery harder.
- Security docs are intentionally separate because public-readiness, private operational risk, and secret policy answer different failure modes.
- Backup docs are longer because external-drive mistakes can destroy or leak user data.

## UX decision

The polished path is:

```bash
./install.sh
```

Advanced automation/debugging can still run the lower-level engine:

```bash
./bootstrap.sh --dry-run --hostclass laptop-mac --tier cli
just --list
```

This keeps the first-run experience menu-driven while preserving deterministic lower-level commands for tests and CI.

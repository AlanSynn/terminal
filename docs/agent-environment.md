# Agent environment: who owns which file

Claude Code, Codex, opencode and pi each mix user configuration with machine state, and several programs write the
same files. Each path below has one owner. "Fill-only" means the repo adds keys that are missing and never changes an
existing value; the merge emits the input bytes unchanged when nothing is missing (`scripts/agents/merge_json.py`,
`scripts/agents/merge_toml.py`, defaults in `home/.chezmoidata/agents.json`).

| Path | Owner | Notes |
| --- | --- | --- |
| `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.pi/agent/AGENTS.md`, `~/.config/opencode/AGENTS.md` | coresearch `host install` | Generated from coresearch `host/`; never edit the generated files. |
| `~/.claude/skills`, `~/.codex/skills`, `~/.pi/agent/skills` links; `~/.codex/rules/coresearch.rules`; `~/.local/bin/glm-delegate` | coresearch `host install` | Includes external skills from `~/.config/coresearch/skills.json`. |
| `~/.config/coresearch/skills.json` | chezmoi template | Skills of the private repos listed in the private layer (`~/.config/terminal-private/data.json`); on clusters only for repos cloned there; `{}` without the private layer. |
| `~/.claude/settings.json` | fill-only merge (`home/dot_claude/modify_settings.json.tmpl`) with four targeted repairs: missing `permissions.ask` rules are added, `statusLine.command` is pointed at this home, the public `autoMode.environment` text is upgraded once to the private layer's, and Orca hooks are removed on hosts without Orca | Also written by Claude (`/config`, `/effort`), coresearch (ask rules, effort) and Orca (hooks, on laptops). On clusters, Orca hooks and the old `apply-host.sh` self-heal hook are stripped. `statusLine.command` is reset when it points at a missing file. |
| `~/.claude/statusline.py`, `~/.claude/themes/catppuccin-latte.json` | chezmoi, whole file | |
| `~/.codex/config.toml` | fill-only merge (`home/dot_codex/modify_private_config.toml.tmpl`) | Codex owns project trust entries, `[hooks.state]`, notices and marketplaces; the desktop app owns `[desktop]` and `notify`. Clusters add `check_for_update_on_startup = false`. |
| `~/.codex/astra.config.toml`, `~/.codex/ultra.config.toml` | chezmoi, whole file | Profiles (`codex --profile astra`). |
| `~/.codex/rules/default.rules` | Codex | Accumulated one-off approvals; never synced. |
| `~/.pi/agent/settings.json` | fill-only merge | `glm-latest-sync` rewrites `defaultModel`; pi writes changelog fields. |
| `~/.pi/agent/mcp.json` | chezmoi `create_` (0600) | Uses `${Z_AI_API_KEY}`; an existing file is kept (run `just secrets-migrate` to replace a literal key). |
| `~/.pi/agent/agents/*.md` | chezmoi `create_` | `glm-latest-sync` rewrites their `model:` lines. |
| `~/.pi/agent/prompts/*.md`, `~/.pi/agent/extensions/subagent/*` | chezmoi, whole file | |
| `~/.config/opencode/opencode.json` | chezmoi `create_` | `glm-latest-sync` rewrites `model`. |
| `~/.ccv.sh`, `~/.ccv-providers.sh` | chezmoi, whole file | `ccv -g` reads `Z_AI_API_KEY` from the environment. |
| `~/.local/bin/glm-latest-sync` (+ macOS LaunchAgent) | chezmoi (laptops) | LaunchAgent written by `home/.chezmoiscripts/run_onchange_after_50-macos-glm-latest-sync.sh.tmpl`. |
| `~/.config/secrets/env` | `scripts/secrets.sh` | Never in git or chezmoi; 0600. Filled from 1Password through the private layer's `secrets.refs`. |
| `~/.config/terminal-private/**` | the private repo `AlanSynn/terminal-private` (`scripts/private-layer.sh`) | ssh host files, `data.json` (trust text, private repos), `secrets.refs`. chezmoi ignores it. |
| `auth.json` files, `~/.claude.json`, sessions, transcripts, sqlite state, `~/.config/opencode/service.json` | the tool | Logins and runtime state; never synced. |
| Orca artifacts (`~/.codex/hooks.json`, opencode `tui.json`/`cli.json` plugins, pi `extensions/orca-*`, `~/.agents/skills/orca-cli`) | Orca (laptops) | Not managed. |
| `~/.orca/keybindings.json` | chezmoi, whole file (laptops) | Refreshed from the source Mac by `just capture orca`. |
| Orca plugins, skills | `scripts/orca.sh setup` | Plugin list in `packages/orca-plugins.txt`; skills via `orca skills update --all`. |
| Orca settings (Orca's database) | Orca | Captured (filtered) into the private layer's `orca/settings.json`; seeded only into a fresh install. |

Retired: `~/.claude/apply-host.sh` and `~/.claude/host-env/*.json`. Their job (statusline path, per-host `autoMode`
environment text, Orca hook stripping) is now the fill-only merge with host-class data. The old `host-env/mac.json`
described a single project and is not carried over; the laptop text comes from the Mac's current `settings.json`.

## Install and reconcile

```bash
just agent-clis       # missing claude / codex / opencode / pi via vendor installers, pinned in packages/versions.json
just private          # private layer (needed for private skill repos and personal trust text)
just agents           # clone coresearch (+ private repos from the private layer) if missing, host install, host check
just secrets-status   # names and modes only, never values
```

`chezmoi apply` runs the agent layer automatically when coresearch's HEAD, a private repo's HEAD or the private layer
changes. coresearch and the private repos are cloned once and then pulled only by `just update` (and by every cluster
run): a clean checkout that can fast-forward is updated, one with local edits, on another branch or diverged is left as
it is with a warning, and the next `chezmoi apply` reinstalls the agent layer from the new HEAD. On a fresh machine run `just private` and `just agents` after `gh auth login` (or after `just op-github-key`)
so the private repos and their skills are added. Building a private repo's own CLI stays in that repo (its
`install_hint`).

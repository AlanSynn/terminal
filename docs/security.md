# Security

The repo is public. Nothing secret or personal is published, not even encrypted.

## What goes where

| Kind | Where | Never |
| --- | --- | --- |
| Private keys, tokens, OAuth caches, browser sessions, Keychain or password-manager exports | nowhere in git; tools keep their own | committed, previewed, printed |
| API keys | `~/.config/secrets/env` (0600, `scripts/secrets.sh`), filled from 1Password via `secrets.refs` | in a managed file or a tool config (configs say `${Z_AI_API_KEY}`) |
| ssh host aliases, users, addresses, allocation paths, private repo names, trust text, 1Password references, tailnet name and id, Orca settings | private layer `~/.config/terminal-private` (private GitHub repo) | in this repo |
| The GitHub SSH key | 1Password (SSH agent); only the public half is on disk | on shared hosts |

Clusters get `data.json` and the secrets file pushed from a laptop; they hold no GitHub credential.

## Checks

| Check | Fails when |
| --- | --- |
| `just secret-scan` (`scripts/verify-no-secrets.sh`) | a high-confidence secret pattern is in a tracked file |
| `just public-boundary` | a value from the local private layer, an ssh `HostName`/`User` directive or an IPv4 literal is in a publishable file |
| `just public-audit` | (warnings) emails, usernames, hostnames and similar privacy metadata in tracked files |

Before a commit that touches secrets, ssh, backups, captured state or the public surface: `just secret-scan`,
`just public-boundary`, `just public-audit`. Never weaken a check to make a commit pass. Previews and diffs go through
`scripts/lib/redact.sh` (`just chezmoi-diff`, not a raw `chezmoi diff`).

Captured state is filtered before it is written: Orca settings drop anything named like a key, token, cookie, secret,
password, credential, account, session or id, plus paths and machine names (`scripts/orca.sh`), and still go only to
the private layer. macOS preferences come from a fixed catalog of user choices; home paths are stored as `$HOME/...`.

## Known risks

| Risk | Mitigation |
| --- | --- |
| `credential.helper = store` (kept for non-GitHub HTTPS remotes such as Overleaf) writes `~/.git-credentials` in plaintext | GitHub uses `gh auth git-credential`; move the others to a keychain helper when possible |
| Setup runs upstream installers (Homebrew, the agent CLIs' vendor scripts, Tailscale's apt script) | run on a trusted network; versions the repo downloads itself are pinned with published digests |
| Exported API keys are inherited by every child process (and by Slurm jobs) | keep the secrets file small; prefer per-command injection (`op run`) for rarely used keys |
| The external backup drive holds whole home folders | encrypted volume, physical custody; see [backup.md](backup.md) |
| A stolen laptop with an unlocked 1Password | 1Password's own lock policy; revoke the GitHub key (`gh ssh-key delete`) and rotate API keys |
| Orca access links grant control of an Orca server | they go from server to client over ssh and are never printed; Orca serves only tailnet/LAN addresses (`--refuse-public`); revoke in Settings → Shared Server Access |

## If something leaks

1. Rotate the credential first (GitHub, the API provider, 1Password item), then remove it from the repo.
2. Rewriting history does not unpublish a public commit: GitHub serves old commits by SHA until it garbage-collects
   them; a GitHub Support request speeds that up.
3. Add the pattern to `scripts/verify-no-secrets.sh` or the boundary check so it cannot recur.

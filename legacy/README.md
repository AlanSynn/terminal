# legacy/

Dotfiles imported from the old Init repo in May 2026 that neither the current source Mac nor the PACE account uses.
chezmoi ignores this directory, so nothing here is applied. Nothing was deleted: the files moved here on 2026-11-27
when the repo was re-based on the current Mac.

Evidence that they were unused at the time of the move:

| File | Evidence |
| --- | --- |
| `dot_zshrc.tmpl` (oh-my-zsh + pure, sources `~/.zshrc.alan`) | The Mac's `~/.zshrc` uses starship and never sources `~/.zshrc.alan`. |
| `dot_zshrc.alan.tmpl`, `dot_shell.alan` | `~/.zshrc.alan` and `~/.shell.alan` do not exist on the Mac; PACE's `~/.bashrc` does not source them. |
| `dot_zshenv.tmpl` | Replaced by `private_dot_zshenv` at the repo root, which sources `~/.config/shell/env.sh`. |
| `dot_tmux.conf`, `dot_tmux.conf.local` (oh-my-tmux) | The Mac and PACE both run a Catppuccin/TPM `~/.tmux.conf`; `~/.tmux.conf.local` is absent on the Mac. |
| `dot_vimrc` | `~/.vimrc` is absent on the Mac; PACE's `~/.vimrc` is a different file. |
| `dot_gitignore` | Never applied: `.chezmoiignore` lists `.gitignore` (the repo's own file), which also matched `~/.gitignore`. Git's global excludes live in `~/.config/git/ignore`. |
| `dot_fzf.zsh` | The Mac's `.zshrc` loads fzf through the oh-my-zsh `fzf` plugin, not `~/.fzf.zsh`. |
| `private_dot_config/opencode/` | Gemini/Antigravity provider config; the Mac's opencode now uses `zai-coding-plan`. |
| `private_dot_config/llm/` | Simon Willison's `llm` model list; `llm` is not installed on the Mac. |

Worth salvaging if wanted again (port into `~/.config/shell/interactive.sh`, do not re-enable whole files):

- `dot_shell.alan`: `gcllm`/`gstashllm`/`gillm` (LLM-written commit messages), `gi` (gitignore.io), `vcreate`/
  `vactivate`/`vdeactivate` (venv helpers), `pyclean`, `dps`/`dpsa` (docker ps).
- `dot_zshrc.alan.tmpl`: aliases `ll`, `lg` (lazygit), `did` (dated notes), `yt`; `FZF_DEFAULT_OPTS`. It also wrote API
  keys from the environment into a plain file, which the current design replaces with `~/.config/secrets/env`.

# ~/.config/shell/interactive.sh - managed by workstation-bootstrap (chezmoi).
# Shared interactive aliases and functions for zsh and bash. Sourced only by
# interactive shells (.zshrc, the interactive part of .bashrc).

# Update bun global packages (bunup on the Mac, bunupdate on PACE: both kept).
alias bunup='(cd ~/.bun/install/global && bun update --latest && cd -)'
alias bunupdate='(cd ~/.bun/install/global && bun update --latest)'

# Codex without approvals or sandbox (PACE habit).
alias codexd="codex --dangerously-bypass-approvals-and-sandbox"

# ccv - Claude Code variants (~/.ccv.sh, ~/.ccv-providers.sh)
[ -f "$HOME/.ccv.sh" ] && . "$HOME/.ccv.sh"
true

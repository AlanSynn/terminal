# ~/.config/shell/ssh-agent.sh - managed by workstation-bootstrap (chezmoi); from PACE ~/.ssh/agent-init.sh.
# Shared ssh-agent bootstrap for bash/zsh on login and Slurm interactive nodes.
# Source this from ~/.bashrc and ~/.zshrc.
# Behavior:
# - Reuses one ssh-agent socket per user+host.
# - Prompts for ~/.ssh/id_ed25519 only in interactive TTY shells.
# - Never prompts in non-interactive shells/batch jobs.
# - Safe to source even when the caller has `set -e` enabled.

if command -v ssh-agent >/dev/null 2>&1 && command -v ssh-add >/dev/null 2>&1; then
    _ssh_agent_host="$(hostname -s 2>/dev/null || hostname 2>/dev/null || echo unknown)"
    _ssh_agent_user="${USER:-$(id -un 2>/dev/null || id -u 2>/dev/null || echo user)}"

    _ssh_agent_base="${XDG_RUNTIME_DIR:-}"
    if [ -z "$_ssh_agent_base" ] || [ ! -d "$_ssh_agent_base" ] || [ ! -w "$_ssh_agent_base" ]; then
        _ssh_agent_base="/tmp"
    fi

    _ssh_agent_dir="$_ssh_agent_base/ssh-agent-$_ssh_agent_user-$_ssh_agent_host"
    if mkdir -p "$_ssh_agent_dir" 2>/dev/null; then
        chmod 700 "$_ssh_agent_dir" 2>/dev/null || true
        export SSH_AUTH_SOCK="$_ssh_agent_dir/agent.sock"

        if ssh-add -l >/dev/null 2>&1; then
            _ssh_agent_status=0
        else
            _ssh_agent_status=$?
        fi

        # ssh-add status: 0 = agent has identities, 1 = agent reachable but empty,
        # 2+ = no reachable agent/stale socket.
        if [ "$_ssh_agent_status" -gt 1 ]; then
            rm -f "$SSH_AUTH_SOCK" 2>/dev/null || true
            eval "$(ssh-agent -a "$SSH_AUTH_SOCK" -s)" >/dev/null
            if ssh-add -l >/dev/null 2>&1; then
                _ssh_agent_status=0
            else
                _ssh_agent_status=$?
            fi
        fi

        _ssh_key="$HOME/.ssh/id_ed25519"
        _ssh_pub="$HOME/.ssh/id_ed25519.pub"
        _ssh_loaded=1

        if [ -r "$_ssh_pub" ]; then
            _ssh_pub_prefix="$(awk 'NR==1 {print $1 " " $2; exit}' "$_ssh_pub")"
            if [ -n "$_ssh_pub_prefix" ] \
                && ssh-add -L 2>/dev/null | awk '{print $1 " " $2}' | grep -Fqx "$_ssh_pub_prefix"; then
                _ssh_loaded=0
            fi
        elif ssh-add -l >/dev/null 2>&1; then
            _ssh_loaded=0
        fi

        case $- in
            *i*) _ssh_interactive=1 ;;
            *) _ssh_interactive=0 ;;
        esac

        if [ "$_ssh_loaded" -ne 0 ] \
            && [ "$_ssh_interactive" -eq 1 ] \
            && [ -t 0 ] \
            && [ -r "$_ssh_key" ]; then
            ssh-add "$_ssh_key" </dev/tty || true
        fi
    fi

    unset _ssh_agent_host _ssh_agent_user _ssh_agent_base _ssh_agent_dir \
        _ssh_agent_status _ssh_key _ssh_pub _ssh_pub_prefix _ssh_loaded _ssh_interactive
fi
true

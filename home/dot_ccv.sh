# ccv — Claude Code Variants
# Source this from .bashrc / .zshrc
#
# ccv starts Claude Code with nothing in the way of an unattended session:
#
#   permissions   skipped (--dangerously-skip-permissions); only the `ask`
#                 rules in ~/.claude/settings.json still prompt
#   Code Mode     on (experimental): Claude writes JavaScript that makes
#                 several tool calls in one step
#   output style  Proactive: start on the task and state assumptions instead
#                 of stopping to ask
#
# ccv flags (single-dash, single-char, combinable):
#   -r  resume session
#   -a  auto mode instead of skipped permissions (a classifier reviews actions)
#   -y  no-op: skipped permissions are already the default
#   -g  use GLM backend (z.ai); Code Mode is not available there, so it is off
#
# claude's long options pass through as-is. Single-letter flags are ccv's, so
# claude's own -p, -c and -r do not reach it; write --print, --continue:
#   ccv -gr --model glm-4.7 --verbose
#   ccv --continue
#   ccv --help
#
# A session started with Code Mode on resumes only with it on, so resume a
# ccv session with `ccv -r`.

source "${HOME}/.ccv-providers.sh"

ccv() {
  # Providers in ~/.ccv-providers.sh append to _ccv_env and may clear
  # _ccv_code_mode.
  local _ccv_code_mode=1
  local _ccv_env=()
  local _ccv_mode_args=(--dangerously-skip-permissions)
  local claude_args=()

  _ccv_parse_flags "$@" || return 1

  # A --settings passed later on the command line replaces ccv's own.
  local cmd=(env)
  [[ "$_ccv_code_mode" == 1 ]] && cmd+=("CLAUDE_CODE_EXPERIMENTAL_CODE_MODE=1")
  cmd+=("${_ccv_env[@]}" claude "${_ccv_mode_args[@]}" --settings '{"outputStyle":"Proactive"}' "${claude_args[@]}" "${_ccv_positional[@]}")
  "${cmd[@]}"
}

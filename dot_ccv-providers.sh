# ccv-providers — Shared provider definitions for ccv / ralph
# Each provider is a function: _ccv_provider_<letter>
# It appends env vars to the _ccv_env array.
#
# This machine keeps no key here: -g reads the Z.AI key that ~/.zshenv exports
# as Z_AI_API_KEY.

# GLM through z.ai's Anthropic-compatible endpoint. Code Mode needs Claude
# models on a direct Anthropic connection, so it stays off on this provider.
_ccv_provider_g() {
  if [[ -z "${Z_AI_API_KEY:-}" ]]; then
    echo "ccv: -g needs Z_AI_API_KEY, which ~/.zshenv exports" >&2
    return 1
  fi
  _ccv_code_mode=0
  _ccv_env+=(
    "ANTHROPIC_AUTH_TOKEN=$Z_AI_API_KEY"
    "ANTHROPIC_BASE_URL=https://api.z.ai/api/anthropic"
    "API_TIMEOUT_MS=3000000"
    "ANTHROPIC_DEFAULT_HAIKU_MODEL=glm-4.7-flash"
    "ANTHROPIC_DEFAULT_SONNET_MODEL=glm-4.7"
    "ANTHROPIC_DEFAULT_OPUS_MODEL=glm-4.7"
  )
}

# _ccv_provider_o() {
#   _ccv_env+=(
#     "ANTHROPIC_BASE_URL=http://localhost:11434/v1"
#     "ANTHROPIC_DEFAULT_SONNET_MODEL=qwen2.5"
#   )
# }

# Shared flag parser — populates _ccv_env, claude_args, _ccv_positional
# Returns 1 on unknown flag.
#
# Parsing rules:
#   -<chars>          ccv short flags (a/r/y + providers), parsed per-char
#   --flag=value      claude passthrough (single token)
#   --flag value      claude passthrough (flag + next arg consumed as value)
#   anything else     positional (_ccv_positional)
_ccv_parse_flags() {
  _ccv_positional=()
  local _expect_value=false
  for arg in "$@"; do
    # Previous --flag expects a value arg
    if $_expect_value; then
      claude_args+=("$arg")
      _expect_value=false
      continue
    fi

    # --flag=value → passthrough as single token
    if [[ "$arg" == --*=* ]]; then
      [[ "$arg" == --permission-mode=* ]] && _ccv_mode_args=()
      claude_args+=("$arg")
      continue
    fi

    # --flag (no =) → passthrough, next arg is its value
    if [[ "$arg" == --* ]]; then
      # A permission mode given explicitly replaces ccv's default.
      [[ "$arg" == --permission-mode || "$arg" == --dangerously-skip-permissions ]] && _ccv_mode_args=()
      claude_args+=("$arg")
      _expect_value=true
      continue
    fi

    # -<chars> → ccv short flags
    if [[ "$arg" == -[a-zA-Z]* ]]; then
      local flags="${arg#-}"
      while [[ -n "$flags" ]]; do
        local f="${flags:0:1}"
        case "$f" in
          y) ;;  # skipped permissions are the default
          a) _ccv_mode_args=(--permission-mode auto) ;;
          r) claude_args+=("--resume") ;;
          *)
            if declare -f "_ccv_provider_$f" > /dev/null 2>&1; then
              "_ccv_provider_$f" || return 1
            else
              echo "unknown flag -$f" >&2
              echo "available providers: $(compgen -A function _ccv_provider_ 2>/dev/null | sed 's/_ccv_provider_/-/g' | tr '\n' ' ')" >&2
              return 1
            fi
            ;;
        esac
        flags="${flags:1}"
      done
      continue
    fi

    # Anything else → positional
    _ccv_positional+=("$arg")
  done
}

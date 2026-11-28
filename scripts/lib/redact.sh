#!/usr/bin/env bash
# Redact secret-shaped values from a text stream (used for chezmoi diff previews, which
# would otherwise print a plaintext key that is about to be migrated out of ~/.zshenv).
redact_stream() {
  sed -E \
    -e 's/((export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*(KEY|TOKEN|SECRET|PASSWORD|PASS)[A-Za-z0-9_]*[[:space:]]*[=:][[:space:]]*)("?)[^"[:space:]$][^"[:space:]]{7,}("?)/\1\4<redacted>\5/g' \
    -e 's/(Bearer[[:space:]]+)[A-Za-z0-9._~+\/=-]{16,}/\1<redacted>/g' \
    -e 's/[A-Fa-f0-9]{32}\.[A-Za-z0-9]{16}/<redacted>/g' \
    -e 's/(gh[pousr]_|github_pat_|sk-(ant-)?|xox[abpr]-)[A-Za-z0-9_-]{16,}/\1<redacted>/g'
}

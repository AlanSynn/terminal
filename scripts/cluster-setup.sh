#!/usr/bin/env bash
# One command on a laptop sets up (or updates) a cluster account: push the secrets file and
# the private layer's data.json over ssh, then run the one-line installer there as host class
# cluster with a real apply and no questions. The cluster never holds a GitHub credential.
#
#   scripts/cluster-setup.sh HOST            HOST is an ssh alias (e.g. from the private layer)
#   WB_SITE=pace-phoenix scripts/cluster-setup.sh HOST   force the site instead of detecting it
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"
# shellcheck source=scripts/lib/private.sh
. "$ROOT_DIR/scripts/lib/private.sh"

host="${1:-}"
[[ -n "$host" ]] || die "usage: just cluster HOST   (an ssh alias that works without a password prompt)"
GET_URL="${WB_GET_URL:-https://raw.githubusercontent.com/AlanSynn/terminal/main/get.sh}"

info "checking ssh to $host"
ssh -o BatchMode=yes -o ConnectTimeout=15 "$host" true \
  || die "cannot reach $host without a prompt: log in once (ssh $host; VPN/2FA as needed) so the shared connection is open, then rerun"

if [[ -s "$HOME/.config/secrets/env" ]]; then
  "$ROOT_DIR/scripts/secrets.sh" push "$host"
else
  warn "no ~/.config/secrets/env on this laptop; the cluster gets no API keys (just secrets-pull first)"
fi
if [[ -f "$WB_PRIVATE_DIR/data.json" ]]; then
  "$ROOT_DIR/scripts/private-layer.sh" push "$host"
else
  warn "no private layer on this laptop; the cluster uses public defaults (just private first)"
fi

remote_env="WB_INSTALL_HOSTCLASS=cluster WB_INSTALL_ACTION=apply WB_INSTALL_ASSUME_YES=1 WB_INSTALL_AUDIT=none"
[[ -n "${WB_SITE:-}" ]] && remote_env="$remote_env WB_SITE=$(printf '%q' "$WB_SITE")"
[[ -n "${WB_INSTALL_TIER:-}" ]] && remote_env="$remote_env WB_INSTALL_TIER=$(printf '%q' "$WB_INSTALL_TIER")"
info "running the one-line installer on $host (host class cluster, real apply)"
# shellcheck disable=SC2029  # expanded here on purpose; $(curl ...) is escaped to run remotely
ssh -t "$host" "$remote_env /bin/bash -c \"\$(curl -fsSL $GET_URL)\""
success "cluster setup finished on $host"

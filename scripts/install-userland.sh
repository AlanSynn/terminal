#!/usr/bin/env bash
# Rootless tool install for cluster accounts: pinned, checksum-verified single binaries from
# packages/userland-linux.txt into ~/.local/bin (no sudo, no Homebrew). Skips a tool whose
# installed version already matches. Prints the PATH line the caller must export so the
# running installer can use the tools immediately.
#   scripts/install-userland.sh [--dry-run]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/log.sh
. "$ROOT_DIR/scripts/lib/log.sh"

DRY_RUN="${BOOTSTRAP_DRY_RUN:-0}"
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1
BIN_DIR="${WB_USERLAND_BIN:-$HOME/.local/bin}"
manifest="$ROOT_DIR/packages/userland-linux.txt"

[[ "$(uname -s)" == "Linux" ]] || { info "userland binaries are for Linux clusters; skipping on $(uname -s)"; exit 0; }
arch="$(uname -m)"
case "$arch" in
  x86_64|amd64) arch=x86_64 ;;
  aarch64|arm64) arch=aarch64 ;;
  *) die "unsupported architecture: $arch" ;;
esac

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  else shasum -a 256 "$1" | awk '{print $1}'; fi
}

installed_version() {
  local bin="$BIN_DIR/$1"
  [[ -x "$bin" ]] || return 1
  "$bin" --version 2>/dev/null | head -n 1 | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1
}

[[ "$DRY_RUN" == "1" ]] || mkdir -p "$BIN_DIR"
tmp_root="$(mktemp -d "${TMPDIR:-/tmp}/wb-userland.XXXXXX")"
trap 'rm -rf "$tmp_root"' EXIT

while read -r name version march url sha member; do
  [[ -z "$name" || "$name" == \#* ]] && continue
  [[ "$march" == "$arch" ]] || continue
  if [[ "$(installed_version "$name" || true)" == "$version" ]]; then
    success "$name $version present in $BIN_DIR"
    continue
  fi
  if [[ "$DRY_RUN" == "1" ]]; then
    printf '[dry-run] download %s, verify sha256 %s, install %s -> %s/%s\n' "$url" "${sha:0:12}…" "$member" "$BIN_DIR" "$name"
    continue
  fi
  work="$tmp_root/$name"; mkdir -p "$work"
  info "downloading $name $version"
  curl -fsSL --retry 3 -o "$work/archive.tar.gz" "$url"
  actual="$(sha256_of "$work/archive.tar.gz")"
  [[ "$actual" == "$sha" ]] || die "$name checksum mismatch (expected $sha, got $actual)"
  tar -xzf "$work/archive.tar.gz" -C "$work"
  install -m 0755 "$work/$member" "$BIN_DIR/$name.new"
  mv -f "$BIN_DIR/$name.new" "$BIN_DIR/$name"
  if [[ "$name" == "uv" && -x "$work/${member%/uv}/uvx" ]]; then
    install -m 0755 "$work/${member%/uv}/uvx" "$BIN_DIR/uvx"
  fi
  success "$name $version installed to $BIN_DIR/$name"
done < "$manifest"

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *) info "export PATH=\"$BIN_DIR:\$PATH\"  # for the rest of this installer run" ;;
esac

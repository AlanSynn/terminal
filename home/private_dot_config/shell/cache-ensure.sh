# ~/.config/shell/cache-ensure.sh - managed by workstation-bootstrap (chezmoi), cluster host class.
# Generalized from PACE ~/.local/lib/cache-ensure.sh (v3.3): the scratch root is no longer
# hard-coded; it comes from CACHE_ENSURE_ROOT (e.g. in ~/.config/shell/local.sh) or from the
# site's existing ~/scratch link. With neither, the pass does nothing.
#
# cache-ensure.sh — converge managed home->scratch symlinks to a healthy state.
# POSIX sh; safe to source from .bashrc, .zshenv, .zshrc, and sbatch scripts
# (tolerates set -euo pipefail). Kill switch: SKIP_CACHE_ENSURE=1.
# Test override: CACHE_ENSURE_ROOT=<dir on real scratch> redirects targets.
# Job knob: CACHE_ENSURE_FORCE=1 runs the bounded pass even when the stamp
# gate would skip it (sbatch templates set this so a wipe between submission
# and job start still heals inside the job).
#
# Design contract (round-3 reviewed 2026-09-30 on PACE-Phoenix; v3.3):
#   - Never rm anything; worst case of a bug is an extra empty directory.
#   - Every scratch-touching syscall bounded by timeout(1); the whole pass
#     runs in a killable child (hard 20s, KILL after 5) — a Lustre outage
#     degrades caches, never hangs shells or jobs (bounded for killable
#     hangs; a D-state wedge is not evictable by any timeout).
#   - Wrong-filesystem guard: target root fstype MUST be lustre|nfs. This
#     proves "mounted right", not "responsive" (lazystatfs caches fstype).
#   - A link pointing somewhere else is reported, never re-pointed (operator
#     intent outranks convergence); applies to dangling wrong-targets too.
#   - chmod 700 only on directories this pass actually created.
#   - Heal/create/warn events append to ~/.cache-ensure.log (byte-capped on
#     both note and warn paths); stderr warns only on interactive shells.
#   - Non-interactive shells rate-limit the pass to once/hour via dual stamps
#     (home + target root; skipped only when BOTH are fresh; stamps re-aged
#     with touch(1) only after a pass that actually ran).

_CE_ROOT=${CACHE_ENSURE_ROOT:-}
if [ -z "$_CE_ROOT" ] && [ -L "${HOME:-.}/scratch" ]; then
  _CE_ROOT=$(readlink "${HOME:-.}/scratch" 2>/dev/null)
fi
if [ -z "$_CE_ROOT" ]; then
  unset _CE_ROOT
  return 0 2>/dev/null || exit 0
fi
_CE_SELF=${HOME:-.}/.config/shell/cache-ensure.sh
_CE_LOG=${HOME:-.}/.cache-ensure.log

_cache_ensure_main() {
  _ce_cap() {  # byte-cap the log; safe under any caller
    [ "$(wc -c < "$_CE_LOG" 2>/dev/null || echo 0)" -gt 262144 ] || return 0
    tail -c 131072 "$_CE_LOG" > "$_CE_LOG.tmp.$$" 2>/dev/null || return 0
    mv "$_CE_LOG.tmp.$$" "$_CE_LOG" 2>/dev/null || :
    return 0
  }
  _ce_warn() {  # stderr only when interactive; always mirrored to the log
    if [ -t 2 ]; then printf 'cache-ensure: %s\n' "$1" >&2; fi
    printf '%s WARN %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$_CE_LOG" 2>/dev/null || :
    _ce_cap
    return 0
  }
  _ce_note() {  # heal/create evidence
    printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$_CE_LOG" 2>/dev/null || :
    _ce_cap
    return 0
  }

  if [ -z "${HOME:-}" ]; then
    if [ -t 2 ]; then printf 'cache-ensure: HOME unset; skipping\n' >&2; fi
    return 0
  fi

  # Required filesystem guard (bounded): target root must be live lustre|nfs.
  _ce_fs=$(timeout 5 stat -f -c %T "$_CE_ROOT" 2>/dev/null)
  case "$_ce_fs" in
    lustre|nfs) : ;;
    *) _ce_warn "target root not healthy (fstype '${_ce_fs:-unknown}'); skipping"; return 0 ;;
  esac

  _ce_ensure() {   # $1 = link path   $2 = managed target dir
    _ce_l=$1 _ce_t=$2
    if [ -e "$_ce_l" ] && [ ! -L "$_ce_l" ]; then
      _ce_warn "$_ce_l exists and is not the managed symlink; leaving alone"
      return 0
    fi
    if [ -L "$_ce_l" ]; then
      _ce_cur=$(timeout 5 readlink -- "$_ce_l" 2>/dev/null)
      if [ "$_ce_cur" != "$_ce_t" ]; then
        _ce_warn "$_ce_l points at '${_ce_cur:-?}' not '$_ce_t'; leaving alone"
        return 0
      fi
      if timeout 5 test -d "$_ce_l"; then
        return 0                                   # healthy fixed point
      fi
      _ce_note "healing dangling $_ce_l (target missing)"
    fi
    if ! timeout 5 test -d "$_ce_t" 2>/dev/null; then  # create+chmod only when absent
      if ! timeout 10 mkdir -p -- "$_ce_t" 2>/dev/null; then
        _ce_warn "cannot create $_ce_t"
        return 0
      fi
      timeout 5 chmod 700 -- "$_ce_t" 2>/dev/null || :
      _ce_note "created $_ce_t"
    fi
    if [ -L "$_ce_l" ]; then                       # was dangling-correct: healed in place
      timeout 5 test -d "$_ce_l" || _ce_warn "$_ce_l still dangling after target recreate"
      _ce_note "healed $_ce_l"
      return 0
    fi
    _ce_pd=$(dirname -- "$_ce_l" 2>/dev/null)      # fresh link: parent dir must exist
    if [ ! -d "$_ce_pd" ]; then
      timeout 5 mkdir -p -- "$_ce_pd" 2>/dev/null || :
    fi
    if ! timeout 5 ln -sfn -- "$_ce_t" "$_ce_l" 2>/dev/null; then
      _ce_warn "cannot link $_ce_l"
      return 0
    fi
    # TOCTOU guard: GNU ln -sfn silently DEPOSITS INTO a concurrently-created
    # real directory (rc 0) — verify the link landed where we aimed.
    if [ "$(timeout 5 readlink -- "$_ce_l" 2>/dev/null)" != "$_ce_t" ]; then
      _ce_warn "link creation diverged at $_ce_l"
      return 0
    fi
    _ce_note "created $_ce_l -> $_ce_t"
    return 0
  }

  _ce_ensure "$HOME/scratch" "$_CE_ROOT"
  _ce_ensure "$HOME/.cache"  "$_CE_ROOT/cache"
  # codex session store (scratch-resident since 2026-09; purge-class by user
  # decision: a wipe degrades to empty history, codex keeps working)
  _ce_ensure "$HOME/.codex/sessions" "$_CE_ROOT/home-offload/.codex/sessions"
  timeout 10 mkdir -p -- "$_CE_ROOT/bun-cache" "$_CE_ROOT/bun-tmp" 2>/dev/null || :
  return 0
}

# ---- child path: bounded pass (recursion sentinel) ----
if [ "${_CE_CHILD:-0}" = 1 ]; then
  _cache_ensure_main
  unset -f _cache_ensure_main 2>/dev/null
  return 0 2>/dev/null || :
fi

# ---- parent path: fork the bounded child ----
if [ "${SKIP_CACHE_ENSURE:-0}" != 1 ] \
   && command -v timeout >/dev/null 2>&1 && [ -r "$_CE_SELF" ]; then
  _ce_go=1
  if [ ! -t 2 ] && [ "${CACHE_ENSURE_FORCE:-0}" != 1 ]; then
    # Rate-limit non-interactive passes: skip only when BOTH stamps are
    # fresh. Two stamps because the tiers fail independently — a scratch
    # wipe removes the root stamp (stale) and opens the gate even though
    # the home stamp looks fine.
    _ce_go=0
    for _ce_s in "${HOME:-.}/.cache-ensure.stamp" \
                 "$_CE_ROOT/.cache-ensure.stamp"; do
      if [ ! -e "$_ce_s" ] \
         || [ -z "$(timeout 5 find "$_ce_s" -mmin -60 2>/dev/null)" ]; then
        _ce_go=1
        break
      fi
    done
    unset _ce_s
  fi
  if [ "$_ce_go" = 1 ]; then
    _ce_rc=0
    _CE_CHILD=1 timeout -k 5 20 /bin/sh -c '. "$1"' sh "$_CE_SELF" || _ce_rc=$?
    case $_ce_rc in
      0|124|137)                                   # ok / timed out / killed
        if [ ! -t 2 ]; then
          # touch, NOT ': >>': an append-open never re-ages an existing
          # file's mtime, which would permanently un-gate after hour one.
          for _ce_s in "${HOME:-.}/.cache-ensure.stamp" \
                       "$_CE_ROOT/.cache-ensure.stamp"; do
            touch -- "$_ce_s" 2>/dev/null || :
          done
          unset _ce_s
        fi
        ;;
      *)
        if [ -t 2 ]; then
          printf 'cache-ensure: bounded pass rc=%s\n' "$_ce_rc" >&2
        fi
        # 125/126/127 = the child never ran (fork/exec failure): a different
        # class from a bounded timeout — record it and do NOT stamp, so the
        # next invocation retries instead of blanking the pass for an hour.
        printf '%s WARN bounded pass rc=%s (child never ran; not stamping)\n' \
          "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$_ce_rc" >> "$_CE_LOG" 2>/dev/null || :
        ;;
    esac
  fi
fi
unset -f _cache_ensure_main 2>/dev/null
unset _CE_ROOT _CE_SELF _CE_LOG _ce_go _ce_rc _ce_fs _ce_cur _ce_l _ce_t
return 0 2>/dev/null || :

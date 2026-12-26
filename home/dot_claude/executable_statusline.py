#!/usr/bin/env python3
"""Claude Code statusline: model effort-level | ctx left | 5h limit | dir branch state | PR | clock.

A red 'thinking off' segment follows the model only when the session reports thinking disabled; an
enabled session shows nothing for it.
"""
import json
import os
import re
import subprocess
import sys
import time
import unicodedata
from datetime import datetime, timezone


def _fg(hex_rgb):
    """24-bit foreground escape for '#rrggbb'."""
    r, g, b = (int(hex_rgb[i:i + 2], 16) for i in (1, 3, 5))
    return f"\033[38;2;{r};{g};{b}m"


# Quiet Catppuccin Latte (https://catppuccin.com/palette): three grays carry everything, and
# color appears only when a limit needs attention.
C = {
    "reset": "\033[0m",
    "strong": _fg("#6c6f85"),  # Subtext0: values
    "soft": _fg("#8c8fa1"),    # Overlay1: labels and secondary details
    "faint": _fg("#acb0be"),   # Surface2: separators
    "warn": _fg("#df8e1d"),    # Yellow
    "bad": _fg("#e64553"),     # Maroon
}
SEP = f" {C['faint']}|{C['reset']} "

GIT_CACHE_TTL = 5  # seconds
# The TUI indents the status line 2 cells and truncates it with "…" 2 cells before the right
# edge (measured on v2.1.322 in a 160-column tmux pane), so the text may use COLUMNS - 4 cells.
TUI_MARGIN = 4
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")


def visible_width(s):
    """Terminal cells of s without ANSI colors; wide CJK = 2, combining = 0, ambiguous = 1."""
    w = 0
    for ch in ANSI_RE.sub("", s):
        if unicodedata.combining(ch):
            continue
        w += 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
    return w


def level_color(pct, warn, bad):
    """Plain below warn, yellow below bad, maroon at or above bad (pct rising = worse)."""
    return C["strong"] if pct < warn else (C["warn"] if pct < bad else C["bad"])


def clock():
    """Compact UTC + local date-time, e.g. '11/14 04:05Z · 11/13 23:05 EST'; UTC is the log time."""
    loc = datetime.now().astimezone()
    utc = loc.astimezone(timezone.utc)
    return (f"{C['strong']}{utc:%m/%d %H:%M}Z{C['reset']} {C['faint']}·{C['reset']} "
            f"{C['soft']}{loc:%m/%d %H:%M} {loc:%Z}{C['reset']}")


def append_clock(line, clk):
    """Append the clock after the last segment; wrap it to its own row when the TUI would cut it."""
    try:
        cols = int(os.environ.get("COLUMNS", "0"))
    except ValueError:
        cols = 0
    joined = f"{line}{SEP}{clk}" if line else clk
    if cols <= 0 or visible_width(joined) <= cols - TUI_MARGIN:
        return joined
    return f"{line}\n{clk}"


def git_info(cwd, session_id):
    """Branch, dirty flag, ahead/behind from one `git status -sb --porcelain` call, cached 5s."""
    cache = f"/tmp/cc-statusline-git-{session_id or 'anon'}"
    now = time.time()
    try:
        if os.path.exists(cache) and now - os.path.getmtime(cache) < GIT_CACHE_TTL:
            with open(cache) as f:
                return json.load(f)
    except Exception:
        pass
    info = None
    try:
        r = subprocess.run(
            ["git", "--no-optional-locks", "status", "-sb", "--porcelain"],
            cwd=cwd, capture_output=True, text=True, timeout=2)
        if r.returncode == 0:
            lines = r.stdout.splitlines()
            head = lines[0] if lines else ""
            branch = None
            ahead = behind = 0
            if head.startswith("## "):
                head = head[3:]
                if "..." in head:
                    branch, _, rest = head.partition("...")
                    if "[" in rest:
                        for tok in rest[rest.index("[") + 1:rest.index("]")].split(","):
                            tok = tok.strip()
                            if tok.startswith("ahead"):
                                ahead = int(tok.split()[1])
                            elif tok.startswith("behind"):
                                behind = int(tok.split()[1])
                elif head.startswith("No commits yet on "):
                    branch = head[len("No commits yet on "):]
                elif head.startswith("HEAD (no branch)"):
                    branch = "detached"
                else:
                    branch = head
            elif lines:  # detached HEAD outside any branch
                branch = "detached"
            dirty = max(0, len(lines) - 1)
            info = {"branch": branch, "dirty": dirty, "ahead": ahead, "behind": behind}
            with open(cache, "w") as f:
                json.dump(info, f)
    except Exception:
        pass
    return info


def five_hour_limit(d):
    """'5h 26% ↻02:10(2h59)': 5-hour usage-limit window, its local reset time and time left, or None.

    Claude Code sends rate_limits only to subscription plans and only after the session's
    first API response, so absence is normal and shows nothing.
    """
    win = (d.get("rate_limits") or {}).get("five_hour") or {}
    pct, reset = win.get("used_percentage"), win.get("resets_at")
    if pct is None:
        return None
    seg = f"{C['soft']}5h{C['reset']} {level_color(pct, 50, 80)}{pct:.0f}%{C['reset']}"
    if reset:
        seg += f" {C['soft']}↻{datetime.fromtimestamp(reset).astimezone():%H:%M}"
        left = reset - time.time()
        if left > 0:
            seg += f"({fmt_dur(left * 1000)})"
        seg += C["reset"]
    return seg


def fmt_dur(ms):
    s = int(ms / 1000)
    if s < 60:
        return f"{s}s"
    m = s // 60
    if m < 60:
        return f"{m}m"
    return f"{m // 60}h{m % 60:02d}"


def main():
    try:
        d = json.load(sys.stdin)
    except Exception:
        return  # empty bar
    parts = []

    model = d.get("model", {})
    name = model.get("display_name") or model.get("id") or "?"
    seg = f"{C['strong']}{name}{C['reset']}"
    # The effort level follows the model name. Claude Code omits `effort` for a model without the
    # effort parameter, and then nothing follows the name.
    eff = (d.get("effort") or {}).get("level")
    if eff:
        seg += f" {C['soft']}{eff}{C['reset']}"
    parts.append(seg)

    # Thinking is expected to stay on, so only a session that reports it disabled gets a segment.
    if (d.get("thinking") or {}).get("enabled") is False:
        parts.append(f"{C['bad']}thinking off{C['reset']}")

    rem = (d.get("context_window") or {}).get("remaining_percentage")
    if rem is not None:
        col = level_color(100 - rem, 60, 85)  # yellow under 40% left, maroon under 15% left
        parts.append(f"{C['soft']}ctx{C['reset']} {col}{rem:.0f}%{C['reset']}")

    seg = five_hour_limit(d)
    if seg:
        parts.append(seg)

    ws = d.get("workspace") or {}
    cur = ws.get("current_dir") or d.get("cwd") or ""
    if cur:
        base = os.path.basename(cur) or cur
        seg = f"{C['strong']}{base}{C['reset']}"
        wt = ws.get("git_worktree")
        if wt:
            seg += f" {C['soft']}wt:{wt}{C['reset']}"
        info = git_info(cur, d.get("session_id"))
        if info and info.get("branch"):
            # Ahead count omitted: this local-first repo is rarely pushed, so it only grows.
            seg += f" {C['soft']}⎇ {info['branch']}{'*' if info.get('dirty') else ''}{C['reset']}"
            if info.get("behind"):
                seg += f" {C['warn']}↓{info['behind']}{C['reset']}"
        parts.append(seg)

    pr = d.get("pr") or {}
    if pr.get("number"):
        state = pr.get("review_state")
        label = {"approved": " ●approved", "pending": " ●pending",
                 "changes_requested": " ●changes", "draft": " ●draft"}.get(state, "")
        col = C["warn"] if state == "changes_requested" else C["soft"]
        parts.append(f"{C['strong']}#{pr['number']}{C['reset']}{col}{label}{C['reset']}")

    print(append_clock(SEP.join(parts), clock()))


if __name__ == "__main__":
    main()

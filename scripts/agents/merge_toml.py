#!/usr/bin/env python3
"""Fill-only merge for Codex's config.toml (chezmoi modify_ helper).

Codex rewrites config.toml itself (project trust entries, hook hashes, model notices), so
the repo only fills what is missing and never edits existing lines. Spec (JSON) comes from
WB_MERGE_SPEC:

  top     {"model": "\"gpt-6.2-astra\""}   top-level keys (TOML literals) added when absent
  tables  {"tui": "status_line = [...]\n"}  whole tables appended when [name] is absent

When nothing is missing the input bytes are written back unchanged. With Python 3.11+
the result is parsed with tomllib before it is emitted; a parse failure aborts (exit 2).
"""
import json
import os
import re
import sys

KEY_RE = re.compile(r'^\s*("?)([A-Za-z0-9_.-]+)\1\s*=')
HEADER_RE = re.compile(r'^\s*\[\s*([^\]]+?)\s*\]\s*(#.*)?$')


def main():
    raw = sys.stdin.buffer.read()
    spec = json.loads(os.environ.get("WB_MERGE_SPEC") or "{}")
    text = raw.decode("utf-8") if raw else ""
    lines = text.splitlines(keepends=True)

    first_table = len(lines)
    top_keys, headers = set(), set()
    for i, line in enumerate(lines):
        m = HEADER_RE.match(line)
        if m and not line.lstrip().startswith("[["):
            if first_table == len(lines):
                first_table = i
            headers.add(m.group(1).strip().strip('"'))
            continue
        if i < first_table:
            k = KEY_RE.match(line)
            if k:
                top_keys.add(k.group(2))

    add_top = ["%s = %s\n" % (k, v) for k, v in spec.get("top", {}).items() if k not in top_keys]
    add_tables = [(name, body) for name, body in spec.get("tables", {}).items() if name not in headers]
    if raw and not add_top and not add_tables:
        sys.stdout.buffer.write(raw)
        return 0

    head, tail = lines[:first_table], lines[first_table:]
    if head and not head[-1].endswith("\n"):
        head[-1] += "\n"
    out = "".join(add_top + head)
    if tail:
        if out and not out.endswith("\n\n"):
            out += "\n"
        out += "".join(tail)
    for name, body in add_tables:
        if out and not out.endswith("\n"):
            out += "\n"
        if out:
            out += "\n"
        out += "[%s]\n%s" % (name, body if body.endswith("\n") else body + "\n")

    try:
        import tomllib  # Python 3.11+
    except ImportError:
        tomllib = None
    if tomllib is not None:
        try:
            tomllib.loads(out)
        except tomllib.TOMLDecodeError as exc:
            sys.stderr.write("merge_toml: result would not parse (%s); leaving file alone\n" % exc)
            return 2
    sys.stdout.write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())

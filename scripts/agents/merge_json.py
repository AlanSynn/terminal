#!/usr/bin/env python3
"""Fill-only merge for JSON settings files shared with other writers (chezmoi modify_ helper).

Reads the current file from stdin and a spec (JSON) from the WB_MERGE_SPEC environment
variable, writes the result to stdout. The file's other writers (the tool itself, Orca,
coresearch, /config and /effort) stay authoritative:

  defaults      deep-merged; a key that already exists keeps its value
  union         {"a.b": [...]} appends missing items to the list at that dotted path
  fix_command   {"a.b": "/path"} sets the value when it is missing or names a file
                that does not exist on this machine (e.g. a copied /Users/... path)
  strip_hooks   [substring, ...] removes hook commands containing any substring and
                drops hook groups/events left empty (used off the Mac for Orca hooks)
  replace_if    {"a.b": {"from": [v, ...], "to": w}} sets w only when the current value
                equals one of the listed values (a public default written before the
                private layer arrived); any other value is left alone

When the merged object equals the input object, the input bytes are written back
unchanged, so `chezmoi verify` stays clean and nothing is rewritten. Malformed input
aborts (exit 2) instead of being replaced. Python 3.8+, standard library only.
"""
import copy
import json
import os
import sys


def deep_fill(dst, src):
    for key, value in src.items():
        if key not in dst:
            dst[key] = copy.deepcopy(value)
        elif isinstance(dst[key], dict) and isinstance(value, dict):
            deep_fill(dst[key], value)


def walk(obj, dotted, create):
    parts = dotted.split(".")
    for part in parts[:-1]:
        if part not in obj or not isinstance(obj[part], dict):
            if not create:
                return None, None
            obj[part] = {}
        obj = obj[part]
    return obj, parts[-1]


def strip_hooks(doc, needles):
    hooks = doc.get("hooks")
    if not isinstance(hooks, dict):
        return
    for event in list(hooks):
        groups = hooks[event]
        if not isinstance(groups, list):
            continue
        kept_groups = []
        for group in groups:
            inner = group.get("hooks") if isinstance(group, dict) else None
            if not isinstance(inner, list):
                kept_groups.append(group)
                continue
            kept = [h for h in inner
                    if not any(n in str(h.get("command", "")) for n in needles)]
            if kept:
                group = dict(group)
                group["hooks"] = kept
                kept_groups.append(group)
        if kept_groups:
            hooks[event] = kept_groups
        else:
            del hooks[event]
    if not hooks:
        del doc["hooks"]


def main():
    raw = sys.stdin.buffer.read()
    spec = json.loads(os.environ.get("WB_MERGE_SPEC") or "{}")
    if raw.strip():
        try:
            original = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            sys.stderr.write("merge_json: refusing to rewrite malformed JSON (%s)\n" % exc)
            return 2
        if not isinstance(original, dict):
            sys.stderr.write("merge_json: top level is not an object; leaving it alone\n")
            sys.stdout.buffer.write(raw)
            return 0
    else:
        original = {}

    doc = copy.deepcopy(original)
    deep_fill(doc, spec.get("defaults", {}))
    for dotted, items in spec.get("union", {}).items():
        parent, leaf = walk(doc, dotted, create=True)
        current = parent.get(leaf)
        if not isinstance(current, list):
            current = [] if current is None else current
        if isinstance(current, list):
            for item in items:
                if item not in current:
                    current.append(item)
            parent[leaf] = current
    for dotted, path in spec.get("fix_command", {}).items():
        parent, leaf = walk(doc, dotted, create=True)
        current = parent.get(leaf)
        if not isinstance(current, str) or not os.path.exists(os.path.expanduser(current.split()[0] if current.split() else "")):
            parent[leaf] = path
    for dotted, rule in spec.get("replace_if", {}).items():
        parent, leaf = walk(doc, dotted, create=False)
        if parent is not None and leaf in parent and parent[leaf] in rule.get("from", []):
            parent[leaf] = copy.deepcopy(rule["to"])
    if spec.get("strip_hooks"):
        strip_hooks(doc, spec["strip_hooks"])

    if raw.strip() and doc == original:
        sys.stdout.buffer.write(raw)
        return 0
    indent = spec.get("indent", 2)
    text = json.dumps(doc, indent=indent, ensure_ascii=False)
    if spec.get("trailing_newline", True):
        text += "\n"
    sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())

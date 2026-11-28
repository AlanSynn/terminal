#!/usr/bin/env python3
"""Pinned versions for everything this repo downloads itself: packages/versions.json.

Homebrew (macOS) and apt (Ubuntu) install their own current packages; everything else is
pinned here with a checksum and moved forward on purpose with `just bump`.

  versions.py show                          pinned versions, one line each
  versions.py get KEY                       one value, e.g. agents.claude.version
  versions.py fetch GROUP.NAME PLATFORM DEST
                                            download a pinned asset and verify its digest
  versions.py install-binaries [--dry-run]  Linux: pinned tools into ~/.local/bin (rootless)
  versions.py bump [NAME ...] [--dry-run]   resolve the newest releases and rewrite the file

Groups in versions.json:
  binaries  Linux single-binary tools from GitHub releases (both Linux host classes)
  apps      release assets per platform (Orca desktop app, Orca server)
  agents    agent CLIs installed by their vendors' installers at a pinned version
  git       repositories chezmoi downloads as archives (tmux plugins, Vim theme)

Digests are stored as "sha256:<hex>" or "sha512:<hex>", taken from the checksum files each
project publishes with its release. Downloads use curl so proxies and CA settings behave
like the rest of the installer. Python 3.6+ standard library only (cluster login nodes).
"""
import base64
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VERSIONS = os.path.join(ROOT, "packages", "versions.json")
STATE_DIR = os.path.join(os.path.expanduser("~"), ".local", "state", "workstation-bootstrap", "versions")


def load():
    with open(VERSIONS) as f:
        return json.load(f)


def save(data):
    tmp = VERSIONS + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    os.replace(tmp, VERSIONS)


def say(msg):
    print("==> " + msg, flush=True)


def die(msg):
    print("versions.py: " + msg, file=sys.stderr)
    sys.exit(1)


def curl_text(url):
    return subprocess.run(["curl", "-fsSL", "--retry", "3", url], check=True,
                          stdout=subprocess.PIPE).stdout.decode()


def curl_file(url, dest):
    subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", dest, url], check=True)


def latest_tag(repo):
    """Newest release tag from the /releases/latest redirect (no API, no rate limit)."""
    out = subprocess.run(["curl", "-fsSLI", "-o", "/dev/null", "-w", "%{url_effective}",
                          "https://github.com/%s/releases/latest" % repo],
                         check=True, stdout=subprocess.PIPE).stdout.decode().strip()
    tag = out.rsplit("/tag/", 1)[-1]
    if not tag or "/" in tag:
        die("could not resolve the latest release of %s (got %s)" % (repo, out))
    return tag


def fmt(template, entry, asset=""):
    return template.format(version=entry.get("version", ""), tag=entry.get("tag", ""), asset=asset)


def asset_url(entry, platform_key):
    name = fmt(entry["assets"][platform_key], entry)
    return "https://github.com/%s/releases/download/%s/%s" % (entry["repo"], entry["tag"], name), name


# ---- digests -------------------------------------------------------------------------

def digest_of(path, algo):
    import hashlib
    h = hashlib.new(algo)
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def verify(path, digest):
    algo, _, want = digest.partition(":")
    if algo not in ("sha256", "sha512") or not want:
        die("bad digest format: %s" % digest)
    got = digest_of(path, algo)
    if got != want:
        die("%s: %s mismatch (expected %s..., got %s...)" % (os.path.basename(path), algo, want[:16], got[:16]))


def digest_from_checksums(text, asset, source_name):
    """Find the digest of `asset` in a published checksum file."""
    if source_name.endswith(".yml"):  # electron-builder: "- url: X" then "sha512: <base64>"
        current = None
        for line in text.splitlines():
            m = re.match(r"\s*-?\s*url:\s*(\S+)", line)
            if m:
                current = m.group(1)
                continue
            m = re.match(r"\s*sha512:\s*(\S+)", line)
            if m and current == asset:
                return "sha512:" + base64.b64decode(m.group(1)).hex()
        return None
    lines = [l.split() for l in text.splitlines() if l.strip()]
    for tok in lines:
        if len(tok) >= 2 and tok[-1].lstrip("*").split("/")[-1] == asset and re.fullmatch(r"[0-9a-f]{64}", tok[0]):
            return "sha256:" + tok[0]
    if len(lines) == 1 and re.fullmatch(r"[0-9a-f]{64}", lines[0][0]):  # per-asset .sha256 file
        return "sha256:" + lines[0][0]
    return None


# ---- commands ------------------------------------------------------------------------

def cmd_show(data):
    for group in ("binaries", "apps", "agents", "git"):
        for name, e in sorted(data.get(group, {}).items()):
            v = e.get("version") or e.get("ref") or (e.get("commit") or "")[:12] or "installer latest"
            print("%-9s %-14s %s" % (group, name, v))


def cmd_get(data, key):
    node = data
    for part in key.split("."):
        if not isinstance(node, dict) or part not in node:
            die("no such key: %s" % key)
        node = node[part]
    print(node if not isinstance(node, (dict, list)) else json.dumps(node))


def cmd_fetch(data, ref, platform_key, dest):
    group, _, name = ref.partition(".")
    entry = data.get(group, {}).get(name)
    if not entry:
        die("unknown entry: %s" % ref)
    if platform_key not in entry.get("assets", {}):
        die("%s has no asset for %s" % (ref, platform_key))
    url, asset = asset_url(entry, platform_key)
    say("downloading %s %s (%s)" % (name, entry["version"], asset))
    curl_file(url, dest)
    verify(dest, entry["digests"][platform_key])


def linux_arch():
    m = platform.machine().lower()
    return {"x86_64": "x86_64", "amd64": "x86_64", "aarch64": "aarch64", "arm64": "aarch64"}.get(m)


def cmd_install_binaries(data, dry_run):
    if platform.system() != "Linux":
        say("pinned binaries are for Linux; skipping on %s" % platform.system())
        return
    arch = linux_arch() or die("unsupported architecture: %s" % platform.machine())
    bin_dir = os.environ.get("WB_USERLAND_BIN", os.path.join(os.path.expanduser("~"), ".local", "bin"))
    for name, e in sorted(data["binaries"].items()):
        if arch not in e["assets"]:
            continue
        stamp = os.path.join(STATE_DIR, name)
        current = open(stamp).read().strip() if os.path.exists(stamp) else ""
        have_all = all(os.path.exists(os.path.join(bin_dir, b)) for b in e["bins"])
        if current == e["version"] and have_all:
            print("[OK] %s %s present in %s" % (name, e["version"], bin_dir))
            continue
        url, asset = asset_url(e, arch)
        if dry_run:
            print("[dry-run] %s %s: download %s, verify %s, install %s" % (
                name, e["version"], asset, e["digests"][arch][:19] + "...", " ".join(e["bins"])))
            continue
        os.makedirs(bin_dir, exist_ok=True)
        work = tempfile.mkdtemp(prefix="wb-bin-")
        try:
            path = os.path.join(work, asset)
            say("installing %s %s" % (name, e["version"]))
            curl_file(url, path)
            verify(path, e["digests"][arch])
            found = {}
            if asset.endswith((".tar.gz", ".tgz")):
                with tarfile.open(path) as tf:
                    for m in tf.getmembers():
                        base = os.path.basename(m.name)
                        if m.isfile() and base in e["bins"] and base not in found:
                            src = tf.extractfile(m)
                            out = os.path.join(work, "out-" + base)
                            with open(out, "wb") as f:
                                shutil.copyfileobj(src, f)
                            found[base] = out
            else:  # a bare binary
                found[e["bins"][0]] = path
            missing = [b for b in e["bins"] if b not in found]
            if missing:
                die("%s: %s not found in %s" % (name, ", ".join(missing), asset))
            for base, src in found.items():
                dest = os.path.join(bin_dir, base)
                shutil.copyfile(src, dest + ".new")
                os.chmod(dest + ".new", 0o755)
                os.replace(dest + ".new", dest)
            for link, target in e.get("links", {}).items():
                lp = os.path.join(bin_dir, link)
                if os.path.lexists(lp):
                    os.remove(lp)
                os.symlink(target, lp)
            os.makedirs(STATE_DIR, exist_ok=True)
            with open(stamp, "w") as f:
                f.write(e["version"] + "\n")
            print("[OK] %s %s installed into %s" % (name, e["version"], bin_dir))
        finally:
            shutil.rmtree(work, ignore_errors=True)


# ---- bump ----------------------------------------------------------------------------

def bump_release(name, e):
    tag = latest_tag(e["repo"])
    new = dict(e, tag=tag, version=tag[1:] if tag.startswith("v") and re.match(r"v\d", tag) else tag)
    if new["tag"] == e.get("tag") and e.get("digests"):
        return e
    sources = e["checksums"] if isinstance(e["checksums"], dict) else {k: e["checksums"] for k in e["assets"]}
    cache, digests = {}, {}
    for key in e["assets"]:
        asset = fmt(e["assets"][key], new)
        src = fmt(sources[key], new, asset)
        if src not in cache:
            cache[src] = curl_text("https://github.com/%s/releases/download/%s/%s" % (e["repo"], tag, src))
        d = digest_from_checksums(cache[src], asset, src)
        if not d:
            die("%s: no digest for %s in %s" % (name, asset, src))
        digests[key] = d
    new["digests"] = digests
    return new


def bump_agent(name, e):
    src = e.get("latest")
    if not src:
        return e
    text = curl_text(src["url"]).strip()
    version = json.loads(text)[src["field"]] if src.get("field") else text.split()[0]
    if not re.match(r"^\d+\.\d+\.\d+", version):
        die("%s: unexpected version %r from %s" % (name, version, src["url"]))
    return dict(e, version=version)


def semver_key(tag):
    nums = re.findall(r"\d+", tag)
    return [int(n) for n in nums[:3]]


def bump_git(name, e):
    cmd = ["git", "ls-remote", "--tags", e["url"]] if e["track"] == "tag" else ["git", "ls-remote", e["url"], "HEAD"]
    out = subprocess.run(cmd, check=True, stdout=subprocess.PIPE).stdout.decode()
    if e["track"] == "head":
        return dict(e, commit=out.split()[0])
    refs = {}
    for line in out.splitlines():
        sha, ref = line.split()
        tag = ref[len("refs/tags/"):]
        peeled = tag.endswith("^{}")
        tag = tag[:-3] if peeled else tag
        if re.fullmatch(r"v?\d+\.\d+\.\d+", tag) and (peeled or tag not in refs):
            refs[tag] = sha
    if not refs:
        die("%s: no release tags at %s" % (name, e["url"]))
    tag = max(refs, key=semver_key)
    return dict(e, ref=tag, commit=refs[tag])


def cmd_bump(data, names, dry_run):
    bumpers = {"binaries": bump_release, "apps": bump_release, "agents": bump_agent, "git": bump_git}
    changed = []
    for group, fn in bumpers.items():
        for name, e in sorted(data.get(group, {}).items()):
            if names and name not in names:
                continue
            new = fn(name, e)
            old_v = e.get("version") or e.get("ref") or e.get("commit", "")[:12]
            new_v = new.get("version") or new.get("ref") or new.get("commit", "")[:12]
            if new != e:
                changed.append("%s.%s: %s -> %s" % (group, name, old_v, new_v))
                data[group][name] = new
            else:
                print("[OK] %s.%s %s is the newest" % (group, name, old_v or "installer latest"))
    for c in changed:
        print("[BUMP] " + c)
    if changed and not dry_run:
        save(data)
        say("packages/versions.json updated; test (just verify, just render-matrix) and commit")
    elif not changed:
        say("everything is already on the newest release")


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return
    data = load()
    cmd, args = argv[0], argv[1:]
    dry = "--dry-run" in args
    args = [a for a in args if a != "--dry-run"]
    if cmd == "show":
        cmd_show(data)
    elif cmd == "get" and len(args) == 1:
        cmd_get(data, args[0])
    elif cmd == "fetch" and len(args) == 3:
        cmd_fetch(data, *args)
    elif cmd == "install-binaries":
        cmd_install_binaries(data, dry or os.environ.get("BOOTSTRAP_DRY_RUN") == "1")
    elif cmd == "bump":
        cmd_bump(data, set(args), dry)
    else:
        die("usage: see versions.py --help")


if __name__ == "__main__":
    main(sys.argv[1:])

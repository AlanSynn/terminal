#!/usr/bin/env python3
"""Pinned versions for everything this repo downloads itself: packages/versions.json.

Homebrew (macOS) and apt (Ubuntu) install their own current packages; everything else is
pinned here with a checksum and moved forward on purpose with `just bump`.

  versions.py show                          pinned versions, one line each
  versions.py get KEY                       one value, e.g. agents.claude.version
  versions.py platform                      this machine's platform key, e.g. darwin-x86_64
  versions.py fetch GROUP.NAME PLATFORM DEST
                                            download a pinned asset and verify its digest
  versions.py install-binaries [--dry-run]  pinned tools into ~/.local/bin (rootless)
  versions.py install-agent NAME [--dry-run]
                                            an agent CLI pinned as a release binary
  versions.py bump [NAME ...] [--dry-run]   resolve the newest releases and rewrite the file

Groups in versions.json, with assets keyed by platform (linux-x86_64, linux-aarch64,
darwin-x86_64, darwin-arm64):
  binaries  release binaries, and Node.js as a directory under ~/.local/opt: Linux hosts
            always; Macs where Homebrew cannot serve them (Intel Macs, which get no bottles,
            or no Homebrew)
  apps      release assets per platform (Orca desktop app, Orca server)
  agents    agent CLIs: vendor installers at a pinned version, or (with assets) a pinned
            release binary
  git       repositories chezmoi downloads as archives (tmux plugins, Vim theme)

Digests are stored as "sha256:<hex>" or "sha512:<hex>", taken from the checksum files or
manifests each project publishes with its release, or from GitHub's record of the upload
where a project publishes none ("checksums": "github"). Downloads use curl, so proxies and CA
settings behave like the rest of the installer, and retry transient failures. Python 3.6+
standard library only (cluster login nodes).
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
import zipfile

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


class Failure(Exception):
    """One download or install that did not work; the caller reports it and goes on."""


CURL = ["curl", "-fsSL", "--retry", "4", "--retry-delay", "3", "--connect-timeout", "30"]


def curl_text(url):
    try:
        return subprocess.run(CURL + [url], check=True, stdout=subprocess.PIPE).stdout.decode()
    except subprocess.CalledProcessError as error:
        raise Failure("download failed (curl status %d): %s" % (error.returncode, url))


def curl_file(url, dest):
    try:
        subprocess.run(CURL + ["-o", dest, url], check=True)
    except subprocess.CalledProcessError as error:
        raise Failure("download failed (curl status %d): %s" % (error.returncode, url))


def latest_tag(e):
    """Newest release tag: GitHub's /releases/latest redirect (no API, no rate limit), or the
    newest LTS in a Node.js release index."""
    if "index" in e:
        return next(r["version"] for r in json.loads(curl_text(e["index"])) if r["lts"])
    repo = e["repo"]
    try:
        out = subprocess.run(CURL + ["-I", "-o", "/dev/null", "-w", "%{url_effective}",
                                     "https://github.com/%s/releases/latest" % repo],
                             check=True, stdout=subprocess.PIPE).stdout.decode().strip()
    except subprocess.CalledProcessError:
        raise Failure("could not reach the releases of %s" % repo)
    tag = out.rsplit("/tag/", 1)[-1]
    if not tag or "/" in tag:
        die("could not resolve the latest release of %s (got %s)" % (repo, out))
    return tag


def fmt(template, entry, asset=""):
    return template.format(version=entry.get("version", ""), tag=entry.get("tag", ""), asset=asset)


def release_url(entry, name):
    base = entry.get("base") or "https://github.com/%s/releases/download/{tag}" % entry["repo"]
    return fmt(base, entry) + "/" + name


def asset_url(entry, platform_key):
    """(url, file name) of a pinned asset: a file of the release, or a full URL as pinned."""
    name = fmt(entry["assets"][platform_key], entry)
    if name.startswith("https://"):
        return name, name.rsplit("/", 1)[-1]
    return release_url(entry, name), name


def platform_key():
    """linux-x86_64 | linux-aarch64 | darwin-x86_64 | darwin-arm64, or None elsewhere."""
    system = {"Linux": "linux", "Darwin": "darwin"}.get(platform.system())
    machine = platform.machine().lower()
    arch = {"x86_64": "x86_64", "amd64": "x86_64", "aarch64": "aarch64", "arm64": "aarch64"}.get(machine)
    if not system or not arch:
        return None
    if system == "darwin" and arch == "aarch64":
        arch = "arm64"
    return system + "-" + arch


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
        raise Failure("bad digest format: %s" % digest)
    got = digest_of(path, algo)
    if got != want:
        raise Failure("%s: %s mismatch (expected %s..., got %s...)" % (os.path.basename(path), algo, want[:16], got[:16]))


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


def bin_dir():
    return os.environ.get("WB_USERLAND_BIN", os.path.join(os.path.expanduser("~"), ".local", "bin"))


def extract(path, asset, wanted, work):
    """{file name: extracted path} for each wanted file in a .tar.gz, .zip or bare binary."""
    found = {}

    def keep(base, read):
        if base in wanted and base not in found:
            out = os.path.join(work, "out-" + base)
            with open(out, "wb") as f:
                shutil.copyfileobj(read(), f)
            found[base] = out

    try:
        if asset.endswith((".tar.gz", ".tgz")):
            with tarfile.open(path) as tf:
                for m in tf.getmembers():
                    if m.isfile():
                        keep(os.path.basename(m.name), lambda m=m: tf.extractfile(m))
        elif asset.endswith(".zip"):
            with zipfile.ZipFile(path) as zf:
                for info in zf.infolist():
                    if not info.filename.endswith("/"):
                        keep(os.path.basename(info.filename), lambda info=info: zf.open(info))
        else:  # a bare binary
            found[wanted[0]] = path
    except (tarfile.TarError, zipfile.BadZipFile, OSError) as error:
        raise Failure("cannot unpack %s: %s" % (asset, error))
    missing = [b for b in wanted if b not in found]
    if missing:
        raise Failure("%s not found in %s" % (", ".join(missing), asset))
    return found


def place(src, dest):
    """Install one executable atomically, so a running copy is never half-written."""
    shutil.copyfile(src, dest + ".new")
    os.chmod(dest + ".new", 0o755)
    os.replace(dest + ".new", dest)


def unpack_tree(path, dest):
    """Replace a directory with the contents of an archive's single top directory."""
    shutil.rmtree(dest + ".new", ignore_errors=True)
    os.makedirs(dest + ".new")
    if subprocess.call(["tar", "-xzf", path, "-C", dest + ".new", "--strip-components=1"]) != 0:
        raise Failure("cannot unpack %s" % os.path.basename(path))
    shutil.rmtree(dest, ignore_errors=True)
    os.rename(dest + ".new", dest)


def link(target, path):
    if os.path.lexists(path):
        os.remove(path)
    os.symlink(target, path)


def install_binary(name, e, key, target_dir):
    url, asset = asset_url(e, key)
    os.makedirs(target_dir, exist_ok=True)
    work = tempfile.mkdtemp(prefix="wb-bin-")
    try:
        path = os.path.join(work, asset)
        say("installing %s %s" % (name, e["version"]))
        curl_file(url, path)
        verify(path, e["digests"][key])
        if e.get("tree"):
            tree = os.path.join(os.path.dirname(target_dir), "opt", name)
            unpack_tree(path, tree)
            for b in e["bins"]:
                link(os.path.join(tree, "bin", b), os.path.join(target_dir, b))
        else:
            for base, src in extract(path, asset, e["bins"], work).items():
                place(src, os.path.join(target_dir, base))
        for alias, target in e.get("links", {}).items():
            link(target, os.path.join(target_dir, alias))
    finally:
        shutil.rmtree(work, ignore_errors=True)


def cmd_install_binaries(data, dry_run):
    """Every pinned tool with an asset for this platform; one failure does not stop the rest."""
    key = platform_key() or die("no pinned binaries for %s/%s" % (platform.system(), platform.machine()))
    target_dir = bin_dir()
    failed = []
    for name, e in sorted(data["binaries"].items()):
        if key not in e["assets"]:
            continue
        stamp = os.path.join(STATE_DIR, name)
        current = open(stamp).read().strip() if os.path.exists(stamp) else ""
        have_all = all(os.path.exists(os.path.join(target_dir, b)) for b in e["bins"])
        if current == e["version"] and have_all:
            print("[OK] %s %s present in %s" % (name, e["version"], target_dir))
            continue
        if dry_run:
            print("[dry-run] %s %s: download %s, verify %s, install %s" % (
                name, e["version"], asset_url(e, key)[1], e["digests"][key][:19] + "...", " ".join(e["bins"])))
            continue
        try:
            install_binary(name, e, key, target_dir)
        except Failure as error:
            print("[WARN] %s not installed: %s" % (name, error), file=sys.stderr)
            failed.append(name)
            continue
        os.makedirs(STATE_DIR, exist_ok=True)
        with open(stamp, "w") as f:
            f.write(e["version"] + "\n")
        print("[OK] %s %s installed into %s" % (name, e["version"], target_dir))
    if failed:
        die("not installed: %s (rerun to retry; the others are in place)" % ", ".join(failed))


def cmd_install_agent(data, name, dry_run):
    """An agent CLI pinned as a release binary (agents.NAME.assets), installed as its command."""
    e = data["agents"].get(name) or die("unknown agent: %s" % name)
    if "assets" not in e:
        die("agents.%s is installed by its vendor's installer, not as a pinned binary" % name)
    key = platform_key()
    if key not in e["assets"]:
        die("%s has no release for %s/%s" % (name, platform.system(), platform.machine()))
    if dry_run:
        print("[dry-run] %s %s: download %s, verify %s, install %s" % (
            name, e["version"], asset_url(e, key)[1], e["digests"][key][:19] + "...", e["command"]))
        return
    target_dir = bin_dir()
    work = tempfile.mkdtemp(prefix="wb-agent-")
    try:
        url, asset = asset_url(e, key)
        path = os.path.join(work, asset)
        say("installing %s %s" % (name, e["version"]))
        curl_file(url, path)
        verify(path, e["digests"][key])
        os.makedirs(target_dir, exist_ok=True)
        place(extract(path, asset, [e["bin"]], work)[e["bin"]], os.path.join(target_dir, e["command"]))
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("[OK] %s %s installed into %s" % (name, e["version"], target_dir))


# ---- bump ----------------------------------------------------------------------------

def bump_release(name, e):
    tag = latest_tag(e)
    new = dict(e, tag=tag, version=tag[1:] if tag.startswith("v") and re.match(r"v\d", tag) else tag)
    if tag == e.get("tag") and set(e.get("digests", {})) == set(e["assets"]):
        return e
    new["digests"] = release_digests(name, new)
    return new


def release_digests(name, e):
    """The digest of every asset of a release: from its published checksum files or, where a
    project publishes none ("checksums": "github"), as GitHub recorded each upload."""
    if e["checksums"] == "github":
        release = json.loads(curl_text("https://api.github.com/repos/%s/releases/tags/%s" % (e["repo"], e["tag"])))
        recorded = {a["name"]: a.get("digest") for a in release["assets"]}
        digests = {key: recorded.get(fmt(e["assets"][key], e)) for key in e["assets"]}
        if not all(digests.values()):
            die("%s: GitHub has no digest for every asset of %s" % (name, e["tag"]))
        return digests
    sources = e["checksums"] if isinstance(e["checksums"], dict) else {k: e["checksums"] for k in e["assets"]}
    cache, digests = {}, {}
    for key in e["assets"]:
        asset = fmt(e["assets"][key], e)
        src = fmt(sources[key], e, asset)
        if src not in cache:
            cache[src] = curl_text(release_url(e, src))
        d = digest_from_checksums(cache[src], asset, src)
        if not d:
            die("%s: no digest for %s in %s" % (name, asset, src))
        digests[key] = d
    return digests


def bump_agent(name, e):
    src = e.get("latest")
    if not src:
        return e
    if "manifest" in src:
        return bump_manifest(name, e, src)
    text = curl_text(src["url"]).strip()
    version = json.loads(text)[src["field"]] if src.get("field") else text.split()[0]
    if not re.match(r"^\d+\.\d+\.\d+", version):
        die("%s: unexpected version %r from %s" % (name, version, src["url"]))
    return dict(e, version=version)


def bump_manifest(name, e, src):
    """A release published as one JSON manifest per platform: {"version", "url", "sha512"}."""
    versions, assets, digests = set(), {}, {}
    for key, platform_name in sorted(src["platforms"].items()):
        url = src["manifest"].format(platform=platform_name)
        m = json.loads(curl_text(url))
        if not (re.match(r"^\d+\.\d+\.\d+", m.get("version", "")) and m.get("url", "").startswith("https://")
                and re.fullmatch(r"[0-9a-f]{128}", m.get("sha512", ""))):
            die("%s: unexpected manifest %s" % (name, url))
        versions.add(m["version"])
        assets[key] = m["url"]
        digests[key] = "sha512:" + m["sha512"]
    if len(versions) != 1:
        die("%s: platforms disagree on the newest version: %s" % (name, ", ".join(sorted(versions))))
    return dict(e, version=versions.pop(), assets=assets, digests=digests)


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
    try:
        if cmd == "show":
            cmd_show(data)
        elif cmd == "get" and len(args) == 1:
            cmd_get(data, args[0])
        elif cmd == "platform":
            print(platform_key() or die("unsupported platform: %s/%s" % (platform.system(), platform.machine())))
        elif cmd == "fetch" and len(args) == 3:
            cmd_fetch(data, *args)
        elif cmd == "install-binaries":
            cmd_install_binaries(data, dry or os.environ.get("BOOTSTRAP_DRY_RUN") == "1")
        elif cmd == "install-agent" and len(args) == 1:
            cmd_install_agent(data, args[0], dry or os.environ.get("BOOTSTRAP_DRY_RUN") == "1")
        elif cmd == "bump":
            cmd_bump(data, set(args), dry)
        else:
            die("usage: see versions.py --help")
    except Failure as error:
        die(str(error))


if __name__ == "__main__":
    main(sys.argv[1:])

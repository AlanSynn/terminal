# Backup and migration

This repo rebuilds the environment; it does not store data. For moving to a new machine, user folders go through an
encrypted external drive with `scripts/backup-user-dirs.sh` and come back with `scripts/restore-user-dirs.sh`.

## Before migrating

1. Take a full encrypted backup first (Time Machine or equivalent). This tool is an emergency copy, not a replacement.
2. Commit and push work in `~/Workspace`; run `just capture` on the old Mac and push the repo and the private layer.
3. Keep the old machine until the new one passes `just doctor` and you have checked your data.

## Drive layout

```text
/Volumes/<Drive>/
├── .workstation-backup-drive.json   marker (created with --init-marker)
├── Desktop/ Documents/ Downloads/ Workspace/ Pictures/ Movies/ Music/ Public/
└── _backup-meta/{manifests,logs}/
```

Data mirrors never go inside the git checkout. Use an encrypted volume (APFS encrypted, LUKS).

`backup/user-dirs.json` defines the sets. Enabled: Desktop, Documents, Downloads, Workspace, Pictures, Movies, Music,
Public. Disabled until reviewed: OneDrive, GaTech Dropbox, Zotero (cloud roots and app libraries duplicate remote data
or hold opaque state). `backup/excludes/` keeps credential, session and cache material out (private keys, token JSON,
Keychains, browser profiles, caches). Application Support, browser profiles and Keychains are never copied; sign in
again instead.

## Backup

```bash
just backup-plan /Volumes/<Drive>        # dry run first
just backup-apply /Volumes/<Drive>       # after reviewing it; creates the marker
```

The script refuses `/`, `$HOME` and the repo as destinations, requires the drive under `/Volumes` on macOS (Linux: a
mounted path), never uses `rsync --delete` on user data, and writes the manifest and logs under `_backup-meta/`.

## Restore

```bash
just restore-plan /Volumes/<Drive>
scripts/restore-user-dirs.sh --drive /Volumes/<Drive> --apply --destination ~/Restore-Staging/YYYYMMDD
```

Order on the new machine: install the OS, run the one-line setup, restore into staging (`rsync --ignore-existing`),
move what you need into place by hand, sign in to accounts again. For `Workspace`, prefer fresh clones and use the
backup for uncommitted work and local-only repositories.

## Stop conditions

Stop before applying when a dry run shows Keychain, browser profiles, OAuth/session caches, private ssh/GPG material or
token files; a destination that is `/`, `$HOME`, the repo or an unmarked drive; a restore that would overwrite live home
folders directly; or app databases and cloud auth caches you did not expect.

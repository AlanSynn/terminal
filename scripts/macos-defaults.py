#!/usr/bin/env python3
"""Copy macOS preferences from the source Mac to new Macs.

  macos-defaults.py capture   read the CATALOG keys on this Mac into the data file
  macos-defaults.py diff      list catalog keys whose value here differs from the data file
  macos-defaults.py apply     write the data file's values here (chezmoi runs this on change)
  macos-defaults.py discover  keys set on this Mac in catalog domains that the catalog skips

The data file is home/.chezmoidata/macos_defaults.json, so chezmoi re-runs `apply` whenever
it changes. CATALOG below decides what is copied: preferences a person chose (Dock, Finder,
keyboard, trackpad, input sources, shortcuts, menu bar clock, screenshots), never state
(window positions, recent items, caches, iCloud identity). A key that is absent on the source
Mac is stored as null and reset to the macOS default on apply. To copy one more preference,
add its key to CATALOG and run `just capture`.
"""
import json
import os
import plistlib
import pwd
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(ROOT, "home", ".chezmoidata", "macos_defaults.json")

TRACKPAD = ["Clicking", "DragLock", "Dragging", "TrackpadThreeFingerDrag", "TrackpadRightClick",
            "TrackpadCornerSecondaryClick", "TrackpadScroll", "TrackpadHorizScroll",
            "TrackpadMomentumScroll", "TrackpadPinch", "TrackpadRotate",
            "TrackpadTwoFingerDoubleTapGesture", "TrackpadTwoFingerFromRightEdgeSwipeGesture",
            "TrackpadThreeFingerHorizSwipeGesture", "TrackpadThreeFingerVertSwipeGesture",
            "TrackpadThreeFingerTapGesture", "TrackpadFourFingerHorizSwipeGesture",
            "TrackpadFourFingerVertSwipeGesture", "TrackpadFourFingerPinchGesture",
            "TrackpadFiveFingerPinchGesture", "FirstClickThreshold", "SecondClickThreshold",
            "ActuateDetents", "ForceSuppressed"]

CATALOG = {
    "NSGlobalDomain": [
        "AppleInterfaceStyle", "AppleInterfaceStyleSwitchesAutomatically", "AppleAccentColor",
        "AppleHighlightColor", "AppleAquaColorVariant", "AppleShowAllExtensions",
        "AppleShowScrollBars", "AppleMiniaturizeOnDoubleClick", "AppleActionOnDoubleClick",
        "AppleWindowTabbingMode", "NSCloseAlwaysConfirmsChanges", "NSQuitAlwaysKeepsWindows",
        "NSDocumentSaveNewDocumentsToCloud", "NSTableViewDefaultSizeMode", "_HIHideMenuBar",
        "KeyRepeat", "InitialKeyRepeat", "ApplePressAndHoldEnabled", "AppleKeyboardUIMode",
        "com.apple.keyboard.fnState", "NSAutomaticCapitalizationEnabled",
        "NSAutomaticDashSubstitutionEnabled", "NSAutomaticPeriodSubstitutionEnabled",
        "NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticSpellingCorrectionEnabled",
        "NSAutomaticTextCompletionEnabled", "WebAutomaticSpellingCorrectionEnabled",
        "AppleLanguages", "AppleLocale", "AppleMeasurementUnits", "AppleMetricUnits",
        "AppleTemperatureUnit", "AppleICUForce24HourTime",
        "com.apple.mouse.scaling", "com.apple.trackpad.scaling", "com.apple.scrollwheel.scaling",
        "com.apple.swipescrolldirection", "com.apple.trackpad.forceClick",
        "com.apple.mouse.doubleClickThreshold", "com.apple.springing.enabled",
        "com.apple.springing.delay", "com.apple.sound.beep.flash"],
    "com.apple.dock": [
        "autohide", "autohide-delay", "autohide-time-modifier", "orientation", "tilesize",
        "magnification", "largesize", "minimize-to-application", "mineffect", "show-recents",
        "show-process-indicators", "mru-spaces", "static-only", "launchanim", "expose-group-apps",
        "wvous-tl-corner", "wvous-tl-modifier", "wvous-tr-corner", "wvous-tr-modifier",
        "wvous-bl-corner", "wvous-bl-modifier", "wvous-br-corner", "wvous-br-modifier"],
    "com.apple.finder": [
        "AppleShowAllFiles", "ShowPathbar", "ShowStatusBar", "FXPreferredViewStyle",
        "FXDefaultSearchScope", "FXEnableExtensionChangeWarning", "_FXShowPosixPathInTitle",
        "_FXSortFoldersFirst", "NewWindowTarget", "NewWindowTargetPath",
        "ShowExternalHardDrivesOnDesktop", "ShowHardDrivesOnDesktop",
        "ShowRemovableMediaOnDesktop", "ShowMountedServersOnDesktop", "FXRemoveOldTrashItems",
        "WarnOnEmptyTrash", "FXArrangeGroupViewBy"],
    "com.apple.AppleMultitouchTrackpad": TRACKPAD,
    "com.apple.driver.AppleBluetoothMultitouch.trackpad": TRACKPAD,
    "com.apple.screencapture": ["location", "type", "disable-shadow", "show-thumbnail", "target", "style"],
    "com.apple.menuextra.clock": ["ShowAMPM", "ShowDate", "ShowDayOfWeek", "ShowSeconds",
                                  "Show24Hour", "IsAnalog", "FlashDateSeparators"],
    "com.apple.WindowManager": ["GloballyEnabled", "AutoHide", "EnableStandardClickToShowDesktop",
                                "EnableTilingByEdgeDrag", "EnableTopTilingByEdgeDrag",
                                "EnableTiledWindowMargins", "HideDesktop",
                                "StageManagerHideWidgets", "StandardHideWidgets"],
    "com.apple.HIToolbox": ["AppleEnabledInputSources"],
    "com.apple.symbolichotkeys": ["AppleSymbolicHotKeys"],
    "com.apple.TextInputMenu": ["visible"],
    "com.apple.desktopservices": ["DSDontWriteNetworkStores", "DSDontWriteUSBStores"],
    "com.apple.spaces": ["spans-displays"],
    "com.apple.universalaccess": ["reduceTransparency", "reduceMotion", "increaseContrast"],
}
# String values that may be paths under the home directory: an absolute path is stored as
# "$HOME/..." (a literal "~/..." that macOS itself wrote stays as it is).
PATH_KEYS = {("com.apple.screencapture", "location"), ("com.apple.finder", "NewWindowTargetPath")}
# Processes that cache these domains and pick changes up only after a restart.
RESTART = {"com.apple.dock": "Dock", "com.apple.finder": "Finder",
           "com.apple.menuextra.clock": "ControlCenter", "com.apple.screencapture": "SystemUIServer"}


def real_home():
    return pwd.getpwuid(os.getuid()).pw_dir


def export(domain):
    r = subprocess.run(["defaults", "export", domain, "-"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if r.returncode != 0 or not r.stdout:
        return {}
    return plistlib.loads(r.stdout)


def to_portable(domain, key, value, home):
    """Plist value -> JSON value; None when it cannot be stored (dates, raw data)."""
    if (domain, key) in PATH_KEYS and isinstance(value, str):
        for prefix, marker in (("file://" + home + "/", "file://$HOME/"), (home + "/", "$HOME/")):
            if value.startswith(prefix):
                return marker + value[len(prefix):]
        return value
    ok = (bool, int, float, str, list, dict)
    def walk(v):
        if isinstance(v, dict):
            return all(isinstance(k, str) and walk(x) for k, x in v.items())
        if isinstance(v, list):
            return all(walk(x) for x in v)
        return isinstance(v, ok)
    return value if walk(value) else Ellipsis


def from_portable(domain, key, value, home):
    if (domain, key) in PATH_KEYS and isinstance(value, str):
        for marker, prefix in (("file://$HOME/", "file://" + home + "/"), ("$HOME/", home + "/")):
            if value.startswith(marker):
                return prefix + value[len(marker):]
    return value


def load_data():
    if not os.path.exists(DATA):
        return {}
    with open(DATA) as f:
        return json.load(f).get("macos_defaults", {})


def cmd_capture():
    home = real_home()
    out, skipped = {}, []
    for domain, keys in CATALOG.items():
        current = export(domain)
        values = {}
        for key in keys:
            if key not in current:
                values[key] = None
                continue
            v = to_portable(domain, key, current[key], home)
            if v is Ellipsis:
                skipped.append("%s %s" % (domain, key))
                continue
            values[key] = v
        out[domain] = values
    with open(DATA + ".tmp", "w") as f:
        json.dump({"macos_defaults": out}, f, indent=2, sort_keys=True, ensure_ascii=False)
        f.write("\n")
    os.replace(DATA + ".tmp", DATA)
    n = sum(1 for d in out.values() for v in d.values() if v is not None)
    print("[OK] captured %d set preferences (%d at the macOS default) into %s" % (
        n, sum(len(d) for d in out.values()) - n, os.path.relpath(DATA, ROOT)))
    for s in skipped:
        print("[WARN] not copyable (date or binary value): " + s)


def differences(data, home):
    """Catalog keys whose live value differs from the data; keys outside CATALOG are ignored."""
    for domain, values in sorted(data.items()):
        current = export(domain)
        for key, want in sorted(values.items()):
            if key not in CATALOG.get(domain, ()):
                continue
            want_native = from_portable(domain, key, want, home)
            have = current.get(key)
            if want is None and key not in current:
                continue
            if have != want_native:
                yield domain, key, have, want_native


def cmd_diff():
    rows = list(differences(load_data(), real_home()))
    for domain, key, have, want in rows:
        def short(v):
            s = json.dumps(v, ensure_ascii=False, default=str)
            return s if len(s) < 60 else s[:57] + "..."
        print("%s %s: %s -> %s" % (domain, key, short(have) if have is not None else "(default)",
                                   short(want) if want is not None else "(default)"))
    print("[OK] macOS preferences match the repo" if not rows else
          "[INFO] %d preference(s) differ from the repo" % len(rows))


def cmd_apply():
    if sys.platform != "darwin":
        return
    home = real_home()
    if os.path.realpath(os.environ.get("HOME", home)) != os.path.realpath(home):
        print("[INFO] HOME is not this user's home (test run); macOS preferences left alone")
        return
    data = load_data()
    if os.environ.get("BOOTSTRAP_DRY_RUN") == "1":
        cmd_diff()
        return
    changed = {}
    for domain, key, have, want in differences(data, home):
        changed.setdefault(domain, []).append((key, want))
    for domain, items in changed.items():
        plist = export(domain)
        for key, want in items:
            if want is None:
                plist.pop(key, None)
            else:
                plist[key] = want
        r = subprocess.run(["defaults", "import", domain, "-"], input=plistlib.dumps(plist),
                           stderr=subprocess.PIPE)
        if r.returncode != 0:
            print("[WARN] %s: not written (%s); System Settings may manage it" % (
                domain, r.stderr.decode().strip()[:80]))
            continue
        print("[OK] %s: %s" % (domain, ", ".join(k for k, _ in items)))
    for domain, proc in RESTART.items():
        if domain in changed:
            subprocess.run(["killall", proc], stderr=subprocess.DEVNULL)
    if not changed:
        print("[OK] macOS preferences already match the repo")
    elif any(d not in RESTART for d in changed):
        print("[INFO] keyboard, trackpad and input source changes take effect after logging out and in")


def cmd_discover():
    noise = ("Window", "Recent", "Last", "last", "NSNav", "NSSplitView", "NSToolbar", "NSTableView",
             "Version", "version", "Migrat", "Upgraded", "Telemetry", "Heartbeat", "Cache", "UUID",
             "uuid", "FXSync", "Sidebar", "ViewSettings", "Position", "count", "Count", "Date",
             "Time", "Analytics", "persistent-", "trash-full", "loc", "region", "ICloud", "iCloud")
    for domain, keys in CATALOG.items():
        extra = [k for k, v in export(domain).items()
                 if k not in keys and not any(n in k for n in noise) and isinstance(v, (bool, int, float, str))]
        if extra:
            print("%s: %s" % (domain, " ".join(sorted(extra))))


if __name__ == "__main__":
    cmds = {"capture": cmd_capture, "diff": cmd_diff, "apply": cmd_apply, "discover": cmd_discover}
    if len(sys.argv) != 2 or sys.argv[1] not in cmds:
        print(__doc__.strip())
        sys.exit(0 if len(sys.argv) > 1 and sys.argv[1] in ("-h", "--help") else 2)
    cmds[sys.argv[1]]()

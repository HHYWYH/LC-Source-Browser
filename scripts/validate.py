#!/usr/bin/env python3
"""Offline validation: sample source structure, project.yml, version compare.

Mirrors the Swift VersionComparator rules and the XCTest cases so the logic
can be checked on machines without Swift/Xcode.
"""
import json
import re
import sys
from functools import cmp_to_key
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures = []


def check(condition, message):
    print(("PASS " if condition else "FAIL ") + message)
    if not condition:
        failures.append(message)


# --- sample-source.json -------------------------------------------------
source = json.loads((ROOT / "sample-source.json").read_text(encoding="utf-8"))
check(isinstance(source.get("name"), str) and bool(source["name"]), "sample source has name")
apps = source.get("apps")
check(isinstance(apps, list) and len(apps) == 2, "sample source has 2 apps")

modern, legacy = apps
check(bool(modern.get("versions")), "first app uses versions[] array")
check(modern["versions"][0].get("downloadURL", "").endswith(".ipa"),
      "versions[] entry has downloadURL")
shots = modern.get("screenshots", [])
check(any(isinstance(s, dict) and s.get("imageURL") for s in shots)
      and any(isinstance(s, str) for s in shots),
      "screenshots mix object and string forms")
check(legacy.get("version") and legacy.get("downloadURL") and not legacy.get("versions"),
      "second app uses legacy top-level fields")
for app in apps:
    check(bool(app.get("name")) and bool(app.get("bundleIdentifier")),
          f"app {app.get('name')!r} has name + bundleIdentifier")

# --- project.yml ---------------------------------------------------------
text = (ROOT / "project.yml").read_text(encoding="utf-8")
try:
    import yaml  # type: ignore
    project = yaml.safe_load(text)
    target = project["targets"]["LCSourcesPlugin"]
    props = target["info"]["properties"]
    check(target["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"]
          == "com.jhon.lcsourcesplugin", "bundle id is com.jhon.lcsourcesplugin")
    check(props["CFBundleDisplayName"] == "源浏览器", "display name is 源浏览器")
    check(props["BGTaskSchedulerPermittedIdentifiers"]
          == ["com.jhon.lcsourcesplugin.refresh"], "BGTask identifier present")
    check(set(props["UIBackgroundModes"]) == {"fetch", "processing"},
          "UIBackgroundModes fetch+processing")
except ImportError:
    print("INFO PyYAML not available, falling back to text checks")
    for needle in ["com.jhon.lcsourcesplugin", "源浏览器",
                   "com.jhon.lcsourcesplugin.refresh", "fetch", "processing",
                   "LCSourcesPluginTests"]:
        check(needle in text, f"project.yml contains {needle!r}")

# --- version comparison (mirror of VersionComparator.swift) --------------
def segments(version):
    text = version.strip()
    if text[:1] in ("v", "V") and len(text) > 1 and text[1].isdigit():
        text = text[1:]
    return [s for s in re.split(r"[.\-_]", text) if s != ""]


def compare_segment(a, b):
    if a.lstrip("-").isdigit() and b.lstrip("-").isdigit():
        a, b = int(a), int(b)
    return (a > b) - (a < b)


def compare(a, b):
    (left, lpre), (right, rpre) = split_pre(segments(a)), split_pre(segments(b))
    core = compare_list(left, right)
    if core or not (lpre or rpre):
        return core
    if not lpre or not rpre:
        return 1 if not lpre else -1
    return compare_list(lpre, rpre)


PRE = {"dev": "0", "alpha": "1", "beta": "2", "pre": "3", "preview": "3", "rc": "4"}


def split_pre(parts):
    for i, part in enumerate(parts):
        m = re.fullmatch(r"([A-Za-z]+)(\d*)", part)
        if m and m[1].lower() in PRE:
            pre = [PRE[m[1].lower()]] + ([m[2]] if m[2] else []) + parts[i + 1:]
            return parts[:i], pre
    return parts, []


def compare_list(left, right):
    for i in range(max(len(left), len(right))):
        result = compare_segment(
            left[i] if i < len(left) else "0",
            right[i] if i < len(right) else "0")
        if result:
            return result
    return 0


cases = [
    ("1.9.0", "1.10.0", -1), ("2.0", "1.99.99", 1), ("1.0", "1.0.0", 0),
    ("1.0", "1.0.1", -1), ("v1.2.3", "1.2.3", 0), ("1.2-3", "1.2.4", -1),
    ("1_2", "1.10", -1), ("1.0a", "1.0b", -1),
    ("1.0-beta", "1.0", -1), ("1.0-beta2", "1.0-beta10", -1),
    ("1.0-beta", "1.0-rc1", -1), ("1.1-beta", "1.0", 1),
]
for a, b, expected in cases:
    check(compare(a, b) == expected, f"compare({a!r}, {b!r}) == {expected}")

# Latest-version pick on the sample: 1.1.0 must win over 1.0.0.
versions = [v["version"] for v in modern["versions"]]
latest = max(versions, key=cmp_to_key(compare))
check(latest == "1.1.0", f"sample latest version is 1.1.0 (got {latest})")

# --- dylib edition -------------------------------------------------------
check('MARKETING_VERSION: "1.17.0"' in text, "version is 1.17.0")
check('CURRENT_PROJECT_VERSION: "31"' in text, "build number is 31")
check("LCSourcesPluginDylib" in text and "library.dynamic" in text,
      "project.yml has dynamic library target")
check("LCS_DYLIB" in text, "dylib target defines LCS_DYLIB")
check("PRODUCT_MODULE_NAME: LCSourcesPluginDylib" in text,
      "dylib module name distinct from app target (no swiftmodule clash)")
check("LCSourcesPluginApp.swift" in text.split("LCSourcesPluginDylib")[1],
      "dylib target excludes @main app entry")

bootstrap = (ROOT / "LCSourcesPluginDylib" / "DylibBootstrap.m").read_text(encoding="utf-8")
coordinator = (ROOT / "LCSourcesPluginDylib" / "DylibCoordinator.swift").read_text(encoding="utf-8")
check("__attribute__((constructor))" in bootstrap, "dylib has constructor entry")
check("isLiveContainerHost" in coordinator and "livecontainer" in coordinator,
      "dylib checks host process before activating")
check("selectedIndex" in coordinator and "observe(" in coordinator,
      "dylib is event-driven via KVO on selectedIndex")
for forbidden in ["NSTimer", "Timer.scheduledTimer", "CADisplayLink"]:
    check(forbidden not in coordinator and forbidden not in bootstrap,
          f"dylib has no polling ({forbidden} absent)")
check((ROOT / "LCSourcesPlugin" / "AppDefaults.swift").exists(),
      "AppDefaults isolation for host-process preferences")

print()
if failures:
    print(f"{len(failures)} check(s) FAILED")
    sys.exit(1)
print("All checks passed.")

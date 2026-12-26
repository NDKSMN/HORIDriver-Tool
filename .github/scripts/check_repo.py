#!/usr/bin/env python3
"""Repository checks: docs links, security files, shared version parity.

Runs locally and in CI (see .github/workflows/ci.yml). Uses only the Python
standard library so it works on a stock macOS runner.
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
errors = []


def fail(message):
    errors.append(message)


def read(rel):
    path = ROOT / rel
    if not path.is_file():
        fail(f"missing required file: {rel}")
        return ""
    return path.read_text(encoding="utf-8")


def capture(text, pattern, rel, what):
    match = re.search(pattern, text)
    if not match:
        fail(f"{rel}: could not read {what}")
        return None
    return match.group(1)


REQUIRED = [
    "README.md",
    "CONTRIBUTING.md",
    "SECURITY.md",
    "LICENSE",
    ".github/PULL_REQUEST_TEMPLATE.md",
    ".github/ISSUE_TEMPLATE/config.yml",
    ".github/ISSUE_TEMPLATE/bug_report.yml",
    ".github/dependabot.yml",
    ".github/workflows/ci.yml",
    "app/Resources/Info.plist",
    "driver/HORIGIPWheel/Info.plist",
    "driver/HORIGIPWheel/HORIGIPWheel.h",
    "driver/HORIGIPWheel/kmod_info.c",
    "rust/Cargo.toml",
    "rust/Cargo.lock",
    "rust/build.sh",
    "rust/make_dmg.sh",
    "rust/src/main.rs",
    "rust/web/index.html",
    "rust/web/styles.css",
    "rust/web/app.js",
]
for rel in REQUIRED:
    if not (ROOT / rel).is_file():
        fail(f"missing required file: {rel}")

# Markdown relative links in the top-level docs.
for rel in ["README.md", "CONTRIBUTING.md", "SECURITY.md"]:
    path = ROOT / rel
    if not path.is_file():
        continue
    text = path.read_text(encoding="utf-8")
    for match in re.finditer(r"\[[^\]]*\]\(([^)]+)\)", text):
        target = match.group(1).strip()
        if target.startswith(("http://", "https://", "mailto:")):
            continue
        if target.startswith("#"):
            continue
        path_part = target.split("#", 1)[0]
        if path_part and not (path.parent / path_part).exists():
            fail(f"{rel}: broken relative link {target}")

# README in-page anchors.
readme = read("README.md")


def slug(heading):
    text = heading.strip().lower()
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


anchors = {slug(m.group(2)) for m in re.finditer(r"^(#{1,6})\s+(.*)$", readme, re.M)}
for match in re.finditer(r"\[[^\]]*\]\(#([^)]+)\)", readme):
    if match.group(1) not in anchors:
        fail(f"README.md: missing anchor #{match.group(1)}")

# Security policy and private reporting links.
security = read("SECURITY.md")
for needle in [
    "Supported versions",
    "Report a vulnerability",
    "security/advisories/new",
    "What to expect",
    "## Scope",
    "Safe harbor",
    "Disclosure",
]:
    if needle not in security:
        fail(f"SECURITY.md: missing {needle!r}")
if "SECURITY.md" not in readme:
    fail("README.md: does not link SECURITY.md")
if "SECURITY.md" not in read("CONTRIBUTING.md"):
    fail("CONTRIBUTING.md: does not link SECURITY.md")
if "security/advisories/new" not in read(".github/ISSUE_TEMPLATE/config.yml"):
    fail(".github/ISSUE_TEMPLATE/config.yml: missing private security report link")

# Project tree and new GitHub data files listed in README.
for name in [
    "SECURITY.md",
    "CONTRIBUTING.md",
    "PULL_REQUEST_TEMPLATE.md",
    "dependabot.yml",
    "bug_report.yml",
    "config.yml",
    "check_repo.py",
    "ci.yml",
]:
    if name not in readme:
        fail(f"README.md: project tree does not list {name}")

# Update restart notice: both editions use the same macOS notification
# category, action ids, titles and body, and neither edition shows the old
# blocking dialog.
notifier_files = {
    "SwiftUI notifier": read("app/UpdateNotifier.swift"),
    "Rust notifier": read("rust/src/notify.rs"),
}
for identifier in [
    "HORIDRIVER_UPDATE_RESTART",
    "HORIDRIVER_RESTART_NOW",
    "HORIDRIVER_DO_IT_LATER",
    "Update installed",
    "Reboot Now",
    "Reboot now, or close this notice to do it later.",
]:
    for edition, text in notifier_files.items():
        if identifier not in text:
            fail(f"{edition} is missing update notification text {identifier!r}")
for rel in [
    "app/UpdateChecker.swift",
    "app/UpdateNotifier.swift",
    "rust/src/update.rs",
    "rust/src/notify.rs",
]:
    text = read(rel)
    for banned in ["display dialog", "runAppleScriptDialog", "run_apple_script_dialog"]:
        if banned in text:
            fail(f"{rel}: old update dialog code is still present ({banned!r})")
# The notification must keep one action so macOS shows it directly on the
# banner instead of hiding two actions under the hover-only "Options" menu.
if "actions: [restart, later]" in notifier_files["SwiftUI notifier"]:
    fail("app/UpdateNotifier.swift: extra action would hide Reboot Now under Options")
if "from_slice(&[&*restart, &*later])" in notifier_files["Rust notifier"]:
    fail("rust/src/notify.rs: extra action would hide Reboot Now under Options")

# Both the background worker and the app window register the notification
# delegate/categories, so an action click reaches the handler in either process.
for rel, needle in [
    ("app/BackgroundAgent.swift", "UpdateNotifier.setUp()"),
    ("app/App.swift", "UpdateNotifier.setUp()"),
    ("rust/src/agent.rs", "notify::setup()"),
    ("rust/src/gui.rs", "notify::setup()"),
]:
    if needle not in read(rel):
        fail(f"{rel}: update notification delegate/category setup is missing ({needle})")

# One shared version across the kext, both apps, Cargo.toml and Cargo.lock.
app_plist = read("app/Resources/Info.plist")
kext_plist = read("driver/HORIGIPWheel/Info.plist")
kext_header = read("driver/HORIGIPWheel/HORIGIPWheel.h")
kmod = read("driver/HORIGIPWheel/kmod_info.c")
cargo_toml = read("rust/Cargo.toml")
cargo_lock = read("rust/Cargo.lock")

version_pattern = r"<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>"
versions = {
    "app Info.plist": capture(app_plist, version_pattern, "app/Resources/Info.plist", "app version"),
    "kext Info.plist": capture(kext_plist, version_pattern, "driver/HORIGIPWheel/Info.plist", "kext version"),
    "kext header": capture(
        kext_header, r'#define HORIGIPWheel_VERSION "([^"]+)"', "driver/HORIGIPWheel/HORIGIPWheel.h", "kext version"
    ),
    "kmod_info.c": capture(
        kmod, r'KMOD_EXPLICIT_DECL\([^,]+,\s*"([^"]+)"', "driver/HORIGIPWheel/kmod_info.c", "kext version"
    ),
    "rust/Cargo.toml": capture(cargo_toml, r'(?m)^version = "([^"]+)"', "rust/Cargo.toml", "crate version"),
}
found = {value for value in versions.values() if value}
if len(found) != 1:
    fail(f"version mismatch across editions: {versions}")
cargo_lock_version = capture(
    cargo_lock, r'name = "horidriver-tool"\nversion = "([^"]+)"', "rust/Cargo.lock", "crate version"
)
if cargo_lock_version != versions.get("rust/Cargo.toml"):
    fail(f"rust/Cargo.lock version {cargo_lock_version!r} != Cargo.toml {versions.get('rust/Cargo.toml')!r}")

# Kext bundle version keys (CFBundleVersion) must match the short version too.
for rel, text in [("app/Resources/Info.plist", app_plist), ("driver/HORIGIPWheel/Info.plist", kext_plist)]:
    short = capture(text, version_pattern, rel, "CFBundleShortVersionString")
    bundle = capture(
        text, r"<key>CFBundleVersion</key>\s*<string>([^<]+)</string>", rel, "CFBundleVersion"
    )
    if short and bundle and short != bundle:
        fail(f"{rel}: CFBundleShortVersionString {short} != CFBundleVersion {bundle}")

if errors:
    print("repo checks failed:")
    for error in errors:
        print(f" - {error}")
    sys.exit(1)

version = next(iter(found)) if found else "?"
print(f"repo checks passed: {len(REQUIRED)} files, security links and version {version} match across editions")

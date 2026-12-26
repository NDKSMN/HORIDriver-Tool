# Security Policy

HORIDriver Tool is a macOS driver (`HORIGIPWheel.kext`), an optional root boot helper, and two app editions — SwiftUI and Rust — with a background worker and auto-updater. We welcome good-faith security research and reports.

## Supported versions

| Version | Supported |
| --- | --- |
| 1.0.1 (latest published GitHub release) | Yes — security fixes land here |
| 1.0.0 (older release) | No — upgrade to 1.0.1 |

Both editions (SwiftUI and Rust) and the bundled `HORIGIPWheel.kext` share one version number. Security fixes are not backported to older releases. They ship in the next GitHub release of both editions and the kext. Reports against 1.0.0 are welcome when the problem also affects current `main` or 1.0.1; we confirm the scope in the report.

## Report a vulnerability

**Do not report security problems in public.** Do not open a public GitHub issue, pull request or discussion, and do not post vulnerability details on Discord.

Use GitHub private vulnerability reporting:

1. Open the repository [Security tab](https://github.com/NDKSMN/HORIGIPWeelMacDriver/security) and click **Report a vulnerability**, or open the [private report form](https://github.com/NDKSMN/HORIGIPWeelMacDriver/security/advisories/new) directly.
2. Describe the problem in the private form. Only you and the maintainers can see it.

If GitHub private reporting is not available to you, contact the maintainer (`NDKSMN`) through GitHub or ask for a private ticket on the [Discord server](https://discord.gg/EqMHG4t8X2). Do not share vulnerability details until you are in a private channel.

### What to include

- A short summary and the impact: what a bug or attacker can do.
- The affected part and edition: kext (`driver/HORIGIPWheel/`), boot helper and root scripts (`driver/helper/`, `driver/daemon/`, `driver/setup_helper.sh`, `driver/install.sh`), SwiftUI app (`app/`), Rust app (`rust/`), or the updater and background worker in either edition.
- App and kext version (shown in the sidebar footer and `Info.plist`), macOS version, and Mac architecture.
- Step-by-step reproduction steps or a small proof of concept.
- Relevant logs from **Copy Logs** (remove personal paths, user names and secrets).
- Whether you plan to publish, and any suggested fix.

## What to expect

- We aim to acknowledge reports within **3 business days**.
- We aim to give a first assessment (valid, need more information, or out of scope) within **7 business days**.
- For confirmed issues, we will keep you updated while we work on a fix, at least every **7 days**.
- We will agree on a disclosure date with you. We aim to ship a fix and publish a GitHub security advisory within **90 days** of the report. It can be earlier when the fix is ready, or later if active exploitation or coordination needs more time.
- With your permission, we credit you in the advisory and release notes.
- This is a volunteer project with no bug bounty budget. We cannot pay rewards, but we will thank you publicly if you want.

## Scope

### In scope

- **Kernel driver** (`driver/HORIGIPWheel/`): kernel memory corruption, privilege escalation, kernel panic or hang from crafted USB/GIP data, user-client validation bypass (`GetInfo`, `GetConfig`, `ApplyConfig`, `SetConfig`, `GetState`, `GetLog`, `ClearLog`), malformed config blobs, and bugs in the GIP chunk parser or the HID report descriptor.
- **Boot helper and root scripts**: root escalation through user-writable files or libraries, command injection, path traversal, symlink attacks, and race conditions in `wheel_config.c`, the LaunchDaemon, `setup_helper.sh`, `install.sh`, and the update install scripts.
- **Apps, both editions** (SwiftUI `app/` and Rust `rust/`): local privilege escalation, config/log/update-staging path or symlink tricks, unsafe handling of untrusted input, WebView IPC bridge issues in the Rust edition, unsafe defaults, and leaks between user accounts.
- **Updater and background worker, both editions**: update-validation bypass (HTTPS-only feed and redirects, version and downgrade checks, edition check, symlink and stray-file checks, in-memory validated digest and version with root snapshot re-check) and installing code as root.
- **Release and build scripts**: release asset tampering, zip validation bypass, wrong-edition upgrades, and version or edition metadata mismatches.

### Out of scope

- Forks and modified builds, and problems that only exist in 1.0.0 or older and are already fixed in 1.0.1 or on `main`.
- Problems that need an already-root user, physical access, a compromised Mac, or another user's account.
- Disabling SIP or loading unsigned kexts, and bugs in macOS itself.
- Known limitations listed below (ad-hoc signing, no notarization, missing force feedback).
- Third-party apps, games or drivers; spam, social engineering, and denial of service against GitHub or Discord.

## Known security model and limits

- The kext runs in the kernel. The optional boot helper runs as a root LaunchDaemon and is installed to `/Library/Application Support/HORIGIPWheel/` (owned by root, not writable by other users). Before installing, `setup_helper.sh` snapshots the helper files and plist into a root-only temporary folder, verifies their SHA-256 digests, rejects links and special files, requires `wheel_config` to be a Mach-O binary, copies and verifies any non-system library it needs, and strips ACLs and extended attributes. It stops the old service only after validation passes and exits with an error if the LaunchDaemon does not start, so it never loads a user-writable library as root.
- Both apps are **ad-hoc signed and not notarized** (there is no paid Apple Developer ID). macOS may ask you to allow the app in **System Settings → Privacy & Security**. Download releases only from this repository's GitHub Releases page. Signature and update-trust bypasses are still in scope.
- The updater uses HTTPS GitHub URLs only, takes the zip for its own edition, rejects downgrades, validates the staged app and kext versions, rejects symlinks and stray files, and holds the validated SHA-256 digest and version in memory. It embeds them in the inline root install command; the root script copies the staged bundle into a root-only snapshot, re-checks the digest, version, edition and kext version there, refuses links and special files, strips ACLs and extended attributes, and replaces the app with an atomic rename before installing the kext. The user-writable staging digest file is never used to authorize an install. It always asks for the macOS administrator password. It trusts GitHub TLS and that admin prompt; it does not verify a code signature.
- The Rust edition shows local UI files in a WebKit view and blocks navigation to other pages.
- `HORIDRIVER_SUPPORT_DIR` and `HORIDRIVER_UPDATE_FEED` are test hooks. They only affect that user's own process environment. `HORIDRIVER_SUPPORT_DIR` moves only config, logs, update state and staging; `--apply-config` and `--background-agent` still talk to the installed driver.
- **Same-user trust boundary:** Update staging and the helper/installer checkout are writable by the logged-in user, and the apps are not code-signed. If a process running as that same user changes the staged app, the helper payloads, or the scripts while the admin prompt is open (or between validation and hashing), it can affect what is installed after the user approves the prompt. The updater and helper reduce this window with in-memory digests, root-only snapshots and root-time metadata re-checks, but they cannot fully prevent it without a signed release or a separately trusted payload. Do not run updates or `sudo bash driver/setup_helper.sh` while untrusted code runs as your user.
- Config, update state and update staging live in the user's own `~/Library/Application Support/HORIDriverTool/`; the app log is `~/Library/Logs/HORIDriverTool.log`. Attacks that stay inside one logged-in user's own permissions are not treated as a privilege boundary unless they reach root or kernel access.

## Safe harbor

We support good-faith security research on your own Mac and accounts. If you follow this policy, we will not pursue legal action or ask GitHub to remove your work. Please avoid privacy violations, data destruction, service disruption, and public disclosure before a fix is available. If you accidentally cause harm, stop and tell us.

## Disclosure

We publish a GitHub security advisory and release notes once a fix is available. Please do not publish details before the agreed date. If a fix is not ready by that date, contact us to agree on an extension.

## Non-security bugs

Use [GitHub Issues](https://github.com/NDKSMN/HORIGIPWeelMacDriver/issues) or the Discord feedback forum. Include the **Copy Logs** output if you can. For wheel compatibility reports, see the [README](README.md#wheel-compatibility-and-testing).

---

*Last updated: 2026-12-26.*

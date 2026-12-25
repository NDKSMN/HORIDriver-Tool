# Contributing to HORIDriver Tool

Thanks for helping. The project is free software under GPL-2.0; by contributing, you agree that your changes are shared under the same license and include the source code.

## Every fix goes through a pull request

`main` is protected: direct pushes are blocked. Create a branch from `main`, make a focused change, and open a pull request. The PR template lists the checks. Keep each PR small and say **why** the change exists.

Every pull request runs the GitHub Actions job **Swift + Rust checks** (YAML checks, repo checks, SwiftUI self-tests and Rust tests), and `main` requires this check before merge.

## Keep the repo in sync

- **Both editions:** shared behavior, UI text, protocols, config, data and docs must be updated in both the SwiftUI edition (`app/`) and the Rust edition (`rust/`). If only one edition is affected, say why in the PR.
- **Open source for the Rust edition:** the Rust app source, web UI, build scripts and Cargo files live in this repository (`rust/`) under GPL-2.0. Keep them current with every shared change. Do not add downloaded binaries, build folders, `dist/` packages or generated files to git.
- **Driver and version:** driver or protocol changes belong in `driver/`. Keep the shared version in `app/Resources/Info.plist`, `driver/HORIGIPWheel/Info.plist`, kext headers and `rust/Cargo.toml` matching.
- **Docs and data:** update `README.md`, `SECURITY.md` and the project structure when files, features, data or security behavior change.
- **Packages:** rebuild `dist/` when shipped code or resources change, and say what you did in the PR. `dist/` is ignored by git.

## Checks before you open a PR

1. Repo checks: `python3 .github/scripts/check_repo.py` (links, security files, README tree, shared version parity); CI also parses the YAML files.
2. SwiftUI logic self-tests: `bash app/tests/run_tests.sh`
3. Rust tests: `cd rust && cargo test`
4. Build both editions from source (see [Building from source](README.md#building-from-source)): `bash driver/build.sh`, `bash app/build.sh`, `(cd rust && bash build.sh)`.
5. Test with the wheel or in `--demo` mode (`--skip-setup --tab remap|sensitivity|test|logs`), and include logs or screenshots if they help.
6. Complete the checklist in the pull request template.

## Commits and credit

Write short, clear commit messages that say why. AI-assisted commits use the trailer shown in the README. Do not add secrets, tokens, personal paths or private logs.

## Security

Do not open a public issue or pull request with vulnerability details. Read [`SECURITY.md`](SECURITY.md) and report privately through GitHub security advisories. Security fixes are prepared privately and land through a pull request without exploit details once a fix is ready.

## Wheel tests and questions

Post the wheel model, USB ID, macOS version and **Copy Logs** output in the Discord feedback forum or GitHub Issues. Never post security problems in those public places.

## What changed and why

<!-- One or two sentences. Link the issue if one exists. -->

## Changed parts and editions

- [ ] SwiftUI edition (`app/`)
- [ ] Rust edition (`rust/`) — mirrored from the SwiftUI change, or explained below
- [ ] Driver or boot helper (`driver/`)
- [ ] Docs and GitHub data (`README.md`, `SECURITY.md`, `CONTRIBUTING.md`, `.github/`, `docs/`)

If only one edition changed, say why:

## Checks

- [ ] `python3 .github/scripts/check_repo.py` passed (CI also parses the YAML files)
- [ ] `bash app/tests/run_tests.sh` passed
- [ ] `(cd rust && cargo test)` passed
- [ ] CI check `Swift + Rust checks` passed
- [ ] Both editions build (`driver/build.sh`, `app/build.sh`, `rust/build.sh`), or this PR says why a build is not needed
- [ ] Tested with the wheel or in `--demo` mode (say which screens and actions)
- [ ] README, docs and data updated to match the change, including the Rust edition source and `Cargo.toml` / `Cargo.lock` where relevant
- [ ] `dist/` packages rebuilt if shipped code or resources changed (not committed)
- [ ] No secrets, private logs, binaries or build outputs added

## Security

- [ ] No vulnerability details in this public PR (security reports go through `SECURITY.md`)

# Contributing to BudRelay

Start with the [setup guide](docs/setup.md) and [build instructions](docs/development.md). For a bug or a new device, use the matching issue form. Follow [Security](SECURITY.md) for confidential reports.

## Make a change

1. Create a branch from `main`. Keep each change focused on one behavior.
2. Work in `BudRelay/` for the macOS app, `Widget/` for the extension, and `Tests/` for offline coverage. Use `build.sh` to build the app with the widget embedded.
3. Add a regression test for a bug. When adding a Swift test file, call its test function from `Tests/main.swift`. Add new source dependencies to the test source list in `build.sh` if needed.
4. Update the relevant [guide](README.md#reference) and the Unreleased section of [CHANGELOG.md](CHANGELOG.md) when behavior changes.

## Before opening a pull request

```sh
./build.sh test
./build.sh
bash scripts/package-app.sh
git diff --check
```

For changes to the helper or driver, also [build the LDAC variant](docs/ldac.md#build-and-set-up) on Apple silicon. Building a package does not install it.

Describe how to reproduce the issue, what changed and what you tested. Separate offline results from checks on actual hardware. Include the exact device model, firmware and macOS version for a hardware report. Never assume two Sony models use the same commands. Keep control writes gated on the supported device and reported capabilities.

For UI changes, include light and dark screenshots with sample data. Remove identifying names, Bluetooth addresses, listening history and media titles from screenshots, logs and fixtures. Avoid sending raw captures. Mark simulated readings explicitly.

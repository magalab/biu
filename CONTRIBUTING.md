# Contributing to Biu

Thanks for helping improve Biu. The project is an early macOS beta, so focused changes and
small, reviewable patches are especially useful.

## Development setup

Use macOS 15 or later with a Swift 6 toolchain:

```bash
swift package resolve
swift build
```

## Before opening a pull request

Run the checks relevant to your change. For a normal code change, run the full suite:

```bash
Scripts/swift.sh check
Scripts/secret-scan.sh
swift build -c release
```

For packaging or resource changes, also build and verify a DMG:

```bash
VERSION=0.1.0 BUILD_NUMBER=1 Scripts/build-dmg.sh
Scripts/verify-macos.sh dist/Biu.app dist/Biu_0.1.0_arm64.dmg
```

Please include tests for behavior changes and verify both English and Simplified Chinese when
changing user-visible text.

## Code and pull requests

- Keep the scope of a change focused.
- Preserve the Core/App boundary described in [`Docs/architecture.md`](Docs/architecture.md).
- Do not include secrets, local `.biu` data, build products, or unrelated formatting churn.
- Explain the user-visible behavior, persistence impact, and validation performed in the pull
  request description.
- Use the existing Swift Format configuration and keep `Scripts/swift.sh lint` clean.

## Releases

Maintainers create `vMAJOR.MINOR.PATCH` tags. GitHub Actions builds and verifies the arm64 DMG,
publishes the release, and updates the Homebrew cask. See [`Docs/release.md`](Docs/release.md).

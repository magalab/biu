# Biu release workflow

R1 is versioned as `0.x.y`. CI runs `swift build -c release` and `swift test` on macOS 15
arm64. A tagged release additionally builds the arm64 DMG with
`Scripts/build-dmg.sh`, verifies it, and publishes it to a GitHub Release. The DMG is named
`Biu_<version>_<arch>.dmg` and contains only the app and `README.txt`.

There is no in-app updater. The beta is ad-hoc signed but not notarized, so trusted testers
may need Finder **Open** or **Privacy & Security → Open Anyway**. The package must not
silently remove quarantine attributes or modify system security settings.

After packaging, verify the app and the DMG contents with:

```bash
Scripts/verify-macos.sh dist/Biu.app dist/Biu_0.1.0_arm64.dmg
```

The verifier checks the ad-hoc signature, the app icon resource, DMG metadata, and that the
mounted volume contains only `Biu.app` and `README.txt`.

## gRPC release acceptance

The gRPC release boundary is documented in [`gRPC testing`](grpc-testing.md). Before a
release, verify the local proto path with a fixture covering proto2/proto3 descriptors, strict JSON
validation, imports, enum/oneof fields, metadata, trailers, TLS, deadlines, and cancellation.
The normal test suite keeps external endpoint checks opt-in; run them only from a machine with
direct network access and record sanitized results. User-facing bidirectional streaming and
Protobuf Editions are outside the current release scope.
The gRPC request editor formats protobuf message objects and client-streaming message arrays;
scalar JSON fragments are not valid request payloads for this surface.

The packaging script follows the repository's arm64 release convention and must run on an
arm64 Mac. Set `VERSION`, `BUILD_NUMBER`, `BUNDLE_ID`, or `SIGN_IDENTITY` when a release needs
different metadata. The target is intentionally fixed to `arm64-apple-macosx`. The default `SIGN_IDENTITY=-` is an ad-hoc signature; it is not a
Developer ID signature and does not provide notarization.

## GitHub Actions and Homebrew

Pushing a tag such as `v0.1.0` starts `.github/workflows/release.yml`. The workflow builds
the arm64 DMG, publishes it to a GitHub Release, and updates
`magalab/homebrew-tap/Casks/biu.rb` with the new URL and SHA-256 checksum.

The Biu repository needs a `HOMEBREW_TAP_TOKEN` Actions secret. It must be a token with
Contents write access to `magalab/homebrew-tap`; it is used only by the release job to commit
the cask update to that separate repository. A manual workflow run creates a development DMG
artifact but does not publish a release or update Homebrew.

After the first tagged release, users can install the cask with:

```bash
brew install --cask magalab/tap/biu
```

The project-root `logo.png` is the design source for the welcome screen and app icon.
`AppIcon.icns` is checked into the repository as the reproducible packaging input and is
copied directly into `Biu.app/Contents/Resources/`. `Scripts/build-dmg.sh` never regenerates
the icon and therefore does not require Xcode or `actool`. When the logo changes, a
maintainer can run `Scripts/create-icon.sh`, which uses macOS `sips` and `iconutil` to
generate the ICNS file, then review and commit the updated `AppIcon.icns`.
The welcome screen loads the packaged `AppIcon.icns` resource through `Bundle.main`. The
packaging script places the icon and localization resources in the standard
`Biu.app/Contents/Resources` directory so the app remains a normally code-signable macOS
application bundle.

# Releasing Lilly

Only maintainers with the release environment may publish Lilly. Never commit signing certificates, notarization keys, Sparkle private keys, or passwords.

## Version rules

- `VERSION` is the marketing version and follows SemVer.
- The Git tag is exactly `v<VERSION>`.
- `CFBundleShortVersionString` is injected from `VERSION`.
- `CFBundleVersion` is a positive, monotonically increasing build number.
- Update `CHANGELOG.md` before creating the tag.

## Required GitHub environment secrets

Set the repository variable `APPLE_RELEASE_ENABLED=true` only after every secret below is configured. Until then, signed source tags remain the public distribution channel and the Apple binary release job is skipped.

The protected `release` environment requires maintainer approval and contains:

- `APPLE_CERTIFICATE_P12`: base64-encoded Developer ID Application certificate and private key;
- `APPLE_CERTIFICATE_PASSWORD`;
- `APPLE_KEYCHAIN_PASSWORD`: an ephemeral CI keychain password;
- `APPLE_DEVELOPER_IDENTITY`: the exact `Developer ID Application: …` identity;
- `APPLE_NOTARY_KEY_P8`, `APPLE_NOTARY_KEY_ID`, and `APPLE_NOTARY_ISSUER_ID`;
- `SPARKLE_ED_PRIVATE_KEY`: the Sparkle Ed25519 private key.

Restrict and rotate these credentials independently. Store the offline recovery copy outside the repository and GitHub.

## Local preflight

```bash
./Scripts/check-version.sh
./Scripts/check-repository.sh
swift package resolve
swift test
./Scripts/build-app.sh release
./Scripts/verify-release.sh
```

Run the real integration checks on a maintainer Mac with Codex installed:

```bash
LILLY_RUN_INTEGRATION_TESTS=1 swift test
```

## Local notarized build

Create a notarytool profile and provide the installed Developer ID identity:

```bash
export LILLY_CODE_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export LILLY_NOTARY_PROFILE='lilly-notary'
export LILLY_BUILD_NUMBER=10000
./Scripts/release.sh
```

The first public build starts at `10000`; the GitHub workflow uses `10000 + GITHUB_RUN_NUMBER` for later builds. The script fails before building if a prerequisite is missing. It produces one notarized and stapled application, then derives the ZIP and DMG, appcast, and checksums from it.

## GitHub release

1. Merge the version and changelog change into protected `main`.
2. Confirm CI passes.
3. Create and push the signed tag `v<VERSION>`.
4. Approve the protected `release` environment.
5. Review the draft release, provenance, checksums, notarization result, and appcast URLs.
6. Install the DMG on a clean macOS user account and launch it through Finder.
7. Test a real update from the previous public build.
8. Publish the GitHub Release and make it immutable.

The application feed is `https://github.com/nik1t7n/lilly/releases/latest/download/appcast.xml`; publishing the release atomically advances the updater.

## Verification

```bash
codesign --verify --deep --strict --verbose=2 /Applications/Lilly.app
xcrun stapler validate /Applications/Lilly.app
spctl --assess --type execute --verbose=2 /Applications/Lilly.app
shasum -a 256 -c SHA256SUMS
```

`--deep` is used only for verification. The build signs nested code inside-out and never signs the app with `codesign --deep`.

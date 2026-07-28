# Contributing to Lilly

Lilly accepts focused bug fixes, performance improvements, accessibility work, and carefully scoped product changes.

## Before opening code

- Search existing issues.
- For a meaningful behavior change, open a feature request and describe the user problem first.
- Do not submit Codex sessions, client data, secrets, credentials, or private local paths.
- Do not add telemetry, remote services, or destructive session management without an accepted design.

## Development

Requirements: Apple Silicon Mac, macOS 14+, Xcode 26.6+, Swift 6.3+, and a local Codex installation for integration checks.

```bash
swift package resolve
swift test
./Scripts/build-app.sh release
./Scripts/verify-release.sh
```

Tests that touch real Codex state are opt-in and use your local account and sessions:

```bash
LILLY_RUN_INTEGRATION_TESTS=1 swift test
```

These are real integration tests, not fixtures. Review their scope before running them. They read sessions but do not edit or delete them.

## Pull requests

Keep each pull request to one outcome. Explain what changed, list the smallest real checks run, and note any privacy or migration effect. External dependencies require a clear reason and must be pinned through `Package.resolved`.

All contributions must preserve these invariants:

- existing Codex sessions remain read-only;
- untrusted rollouts are processed with bounded memory;
- model analysis runs read-only with approvals disabled;
- credentials stay with Codex;
- no fake data or silent fallback represents a broken real path as working.

By contributing, you agree that your contribution is licensed under Apache License 2.0.

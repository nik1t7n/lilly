# Changelog

All notable changes to Lilly are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.1.4] - 2026-07-28

### Fixed

- Source-only tags no longer start the Apple binary release job before Developer ID signing and notarization credentials are enabled.

## [0.1.3] - 2026-07-28

### Fixed

- Session capacity colors now consistently use red above the handoff threshold, orange while growing, and green otherwise.

## [0.1.2] - 2026-07-28

### Fixed

- Source installation now closes every process running the target Lilly bundle before replacement and relaunches exactly one updated instance.
- Updated builds relaunch through macOS Launch Services and remain alive after the installer exits.

## [0.1.1] - 2026-07-28

### Added

- Verified source updates from signed SemVer tags, with isolated builds, real tests, one rollback copy, and an AI Agent handoff instruction.
- Sparkle 2 support for future Developer ID distributions.
- Developer ID, notarization, DMG, ZIP, appcast, checksum, and provenance release pipeline.
- Public privacy, security, architecture, contribution, and release documentation.
- Scan-path validation for session files inside the active Codex home.

### Changed

- Codex App Server initialization now reports the real bundle version and uses stable capabilities only.

## [0.1.0] - 2026-07-28

### Added

- Native macOS dashboard for local Codex sessions.
- Configurable size thresholds, search, filtering, sorting, and pagination.
- Streaming, resumable, bounded-memory JSONL analysis with deterministic cleanup and secret redaction.
- Incremental semantic handoff generation, verification, caching, and creation of a clean Codex continuation.
- Persistent background workflows with compact activity cards.
- Session statistics for growth, token use, model mix, tools, latency, compactions, and API-equivalent cost.
- Browser and device-code authentication delegated to the Codex App Server.
- Light, dark, and system themes, menu-bar status, notifications, and launch-at-login support.

[Unreleased]: https://github.com/nik1t7n/lilly/compare/v0.1.4...HEAD
[0.1.4]: https://github.com/nik1t7n/lilly/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/nik1t7n/lilly/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/nik1t7n/lilly/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/nik1t7n/lilly/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/nik1t7n/lilly/releases/tag/v0.1.0

# Lilly Public Release Design

Date: 2026-07-28  
Status: approved product direction, implementation pending  
Owner: Nikita Nosov

## Objective

Turn Lilly from a personal macOS alpha into a trustworthy public product for people who use Codex locally and accumulate long-running sessions. The public release must explain its value clearly, protect local data, ship as a Developer ID-signed and Apple-notarized application, update securely, and expose enough repository policy for users and contributors to trust the project.

The release is not complete when the source merely builds. It is complete only when a user can download one immutable release asset, pass Gatekeeper without a warning, launch Lilly, connect to an installed Codex runtime, receive a cryptographically verified update, and understand what Lilly reads and what it never changes.

## Product Positioning

Lilly protects continuity in long Codex sessions. It watches session growth, explains what consumes the context, preserves the useful decisions and evidence, and creates a clean continuation without modifying the source session.

The public promise is:

> Keep Codex fast without losing the work.

The README is a product page, not an internal engineering note. It leads with the Lilly icon, the promise, a short explanation, a download action, and real product screenshots. It then shows the workflow, benefits, privacy model, requirements, and links to technical documentation. Implementation details remain available but do not dominate the first read.

The interface and public product copy are English-first. The detailed release plan is written in Russian for the owner. Public documentation uses calm, precise language and avoids unsupported performance, savings, or security claims.

## Audience and Requirements

The first public release targets individual developers and small teams using Codex locally on Apple Silicon Macs.

Required environment:

- Apple Silicon Mac;
- macOS 14 or newer;
- Codex available through the ChatGPT macOS application or an installed Codex CLI;
- a valid Codex authentication method supported by the local Codex runtime.

Lilly does not bundle Codex or OpenAI credentials. It discovers the local Codex executable, starts the documented App Server interface, and delegates authentication and token storage to Codex. Lilly is an independent open-source project and must state that it is not affiliated with or endorsed by OpenAI.

## Distribution Model

The repository becomes public only after the owner reviews the prepared history, documentation, screenshots, release settings, and first draft release.

Public distribution uses:

- GitHub as the source repository;
- Apache License 2.0;
- GitHub Releases for immutable versioned assets;
- a notarized DMG as the primary download;
- a notarized ZIP as the Sparkle update enclosure;
- the stable `releases/latest/download/appcast.xml` URL for the Sparkle feed;
- Sparkle 2.9.2 for in-app updates.

The Mac App Store is excluded from the first release. Lilly requires read access to Codex session files and State DB, access to local repositories, and the ability to launch `codex app-server`. App Sandbox would either break the product or require a much larger architecture change with user-selected security-scoped directories and an external helper.

## Versioning

Lilly uses Semantic Versioning.

- `0.y.z` denotes the public preview line while compatibility and the Codex integration contract are still being proven.
- Patch releases contain compatible fixes and security updates.
- Minor releases may add features or intentionally change preview behavior, with migration notes when local state changes.
- `1.0.0` requires a proven update path, documented recovery, stable local data formats, and successful use outside the owner’s Mac.

The source of truth for the marketing version is a tracked `VERSION` file. Release tags use `v<version>`. `CFBundleShortVersionString` is derived from `VERSION`. `CFBundleVersion` is a monotonically increasing integer supplied by the release workflow. The application reports the same values to Codex App Server in `clientInfo` and to Sparkle.

Release notes follow Keep a Changelog. Published GitHub Releases are immutable and never rebuilt under an existing tag.

## Secure Update Architecture

Sparkle is pinned to the exact reviewed version `2.9.2` in Swift Package Manager. The app embeds the Sparkle framework and exposes a native **Check for Updates…** action. Automatic checks follow Sparkle’s standard consent behavior and can be changed in Settings.

Update trust has independent layers:

1. the app is signed with a `Developer ID Application` certificate;
2. Hardened Runtime is enabled with no unnecessary exceptions;
3. Apple notarizes the application and its ticket is stapled before packaging;
4. the ZIP enclosure is signed with a dedicated Sparkle Ed25519 private key;
5. Lilly embeds only the corresponding public key and requires signed updates;
6. the appcast references immutable GitHub Release assets over HTTPS;
7. SHA-256 checksums and GitHub artifact provenance are published with each release.

The Sparkle private key and Apple credentials never enter the repository. They live in the owner’s secure credential store and, after the first local release succeeds, in an approval-protected GitHub release environment. Pull-request workflows never receive release secrets.

No updater fallback accepts unsigned archives. If signature, feed, download, code-signing, or notarization validation fails, the update fails visibly and leaves the installed app unchanged.

## Build and Release Pipeline

The repository has two isolated workflow classes.

### Pull-request CI

PR CI is secret-free and read-only. It:

- checks out a pinned commit of each GitHub Action;
- resolves the committed Swift package lockfile;
- builds the application;
- runs the real bounded test suite;
- validates formatting of release metadata and documentation links;
- verifies that generated or private paths are not tracked;
- performs a repository secret scan;
- uploads no distributable application.

The workflow receives minimum `contents: read` permission. Forked pull requests never execute privileged code with repository secrets.

### Release workflow

The release workflow is manual or tag-gated, runs only from protected `main`, and uses a protected GitHub Environment requiring owner approval. It:

1. validates that `VERSION` matches the immutable `v<version>` tag;
2. builds the release application;
3. embeds and signs nested frameworks;
4. signs the app with Developer ID and Hardened Runtime;
5. verifies the signature and entitlements;
6. submits the artifact with `notarytool`, waits for acceptance, and staples the ticket;
7. verifies Gatekeeper assessment;
8. creates the ZIP and DMG from the same stapled app;
9. signs the ZIP for Sparkle and updates the appcast;
10. produces SHA-256 checksums and build provenance;
11. uploads all assets to a draft GitHub Release;
12. publishes the release only after all assets and release notes are present;
13. attaches the appcast to the same draft GitHub Release; publishing the release advances the stable feed atomically.

The first notarized release is executed locally before GitHub receives Apple or Sparkle signing secrets. This proves the scripts and credentials on the owner’s Mac and avoids debugging privileged CI with unverified steps.

## Runtime Security and Privacy

Lilly’s trust boundary is explicit:

- Codex rollouts and State DB are read-only inputs;
- the original session is never edited, archived, compacted, moved, or deleted;
- Lilly never reads `~/.codex/auth.json` and never stores access or refresh tokens;
- browser and device-code authentication are initiated through Codex App Server;
- synthesis turns use read-only sandbox policy and `approvalPolicy: never`;
- generated summaries, indexes, logs, and receipts stay in Lilly’s Application Support or Caches directories;
- outbound network activity is limited to the local Codex runtime’s own service calls and the Sparkle update feed;
- telemetry, crash upload, analytics, and automatic log upload are absent from the first public release.

The repository includes a threat model covering malicious rollout content, prompt injection inside session logs, secret leakage into summaries, path traversal, oversized JSONL records, update-feed compromise, dependency compromise, compromised signing credentials, and untrusted pull requests.

Public security documentation distinguishes protections that are enforced in code from operational recommendations. Vulnerabilities are reported privately through GitHub Private Vulnerability Reporting or the contact documented in `SECURITY.md`, not through a public issue containing exploit details.

## Repository Policy

The public repository contains:

- `README.md` — product page;
- `LICENSE` and `NOTICE` — Apache 2.0 terms and attribution;
- `PRIVACY.md` — user-readable data handling;
- `SECURITY.md` — supported versions and disclosure process;
- `CONTRIBUTING.md` — local setup, test scope, and pull-request expectations;
- `CODE_OF_CONDUCT.md` — contributor conduct;
- `CHANGELOG.md` — version history;
- `docs/architecture.md` — system boundaries and data flow;
- `docs/threat-model.md` — security analysis;
- `docs/releasing.md` — owner release procedure;
- `docs/troubleshooting.md` — user recovery;
- GitHub issue and pull-request templates;
- pinned CI and release workflows;
- Dependabot configuration for Swift and GitHub Actions.

Before visibility changes, the owner enables branch protection for `main`, required CI, blocked force-pushes and deletions, private vulnerability reporting, secret scanning, Dependabot alerts, SHA-pinned Actions, and immutable releases where the GitHub plan supports them.

Generated builds, caches, local signing files, appcast private keys, notarization credentials, session data, debug logs, and unused icon concepts are excluded from publication.

## Product Screenshots

The README uses real captures of the release build:

1. the session dashboard and threshold signal;
2. Context Breakdown with deterministic cleanup results;
3. Handoff Studio with real phase progress or a verified handoff;
4. Statistics with observed local metrics;
5. Settings with theme and analysis controls.

Screenshots must not expose client names, private prompts, home-directory paths, account identity, thread IDs, API-equivalent amounts that reveal private workloads, tokens, credentials, or notifications from other applications.

The capture source must be a real Codex session containing public Lilly work. Cropping and visual framing are allowed; fabricated metrics, fabricated application states, or AI-generated UI presented as Lilly are prohibited. If a safe real state cannot be produced, that screenshot is omitted rather than replaced with a mock.

## README Structure

The product README follows this order:

1. Lilly logo, name, promise, and release badges;
2. primary screenshot;
3. the problem Lilly solves;
4. a three-step product workflow;
5. feature highlights and practical value;
6. privacy and source-session safety;
7. requirements and installation;
8. update behavior;
9. project status and honest preview limitations;
10. contribution, security, license, and non-affiliation links.

The README does not claim that session size equals model context size, that a handoff guarantees lower billing, that ChatGPT subscription usage equals API pricing, or that Lilly can recover data already deleted by another program.

## Verification Gates

The code and repository preparation gate requires:

- real tests passing;
- release build passing;
- the app launching against the current real Codex installation;
- authentication read and model discovery passing;
- read-only scanning and cached scanning passing;
- a real handoff surviving sheet and window navigation;
- updater feed and signature validation passing with a locally signed release archive;
- no tracked secrets or private session data;
- README links and screenshots reviewed manually.

The public binary gate additionally requires:

- active Apple Developer Program membership;
- a valid `Developer ID Application` certificate;
- valid notarization credentials;
- a dedicated Sparkle Ed25519 key pair;
- successful `codesign`, `notarytool`, `stapler`, and `spctl` checks;
- a draft release built from protected `main`;
- owner approval immediately before making the repository and release public.

## Known External Blockers

No valid code-signing identity is currently installed on the owner’s Mac. Therefore Lilly can be fully prepared and tested with ad-hoc signing, but no build may be described as public-ready, trusted by Gatekeeper, or notarized until the owner joins or confirms Apple Developer Program access and installs a `Developer ID Application` certificate.

Changing the GitHub repository from private to public and publishing a release are external actions. Preparation does not authorize either action automatically. Both occur only after the owner reviews the final repository and draft release.

## Source Basis

- [Apple: Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
- [Apple: Configuring the hardened runtime](https://developer.apple.com/documentation/xcode/configuring-the-hardened-runtime/)
- [Sparkle documentation](https://sparkle-project.org/documentation/)
- [Sparkle security](https://sparkle-project.org/documentation/)
- [GitHub: Immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)
- [GitHub: Artifact attestations](https://docs.github.com/en/actions/concepts/security/artifact-attestations)
- [GitHub: Actions security settings](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository)
- [OpenAI Codex App Server manual](https://learn.chatgpt.com/docs/app-server.md)

<p align="center">
  <img src="Resources/AppIcon.png" width="144" alt="Lilly app icon">
</p>

<h1 align="center">Lilly</h1>

<p align="center"><strong>Keep Codex fast without losing the work.</strong></p>

<p align="center">
  A native, local-first session companion for Codex on macOS.
</p>

<p align="center">
  <a href="https://github.com/nik1t7n/lilly/actions/workflows/ci.yml"><img src="https://github.com/nik1t7n/lilly/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-5E6AD2" alt="Apache 2.0 license"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111111" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/Apple%20Silicon-required-111111" alt="Apple Silicon required">
</p>

![Lilly session overview](docs/images/lilly-overview.png)

Codex sessions can grow from a useful working memory into huge local rollouts. Lilly shows which sessions need attention, extracts the signal without loading the whole file into memory, and prepares a clean continuation when you decide it is time to move on.

Your original session stays exactly where it is. Lilly never edits, archives, or deletes it.

## A clean handoff

Lilly first removes repeated telemetry, raw reasoning records, redundant tool traffic, and oversized output. It keeps the decisions, constraints, verified code state, unresolved questions, and the evidence that matters. Only that reduced context is sent through your authenticated Codex account for synthesis and verification.

The result is a new Codex session that can continue the work without carrying the entire historical rollout.

<p align="center">
  <img src="docs/images/lilly-context.png" width="100%" alt="Lilly context breakdown">
</p>

<p align="center">
  <img src="docs/images/lilly-statistics.png" width="100%" alt="Lilly session statistics">
</p>

<p align="center">
  <img src="docs/images/lilly-settings.png" width="58%" alt="Lilly settings">
</p>

## What you can do

- **Early warning.** See healthy, growing, and critical sessions before they become painful.
- **Streaming analysis.** Scan multi-gigabyte JSONL files with bounded memory instead of opening them whole.
- **Verified continuation.** Produce a structured handoff, verify it against the retained evidence, then open a new task in Codex.
- **Useful statistics.** Understand token use, model mix, session growth, tool activity, compactions, latency, and API-equivalent cost.
- **Incremental work.** Reuse deterministic scans and summaries when a session is unchanged; process only the appended tail when it grows.
- **Background progress.** Leave the window or inspect another session while active scans and handoffs continue.
- **Use your Codex account.** Choose from the models and reasoning efforts available to that account.
- **Native macOS experience.** SwiftUI interface, light and dark themes, menu bar status, notifications, and verified source updates.

## Your data stays under your control

Lilly is local-first and has no developer analytics, telemetry, advertising SDK, or crash-report upload.

- Session discovery reads local Codex metadata and file attributes.
- Existing session files are read-only.
- Lilly does not read or store Codex credentials.
- Analysis uses the Codex App Server already installed on your Mac.
- Session evidence reaches the model only after you explicitly start a handoff, through your own authenticated Codex account.
- Local handoffs and caches remain under your macOS user Library.

Read the exact data contract in [PRIVACY.md](PRIVACY.md) and the trust boundaries in [the threat model](docs/threat-model.md).

## Install from source

Lilly currently targets Apple Silicon Macs running macOS 14 or newer. You also need the Codex desktop app or Codex CLI installed and signed in.

```bash
git clone https://github.com/nik1t7n/lilly.git
cd lilly
latest_tag=$(git tag --list 'v*' --sort=-version:refname | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -1)
git -c gpg.format=ssh \
    -c gpg.ssh.allowedSignersFile=Resources/LillyReleaseSigners \
    verify-tag "$latest_tag"
git checkout --detach "$latest_tag"
./Scripts/install-from-source.sh
```

The script resolves dependencies, runs the real test suite, builds Lilly, verifies the bundle, and installs a single `/Applications/Lilly.app`. Source builds are ad-hoc signed, so macOS may ask you to confirm the first launch in **System Settings → Privacy & Security**.

### Give this instruction to your AI Agent

> Install the latest signed Lilly source release from https://github.com/nik1t7n/lilly. Clone it into a temporary folder, select the newest SemVer tag, verify the annotated tag with `Resources/LillyReleaseSigners` using `git verify-tag` and the SSH signing backend, check out that exact tag, then run `./Scripts/install-from-source.sh`. Keep only `/Applications/Lilly.app`, do not modify any existing project checkout, and report the tag signature, tests, bundle verification, install, and launch results. Fail explicitly if any verification fails.

Source builds check signed Git tags once a day. When an update is available, Lilly can verify, test, rebuild, replace the app, and keep one rollback copy outside Applications. You can also copy the same safe update instruction for your AI Agent from Settings.

Future notarized builds will use Developer ID signing, Apple notarization, and Sparkle without changing the source channel.

## Philosophy

Lilly supports Codex instead of becoming another chat client. You choose when to prepare a handoff and when to create the continuation. The source session remains the authoritative record throughout the process.

## Project

- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- [Architecture](docs/architecture.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Release process](docs/releasing.md)
- [Changelog](CHANGELOG.md)

Lilly is an independent open-source project and is not affiliated with or endorsed by OpenAI. Codex, ChatGPT, and OpenAI are trademarks of OpenAI.

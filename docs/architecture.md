# Architecture

Lilly is a native SwiftUI macOS application. It has no backend and does not implement its own OpenAI authentication.

## Main flow

1. `CodexAppServer` starts the installed `codex app-server --stdio` process and initializes the stable JSON-RPC API.
2. `SessionRepository` opens the Codex state database read-only and loads lightweight thread metadata.
3. The dashboard reads file attributes, not rollout contents, until the user requests analysis.
4. `SessionScanner` reads an approved JSONL rollout in fixed-size blocks. It classifies records, removes noise, redacts common credential forms, and writes bounded evidence to a local spill store.
5. Scan checkpoints bind the cached state to the path, inode, size, timestamps, and fingerprints. An unchanged file is reused; an append-only file resumes from the previous byte offset; a replaced or rewritten file is scanned again.
6. `HandoffEngine` reduces evidence into bounded chunks, reuses content-addressed summaries, and asks Codex to synthesize and verify a structured handoff in a read-only sandbox with approvals disabled.
7. `RolloverCoordinator` asks Codex to create a new task from the verified handoff. The source session is never modified.

## Data stores

- Codex `state_5.sqlite`: read-only session index.
- Codex rollout JSONL: read-only, explicit scan only.
- `~/Library/Application Support/Lilly`: size history and completed handoffs.
- `~/Library/Caches/Lilly`: scan checkpoints, reduced evidence, and summary caches.
- macOS Keychain: Sparkle's private release key exists only on release machines; it is not used by the running app.

## Resource limits

The scanner uses bounded input blocks, bounded record parsing, bounded retained evidence, disk-backed spill storage, and downsampled time-series points. Oversized JSONL records are sampled at the head and tail instead of being retained whole. UI lists are paginated and metadata is cached.

## Network boundaries

Lilly itself has no product backend. Network activity occurs through:

- Codex, when the user starts model-assisted analysis or signs in;
- Sparkle, when checking the public GitHub release feed or downloading an accepted update.

## Update chain

Public releases are built once, signed with Developer ID, notarized by Apple, stapled, packaged as ZIP and DMG, signed for Sparkle with Ed25519, checksummed, and attached to a draft GitHub Release. Lilly requires the matching public key and signed feed before extraction.

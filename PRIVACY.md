# Privacy

Lilly is a local-first macOS application. It does not include developer analytics, advertising, third-party crash reporting, or a Lilly-operated server.

## Data Lilly reads

Lilly reads the following data from the Codex home selected by the user:

- thread metadata from `state_5.sqlite` in read-only mode;
- file size, modification time, and other file attributes;
- a session rollout only after the user starts a scan or handoff;
- Codex account status, available models, and rate-limit information through the local Codex App Server.

Session rollout scanning is restricted to `.jsonl` files under `sessions` and `archived_sessions` inside the active Codex home.

## Data Lilly stores

Lilly stores its own data under the current macOS user account:

- preferences in `UserDefaults`;
- size history and completed handoff artifacts in `~/Library/Application Support/Lilly`;
- resumable scan state, reduced evidence, and summary caches in `~/Library/Caches/Lilly`.

These files can contain redacted excerpts and generated handoff context. Anyone with access to the macOS account may be able to read them.

## Data sent to Codex

Session discovery and deterministic scanning do not send session contents over the network. When the user explicitly starts a handoff, Lilly sends reduced and redacted evidence to the locally installed Codex App Server. Codex then processes it under the user's existing OpenAI authentication and applicable OpenAI terms.

Lilly does not receive, copy, or store Codex access tokens. Browser and device-code sign-in are handled by Codex.

## Existing sessions

Lilly never edits, archives, or deletes an existing Codex session. Creating a continuation writes a new session through Codex while leaving the source session untouched.

## Updates

Source builds check public GitHub tag metadata at most once a day. If the user accepts an update, Lilly downloads the exact signed source tag into a temporary directory, verifies it, runs local tests, and rebuilds the app. Developer ID builds use Sparkle's signed GitHub release feed instead. Session content is never included in update traffic.

## Removing Lilly data

Quit Lilly, then remove its application-support and cache folders if you no longer need saved statistics or handoffs. This does not remove any Codex session.

Last updated: July 28, 2026.

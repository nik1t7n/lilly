# Threat model

## Assets to protect

- Codex session history and client content;
- Codex authentication credentials;
- local repositories referenced by a session;
- generated handoffs and cached evidence;
- the integrity of Lilly updates and release credentials.

## Trust boundaries

Codex rollout content is untrusted input. It may be malformed, extremely large, contain credentials, or include text designed to manipulate a model. The Codex state database is also treated as untrusted when it supplies a rollout path.

GitHub release assets and network responses are untrusted until Sparkle and Apple signature checks succeed. Pull-request code is untrusted and must not receive release secrets.

## Controls

### File-system safety

- The state database is opened read-only.
- Scan paths are canonicalized after resolving symbolic links.
- Only `.jsonl` files below `CODEX_HOME/sessions` or `CODEX_HOME/archived_sessions` are accepted.
- Existing sessions are never edited, archived, or deleted.
- Scan checkpoints are reused only when identity and boundary fingerprints still match.

### Malformed and oversized input

- Input is streamed in fixed-size blocks.
- Ordinary JSON lines and retained excerpts have hard bounds.
- Oversized records retain only bounded fragments.
- Evidence and chart points are bounded; excess evidence spills to local storage.
- A file that changes during a scan fails explicitly.

### Prompt injection and tool execution

Deterministic cleanup runs before model synthesis. Model-assisted turns use Codex with a read-only sandbox and `approvalPolicy: never`. The model is given a structured output schema and cannot approve tool actions. This prevents repository mutation, but no model summary should be treated as infallible: Lilly verifies the draft against retained evidence and keeps the source session as the authoritative record.

### Credentials and private data

- Lilly delegates sign-in and credential storage to Codex.
- Lilly never reads `auth.json`.
- Common private-key, bearer-token, API-key, password, and database-URL forms are redacted before retained evidence is sent for synthesis.
- Redaction is defense in depth, not a guarantee against every possible secret format. Users should not put secrets in prompts or tool output.
- No product analytics or automatic crash-log upload is included.

### Update and build integrity

- Hardened Runtime is enabled without exceptions.
- Nested Sparkle components and the outer app are signed inside-out.
- Release builds require a Developer ID identity, secure timestamp, Apple notarization, and stapling.
- Sparkle requires an Ed25519-signed feed and verifies archives before extraction.
- GitHub Actions are pinned by full commit SHA.
- CI has read-only repository permission and no release secrets.
- The release job uses an owner-protected environment and creates a draft release for final review.

## Residual risks

- A previously unknown secret format may survive redaction.
- An adversarial session can still bias the semantic content of a handoff, even though it cannot obtain tool approval.
- A compromised local macOS account can read Lilly's local caches and handoffs.
- Compromise of both Apple and Sparkle release keys would undermine update authenticity.
- Codex and GitHub availability remain external dependencies.

Security reports should follow [SECURITY.md](../SECURITY.md).

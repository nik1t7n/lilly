# Security policy

## Supported versions

Security fixes are provided for the latest published Lilly release. During the public-preview period, users should update to the newest release before reporting a problem that may already be fixed.

## Report a vulnerability privately

Use [GitHub private vulnerability reporting](https://github.com/nik1t7n/lilly/security/advisories/new). Do not open a public issue for a suspected vulnerability and do not attach Codex sessions, credentials, client data, or unredacted logs.

Include the affected Lilly version, macOS version, reproduction steps, impact, and the smallest redacted evidence necessary. You should receive an acknowledgement within seven days.

## Security boundaries

- Existing Codex sessions are read-only.
- Rollout scans are limited to approved directories inside the active Codex home.
- Model-assisted analysis uses a read-only Codex sandbox with approvals disabled.
- Credentials remain owned and stored by Codex, not Lilly.
- Public updates require Apple code signing, notarization, a stapled ticket, and a Sparkle Ed25519 signature.
- Release credentials are never accepted in issues or pull requests.

The complete model is documented in [docs/threat-model.md](docs/threat-model.md).

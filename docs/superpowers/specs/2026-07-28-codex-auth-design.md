# Codex authentication in Lilly

## Goal

Let a new Lilly user connect a ChatGPT account through Codex without Lilly reading, storing, or refreshing credentials.

## Supported flows

- Browser OAuth: Lilly requests a managed ChatGPT login from Codex App Server, opens the returned URL, and waits for the completion event.
- Device code: Lilly requests a verification URL and one-time code, displays both, and waits for the same completion event.
- Existing session: Lilly reads `account/read` at startup and when Settings opens.
- Cancel and logout: Lilly calls the matching App Server methods. Logout requires explicit confirmation because it affects every Codex client using the same `CODEX_HOME`.

API-key entry and externally managed ChatGPT tokens are intentionally excluded. They would make Lilly handle secrets and are unnecessary for subscription-based Codex access.

## Data flow

`Settings → AppModel → CodexAppServer → codex app-server --stdio`

Codex owns the browser callback, token persistence, refresh, and account storage. Lilly retains only transient non-secret login metadata: login ID, URL, and device code. The UI state is one of idle, starting, waiting, failed, or connected.

## Failure behavior

- A logged-out user can still inspect local sessions; model-backed analysis stays unavailable until authentication succeeds.
- RPC and provider errors appear in the Account section with both login methods available for retry.
- A pending attempt can be cancelled. A late completion event is ignored after cancellation.
- Lilly never silently switches to an API key, another account, or another provider.

## Verification

- Real `account/read` against the installed Codex App Server.
- Real browser login start and cancel.
- Real device-code login start and cancel, including verification URL and one-time code.
- Existing authenticated account rendering in Settings.
- Package tests, release build, code signing, and installed-app smoke check.


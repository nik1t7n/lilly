# Troubleshooting

## Lilly cannot find Codex

Install the Codex desktop app or CLI, then open Lilly Settings and run **Diagnostics**. If Codex uses a custom home, choose that directory in Settings. Lilly delegates authentication to Codex and cannot operate model-assisted handoffs without a working local App Server.

## Sessions do not appear

Confirm the selected Codex home contains `state_5.sqlite` and a `sessions` directory. Lilly shows records with a non-empty preview and only accepts rollout paths under the active Codex home. Use **Refresh** after changing the folder.

## A scan restarts

Lilly resumes only when the same rollout grew by appending bytes and its saved boundary fingerprints still match. Replaced, truncated, rewritten, or moved files are scanned again deliberately.

## A handoff is still running after the window closes

That is expected. Closing a Lilly window does not quit the app. Use the activity shelf or menu-bar item to return to the running workflow. Choose **Quit Lilly** only when you want to stop the application.

## Sign-in opens the wrong browser or device

Use **Device Code** in Settings, open the displayed URL on the preferred browser, and enter the code. Authentication state is owned by Codex, so signing out may also affect other clients using the same Codex home.

## Update checks fail

Confirm the Mac can reach GitHub and has Git plus Xcode's Swift toolchain installed. Source updates accept only annotated release tags whose SSH signature matches `Resources/LillyReleaseSigners`; an unsigned or mismatched tag is rejected before any build or replacement. The detailed build log is at `~/Library/Logs/Lilly/source-update.log`.

## A Codex session says its rollout file is missing

This is a Codex index issue, not something Lilly should repair automatically. Do not create an empty replacement. Locate the original JSONL from backups or an archive, verify its session identifier, restore it to the exact indexed path, and reopen Codex. See [RECOVERY.md](../RECOVERY.md) for a conservative recovery procedure.

## Reporting a bug

Never attach a session JSONL. Include the Lilly version, macOS version, minimal steps, and redacted screenshots. Security issues belong in a private advisory, as described in [SECURITY.md](../SECURITY.md).

# Persistent background workflows

## Problem

Scan, handoff, and rollover state currently live in one global set of `AppModel` properties. Selecting another session runs `restoreWorkflow`, clears those properties, and restores an old artifact and rollover receipt. The underlying unstructured task may continue, but Handoff Studio loses its live state and can show a previous “New Clean Session Created” result above the current operation.

## State model

Lilly keeps one `SessionWorkflowState` per source session in `AppModel`. It owns the scan report, handoff artifact and editable text, rollover receipt, current phase, bounded progress log, failure, timestamps, and shelf visibility. A separate task dictionary retains running Swift concurrency tasks by session ID.

Starting a new scan for a session creates a fresh generation, clears the previous handoff and receipt from the active UI, and leaves all source session files untouched. Selecting or closing a sheet never resets a running workflow. Restoring cached artifacts runs only when that session has no live job.

## Execution

- UI buttons call root-owned start methods instead of wrapping the work in a view-owned task.
- Duplicate work for the same session is rejected while its job is active.
- Different sessions may run concurrently.
- The shared Codex App Server remains alive while the app runs; one job cannot shut it down underneath another.
- Closing the Lilly window does not cancel work. Quitting Lilly still ends in-process jobs.

## Handoff Studio

Handoff Studio prioritizes the current job in this order: running phase and logs, failure and retry, verified draft, new-session receipt, empty state. A stale receipt is never shown while a new workflow is running. Progress uses measured scan fractions and exact chunk counts where available; phases without measurable completion stay indeterminate.

## Activity shelf

The main window has a bottom-trailing, non-modal activity shelf. Each card shows session, project, phase, measured progress when available, and the latest log entry. Clicking opens that session. Dismiss hides the card without cancelling work.

Cards enter from the trailing/bottom edge with a short interruptible spring. The shelf displays at most three card heights; additional jobs remain in a vertically snapping scroll view, producing a bounded wheel-like stack. Reduce Motion uses opacity only. Completed and failed jobs remain until dismissed so outcomes are not lost.

## Verification

- Start a real repeat handoff for a session with an existing rollover receipt and verify the live phase replaces the old success card.
- Switch sessions and close/reopen the detail sheet while work continues.
- Run two real scans concurrently and verify independent progress cards.
- Verify selection, dismissal, scrolling, light/dark appearance, Reduce Motion, package tests, release build, signature, and installed app.


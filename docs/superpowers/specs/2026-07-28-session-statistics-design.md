# Session Statistics Design

## Outcome

The Statistics destination explains one selected Codex rollout using only observed local telemetry. It replaces the current heuristic dashboard with verifiable token, model, context, timing, tool, file, and cost analytics. Source Codex files and State DB remain read-only.

## Scope

- Preserve the existing standalone Statistics button and every non-Statistics screen.
- Extend the existing streaming scanner and checkpoint so unchanged files use cached analytics and growing files process only appended bytes.
- Render a native macOS Statistics page in the current Lilly visual language and both themes.
- Do not invoke a model, invent missing values, or substitute prices for unknown models.

## Data model

The scanner aggregates:

- token usage deltas from cumulative `event_msg/token_count` records, with reset handling;
- model, reasoning effort, and service tier changes from turn and thread settings records;
- request-level context utilization and API-equivalent cost;
- completed-turn duration and time to first token;
- tool call count, output bytes, outcome, affected files, and repeated signatures;
- file composition, compactions, model switches, fork ancestry, and time-series buckets.

High-volume series are deterministically downsampled before persistence. Full-session counters remain exact.

## Pricing

Pricing uses an explicit versioned catalog keyed by exact model ID. It supports standard short/long-context input, cached input, cache writes, and output prices. A request above 272,000 input tokens uses long-context rates for the full request. Reasoning tokens are reported separately but never billed twice because they are included in output tokens.

The UI calls the result `API equivalent`, not actual ChatGPT spend. Unknown models or unknown service tiers show an unavailable or qualified result; there is no default model fallback.

## Interface

The page contains:

1. scope and indexing status;
2. a compact metric strip for API equivalent, observed tokens, cache reuse, and active time;
3. one primary chart switchable between context, tokens, cost, and file growth;
4. cost composition and context pressure;
5. tool activity and file hotspots;
6. a chronological session story;
7. deterministic notable signals and a bounded handoff-threshold forecast.

Charts keep axes, units, accessible summaries, and hover/drag inspection. Sections use the existing materials, typography, spacing, radii, semantic colors, and reduced-motion behavior. Empty or unsupported metrics explain what is missing instead of rendering fake zeroes.

## Forecast

The forecast uses the median recent positive bytes-per-completed-turn and its interquartile range. It appears only with at least eight usable recent turns and reports a range. No context-capacity or monetary-savings forecast is inferred from file size.

## Verification

- Focused deterministic pricing and aggregation checks.
- Existing real Codex App Server and scanner tests.
- Full scan of a real local session followed by an unchanged cached scan.
- Release build and visual inspection of Statistics using a real heavy session in light and dark appearances.

## Out of scope

- Editing, moving, archiving, or deleting Codex sessions.
- AI-authored interpretations.
- Productivity or quality scores.
- Exact subtraction of copied fork ancestry when the rollout cannot prove the boundary.
- Account-wide Analytics.

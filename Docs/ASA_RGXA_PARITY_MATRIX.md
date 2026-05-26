# ASA ↔ RGXA Parity Matrix

## Purpose

This document maps RGXA capabilities to ASA and records what was ported, what remains different, and which changes are blocked by stop conditions.

| Capability | RGXA evidence | ASA current state | Gap | ASA migration direction | Status |
|---|---|---|---|---|---|
| Workspace/package structure | Cargo workspace with focused crates (`rgxa-core`, `rgxa-agent-core`, `rgxa-runtime`, etc.) | SwiftPM package with public integration products `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, facade `ASA`, and executable `asa`; internal targets are `ASACore`, `ASARuntime`, `ASAApplication`, `ASAAdapters`, `ASACommand`, `ASASoaCLIKit`, with provider transport supplied by external `providers-soa` product `soaKit`. | Public layer products are intentionally exposed for downstream composition. | Keep facade simple and integration product boundaries guarded. | Implemented |
| CLI entrypoint | `src/main.rs` delegates to `rgxa_cli::run`. | `Sources/ASACommand/ASACommandMain.swift` owns top-level process dispatch; route parsing and runtime assembly are split across focused `ASACommand` files. | ASA CLI behavior is now split, but still intentionally owns executable composition. | Keep split files unless a CLI contract test proves a simpler layout. | Implemented |
| Task state machine | `TaskPhase`, `TaskState`, reducer in agent-core. | `TaskState`, `TaskEvent`, `TaskReducer` in ASACore. | Parity is high. | Keep Core pure; extend with tests before feature changes. | Implemented baseline |
| Action contract | Read/write/edit/multiedit, evidence read/grep/glob/semantic, web fetch/search, run checks, final answer. | ASA has analogous `TaskCommand`/model actions, evidence, file, web, checks, final response. | Exact names and decode policy differ. | Map action names at adapter boundary, not by duplicating state truth. | Partially implemented |
| Model decode | Non-JSON is final answer; JSON object maps to action. | `ActionParser.parseSingle` extracts valid JSON object from text and parses action/final. | ASA may accept embedded JSON more aggressively than RGXA. | Future change requires action contract test matrix. | Deferred |
| Ledger/journal | SQLite event ledger + projection freshness. | JSONL journal + JSON effect records. | ASA lacks RGXA SQLite projection freshness model. | Do not migrate persisted format without approval. | Blocked by persisted format stop condition |
| Artifacts | Content-addressed SHA-256 artifact store. | Effect records keep output/events; no separate artifact store. | Missing artifact-store parity. | Design as future runtime module; no code change now. | Blocked by persisted format/public contract |
| Effect idempotency | Runtime records events/artifacts; permissioned execution. | EffectStore has stable command key and retry status; service retry semantics still need alignment. | Retry policy change is a stop condition. | Document and require explicit policy approval. | Blocked by retry policy stop condition |
| Run ID semantics | Ledger run identity is durable run truth. | Original ASA silently reused existing run even with different input. | User path defect. | Compare normalized `StartInput` on existing run and throw `run_id_conflict`. | Implemented |
| Skill registry | Local/plugin skills, SKILL.md, commands, resources. | SkillInventory/SkillPromptLoader with plugin/commands/support. | Linux recursive listing defect found. | Replace Foundation enumerator dependency with explicit recursive walk. | Implemented |
| Provider/auth | Provider crate with auth state and Responses API. | External `providers-soa` `soaKit` + ASA's `ASASoaCLIKit` wrapper + `ASASoaModelPort`. | Provider ownership moved to the upstream package; ASA verifies adapter and CLI integration. | Keep auth.json as the default credential source and do not re-vendor provider internals. | Implemented |
| Web | Runner web fetch; web search unsupported in executor in places. | HTTPWebPort fetch/search endpoint, private target checks. | DNS-resolved private-IP hardening remains. | Security hardening needs explicit scope. | Deferred |
| Verification | Evaluator/projection freshness plus narrow contract. | Verification.swift has richer heuristic checks; renderer avoids fake success. | Different semantics. | Keep explicit checks; do not claim semantic truth. | No change |
| Testing | Rust tests across crates; cargo unavailable due dependency fetch failure here. | Current local verification runs SwiftPM build/test against ASA plus external `soaKit`. | RGXA execution verification blocked. | Record verification limit. | Implemented docs |

## Import Rules

1. Do not copy RGXA Rust layering mechanically into Swift.
2. Preserve ASA's Swift-native shape: value Core, actor runtime boundary, explicit ports, deterministic reducer.
3. Treat ledger/artifact/public package surface/retry changes as stop-condition work requiring explicit approval.
4. Any parity change must have a failing test first or an identified user-path defect.

## Immediate Ported Items

- Run identity invariant: existing `runID` must match normalized `StartInput`.
- Cross-platform skill inventory: recursive listing no longer depends on platform-specific `FileManager.enumerator` behavior.
- Linux test portability: `FoundationNetworking` imported where URL networking test types are used.
- Test process lifecycle: fake relay test now escalates to SIGKILL after a bounded terminate wait.
- Swift 6 test discovery warnings: XCTest test classes with no mutable instance state now have audited `@unchecked Sendable` conformance with safety comments.

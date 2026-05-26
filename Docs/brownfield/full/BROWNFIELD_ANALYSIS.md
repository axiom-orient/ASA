# ASA Brownfield Analysis

## 0. Input Identification

- [FACT] Input path: `/Users/axient/repoAgent/agents/ASA`.
- [FACT] Input kind: directory.
- [FACT] Analysis root path: `/Users/axient/repoAgent/agents/ASA`.
- [FACT] Root directory name: `ASA`.
- [FACT] Scope boundary is the root directory only; sibling directories and Git metadata outside this directory are not evidence.
- [FACT] Full inventory command: `python3 /Users/axient/.codex/skills/analyze-repo-brownfield/scripts/repo_inventory.py /Users/axient/repoAgent/agents/ASA`.
- [FACT] Current release-prep source inventory excluding `.build`, `.swiftpm`, and `.DS_Store`: 70 files; Swift source 41, Swift tests 14, Markdown docs 12.
- [FACT] Inventory categories are multi-label; Swift test files count as both `source` and `test`, and `Package.swift` counts as both `source` and `config/build/script`.
- [UNKNOWN] Git tracked/untracked state is not verifiable because `/Users/axient/repoAgent/agents/ASA` is not a Git repository root in this environment; GitHub publication is blocked until the verified source is placed in the intended Git repository.

## 1. Full Structure Summary

- [FACT] ASA is a SwiftPM package for macOS 14 with Swift language mode 6. Evidence: `Package.swift`.
- [FACT] Public SwiftPM products are `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, `ASA`, and `asa`. Evidence: `Package.swift`, `Tests/ASACommandTests/RepositoryGuardTests.swift`.
- [FACT] Internal targets are `ASACore`, `ASARuntime`, `ASAApplication`, `ASAAdapters`, `ASASoaCLIKit`, `ASA`, and `ASACommand`; provider transport is supplied by external `providers-soa` product `soaKit`. Evidence: `Package.swift`.
- [FACT] The CLI process entrypoint is `@main struct ASACommand`. Evidence: `Sources/ASACommand/ASACommandMain.swift`.
- [FACT] The public library entrypoint is `ASAClient.run(text:runID:)`. Evidence: `Sources/ASA/ASAClient.swift`.
- [FACT] The core runtime state machine is `TaskReducer.reduce(_:_:)` over `TaskState` and `TaskEvent`. Evidence: `Sources/ASACore/TaskReducer.swift`, `Sources/ASACore/TaskTypes.swift`.
- [FACT] Runtime persistence lives in `ASARuntime`; `ASAApplication` now depends only on `ASACore` and receives journal/effect persistence through Core port protocols. Evidence: `Package.swift`, `Sources/ASAApplication/CoreService.swift`, `Sources/ASACore/Ports.swift`.
- [INFERENCE] The project identity is a local agent runtime and CLI that combines a replayable state machine, explicit I/O ports, journal/effect persistence, provider adapters, prompt-only skill loading, hook support, and final-output verification.
- [INFERENCE] Core and Application layering is cleaner after dependency inversion; remaining high-risk areas are broad adapter responsibilities and live provider behavior.

## 2. File Inventory

- [FACT] Current release-prep source inventory excluding `.build`, `.swiftpm`, and `.DS_Store`: 70 files; Swift source 41, Swift tests 14, Markdown docs 12.
- [FACT] Manifest/config surface: `Package.swift`.
- [FACT] Documentation surface: `README.md`, `Docs/ARCHITECTURE.md`, `Docs/ASA_RGXA_PARITY_MATRIX.md`, `Docs/DECISIONS.md`, `Docs/INVARIANTS.md`, `Docs/MINIGO_PARITY_BROWNFIELD_AND_IMPLEMENTATION_PLAN.md`, `Docs/README.md`, `Docs/RELEASE_RUNBOOK.md`, `Docs/RENEWAL_REVIEW.md`, `Docs/brownfield/README.md`, `Docs/brownfield/full/README.md`, `Docs/brownfield/full/BROWNFIELD_ANALYSIS.md`, `Verification/README.md`.
- [FACT] Source surface under `Sources/`: `ASA`, `ASACore`, `ASARuntime`, `ASAApplication`, `ASAAdapters`, `ASACommand`, `ASASoaCLIKit`, and `ASALocalAdapters`; provider implementation source is no longer vendored in this tree.
- [FACT] Test surface under `Tests/`: ASA tests cover facade, Core, Runtime, Application, Adapters, Command, LocalAdapters, and the ASA provider CLI wrapper; upstream provider internals are covered by `providers-soa`.
- [FACT] Generated/log artifacts are reproducible under `Verification/` when needed; stale checked logs are not part of the current source surface.
- [FACT] No vendor directory, archive directory, or dependency cache is present in the scanned tree.

## 3. Core File Analysis

- [FACT] `Package.swift` owns the public products, internal targets, test targets, macOS platform, and Swift language mode.
- [FACT] `Sources/ASACommand/ASACommandMain.swift` parses `CommandLine.arguments`, routes help/provider/run behavior, renders `CoreResult`, exits 1 on failed task state, and exits 2 on thrown errors.
- [FACT] `Sources/ASACommand/CommandRoute.swift`, `RunArgumentParser.swift`, `GlobalProviderArgumentParser.swift`, `RunOptions.swift`, and `RunOptions+Runtime.swift` own CLI route parsing, provider flag parsing, runtime option parsing, runtime assembly, skill loading, and hook setup.
- [FACT] `Sources/ASA/ASAClient.swift` is the public facade that assembles default deterministic/provider ports, journal/effect stores, file/evidence/web adapters, and `CoreService`.
- [FACT] `Sources/ASACore/TaskTypes.swift` defines phases, start input, context, plan, pending commands, results, failures, checks, prompt input, commands, events, and model output.
- [FACT] `Sources/ASACore/TaskReducer.swift` owns deterministic state transitions, default checks, action normalization, command construction, replay, and run input migration helpers.
- [FACT] `Sources/ASACore/Ports.swift` owns model/file/evidence/web/verification/human/clock/identifier/journal/effect/tool-hook protocols and the command-to-port boundary mapping.
- [FACT] `Sources/ASAApplication/CoreService.swift` owns the actor-run event loop, journal replay, run-id conflict handling, signal/timeout handling, effect reservation, hook interception, command execution, and result rendering input.
- [FACT] `Sources/ASAApplication/CommandInterpreter.swift` maps declarative `TaskCommand` values to configured ports and keeps edit/multiedit protected by prior file snapshots.
- [FACT] `Sources/ASARuntime/JournalStore.swift`, `EffectStore.swift`, and `RuntimeClock.swift` implement JSONL journal persistence, JSON effect idempotency/retry records, and clock ports.
- [FACT] `Sources/ASAAdapters/*` implements filesystem policy/path resolution, local evidence, disabled/HTTP web, provider model bridge, deterministic model, prompt-only skills, inventory, shell skill extension, and plugin hook adapters.
- [FACT] External `providers-soa` `soaKit` owns provider auth state, token refresh, request shaping, response/SSE parsing, file lock/persistence, and transport-level errors. Evidence: `Package.swift`.
- [FACT] `Sources/ASASoaCLIKit/*` owns provider CLI parsing, execution, status models, and text rendering.
- [INFERENCE] `TaskReducer`, `CoreService`, `TaskCommandInterpreter`, `JSONLTaskJournalStore`, `JSONTaskEffectStore`, `ASAClient`, and `ASACommand` are the behavior-bearing core runtime path.
- [INFERENCE] `ASAAdapters` and external `soaKit` are core to real provider/file/web/skill operation but replaceable behind Core ports or provider boundaries.

## 4. Module Map

- [FACT] `ASACore` has no internal target dependencies. Evidence: `Package.swift`.
- [FACT] `ASARuntime` depends only on `ASACore`. Evidence: `Package.swift`.
- [FACT] `ASAApplication` depends only on `ASACore`. Evidence: `Package.swift`.
- [FACT] `ASAAdapters` depends on `ASACore` and external `soaKit`. Evidence: `Package.swift`.
- [FACT] `ASASoaCLIKit` depends on external `soaKit`. Evidence: `Package.swift`.
- [FACT] `ASA` depends on `ASACore`, `ASARuntime`, `ASAApplication`, and `ASAAdapters`. Evidence: `Package.swift`.
- [FACT] `ASACommand` depends on `ASACore`, `ASARuntime`, `ASAApplication`, `ASAAdapters`, and `ASASoaCLIKit`. Evidence: `Package.swift`.
- [FACT] Import direction is guarded by repository tests. Evidence: `Tests/ASACommandTests/RepositoryGuardTests.swift`.
- [FACT] `ASAApplication` does not import `ASARuntime`; journal/effect persistence is consumed through `TaskJournalPort` and `TaskEffectPort`. Evidence: `Sources/ASAApplication/CoreService.swift`, `Sources/ASACore/Ports.swift`.
- [INFERENCE] The strongest stable boundary is Core: value state, reducer, verification, action parser, and port contracts are independent of concrete I/O.
- [INFERENCE] The broadest boundary is Adapters: filesystem, evidence, web, provider bridge, skills, shell extension, and hooks share one target.
- [UNKNOWN] External package consumers are not discoverable from this local tree.

## 5. Runtime Flow

- [FACT] CLI start point: `ASACommand.main()` in `Sources/ASACommand/ASACommandMain.swift`.
- [FACT] Library start point: `ASAClient.run(text:runID:)` in `Sources/ASA/ASAClient.swift`.
- [FACT] CLI inputs are process arguments, provider flags, run text, roots, web flags, skill flags, hook flags, and output mode. Evidence: `Sources/ASACommand/RunArgumentParser.swift`, `Sources/ASACommand/GlobalProviderArgumentParser.swift`.
- [FACT] Runtime assembly creates clock, journal, effect store, file/evidence/web/model ports, optional skill blocks, optional hooks, and `CoreService`. Evidence: `Sources/ASACommand/RunOptions+Runtime.swift`, `Sources/ASA/ASAClient.swift`.
- [FACT] `CoreService.run` normalizes run id, creates `StartInput`, replays existing journal state, rejects conflicting start input, then advances from `.start`. Evidence: `Sources/ASAApplication/CoreService.swift`.
- [FACT] `CoreService.advance` loops through reducer events, appends journal records, reserves effects, executes commands, stores effect success/failure, and stops on wait or terminal phases. Evidence: `Sources/ASAApplication/CoreService.swift`.
- [FACT] State changes are represented by `TaskState.version`, `phase`, `context`, `plan`, `pending`, `result`, `verification`, and `failure`. Evidence: `Sources/ASACore/TaskTypes.swift`.
- [FACT] External I/O is performed by ports: model, file, evidence, web, verification, human signal, journal, effect, and tool hook. Evidence: `Sources/ASACore/Ports.swift`, `Sources/ASAApplication/CommandInterpreter.swift`, `Sources/ASAApplication/CoreService.swift`.
- [FACT] Outputs are text or JSON CLI rendering, public `ASAClient.Result`, journal files, and effect JSON records. Evidence: `Sources/ASAApplication/CoreResultRenderer.swift`, `Sources/ASA/ASAClient.swift`, `Sources/ASARuntime/JournalStore.swift`, `Sources/ASARuntime/EffectStore.swift`.
- [FACT] Failure paths include invalid CLI options, unsupported provider, missing task text, run-id conflict, transition limit, missing port, missing prior file snapshot, file policy failure, web disabled/private target failure, hook block, timeout mismatch, verification failure, provider auth/network failure, and release-env absence. Evidence: `Sources/ASACommand/*`, `Sources/ASAApplication/*`, `Sources/ASAAdapters/*`, external `soaKit`, `Docs/RELEASE_RUNBOOK.md`.

## 6. Dependency Map

- [FACT] `providers-soa` is the only third-party SwiftPM package dependency and is pinned exactly in `Package.swift`/`Package.resolved`.
- [FACT] Foundation is used for URL, file, JSON, date, process, and network-supporting APIs across runtime, adapters, application, CLI, and provider code. Evidence: `Sources/**/*.swift`.
- [FACT] Darwin/Glibc imports are limited to the CLI entrypoint for process exit compatibility. Evidence: `Sources/ASACommand/ASACommandMain.swift`.
- [FACT] XCTest and Swift Testing are test-only dependencies. Evidence: `Tests/**/*.swift`.
- [INFERENCE] Dependency risk is mostly self-owned code complexity rather than external package churn.
- [INFERENCE] External `soaKit` is the provider-effect boundary with network, auth, token refresh, file lock, and auth persistence effects.
- [INFERENCE] `ASAAdapters` couples several effect families in one target, which increases blast radius for skill/plugin/provider/web changes.

## 7. Core Abstractions

- [FACT] `TaskState`, `TaskEvent`, and `TaskReducer` control replayable task identity, phase transitions, pending work, output, verification, and failure state.
- [FACT] `TaskCommand` controls declarative effects that Application may execute through ports.
- [FACT] `Task*Port` protocols define the I/O boundary between policy/state and concrete effects.
- [FACT] `TaskJournalPort` and `TaskEffectPort` now include the replay/path and event-preserving success operations needed by `CoreService`.
- [FACT] `CoreService` controls orchestration, idempotent effect execution, hooks, signals, timeouts, and journal-backed result creation.
- [FACT] `TaskCommandInterpreter` controls command-to-port dispatch and file edit preconditions.
- [FACT] `ASAClient` controls the public library facade and default runtime assembly.
- [FACT] `ASACommand` controls executable routing and operator-facing CLI behavior.
- [INFERENCE] Breaking the reducer/event/command contract would break replay, effect idempotency, CLI run behavior, facade behavior, and verification.
- [INFERENCE] Breaking the port contracts would leak concrete I/O back into Core/Application and make persistence/provider replacement harder.

## 8. Risks and Gaps

- [FACT] Live provider verification depends on a ready resolved auth.json, optional `OPENAI_BASE_URL`/`OPENAI_MODEL`, and network availability. Evidence: `Docs/RELEASE_RUNBOOK.md`.
- [FACT] Live provider evidence must be regenerated during the release window; stale checked logs are not retained.
- [FACT] Live web evidence must be regenerated in the intended release environment.
- [FACT] CLI E2E artifacts can be regenerated from `Verification/README.md`.
- [FACT] Tests cover reducer transitions, parser behavior, verification checks, port boundaries, journal/effect persistence, application orchestration, file/evidence/web adapters, skill/plugin/hook behavior, provider auth/request shaping, provider coordination, provider CLI parsing, CLI routing, and public facade behavior. Evidence: `Tests/`.
- [INFERENCE] A remaining coverage gap is broad CLI E2E over model-emitted file/evidence/web/hook actions; most of those paths are protected at unit/integration level rather than through the built executable.
- [INFERENCE] DNS-resolved private-IP blocking is not proven by the current HTTP web tests; literal private/local target rejection is proven. Evidence: `Tests/ASAAdaptersTests/AdapterTests.swift`.
- [INFERENCE] Provider behavior remains sensitive to external API policy and response shape despite local stub coverage.
- [UNKNOWN] Package publication, signed binary distribution, rollback telemetry, GitHub remote metadata, and external consumer compatibility are not present in this tree.
- [UNKNOWN] Full compatibility with arbitrary Claude plugin marketplace layouts is not provable from this repository alone.

## 9. Reverse Engineering Summary

- [FACT] One-line project identity: ASA is a Swift 6 macOS 14+ package and CLI for running a replayable local agent task through explicit ports, durable journal/effect records, provider adapters, skill context, hooks, and verification.
- [FACT] Most important entrypoint: `Sources/ASACommand/ASACommandMain.swift` for CLI and `Sources/ASA/ASAClient.swift` for library consumers.
- [FACT] Most important runtime flow: CLI/facade assembly creates ports and stores, `CoreService` advances `TaskReducer` events, effects execute through ports, journal/effect records persist the run, and renderer/facade returns final output.
- [INFERENCE] Most important structure risk after the boundary cleanup is adapter/provider breadth rather than Core/Application dependency direction.
- [INFERENCE] Documentation next work is to keep parity docs tied to current code and checked verification logs.
- [INFERENCE] Refactoring next work is to split adapter effect families only when a concrete change requires it.
- [INFERENCE] Porting next work is to treat persisted format, retry semantics, artifact storage, and public API expansion as explicit stop-condition work.
- [INFERENCE] Test next work is executable-level action-path smoke for file/evidence/web/hook commands if the deterministic model gains scripted actions.
- [INFERENCE] Productization next work is GitHub repository placement/remote verification, release-environment live provider proof, packaging/signing policy, rollback evidence, and monitoring expectations.

## 10. Consistency Review

- [FACT] `README.md`, `Docs/ARCHITECTURE.md`, `Docs/INVARIANTS.md`, `Docs/ASA_RGXA_PARITY_MATRIX.md`, `Docs/MINIGO_PARITY_BROWNFIELD_AND_IMPLEMENTATION_PLAN.md`, and `Verification/README.md` now align on public products `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, `ASA`, and `asa`.
- [FACT] Package manifest, Architecture docs, Invariants docs, and repository guard tests now align that `ASAApplication` depends only on `ASACore`. Evidence: `Package.swift`, `Docs/ARCHITECTURE.md`, `Docs/INVARIANTS.md`, `Tests/ASACommandTests/RepositoryGuardTests.swift`.
- [FACT] CLI/provider entrypoints are evidence-backed by `Sources/ASACommand/ASACommandMain.swift`, `Sources/ASACommand/CommandRoute.swift`, and `Sources/ASASoaCLIKit/CLIApplication.swift`.
- [FACT] Runtime flow is evidence-backed by `Sources/ASACommand/RunOptions+Runtime.swift`, `Sources/ASA/ASAClient.swift`, `Sources/ASAApplication/CoreService.swift`, `Sources/ASAApplication/CommandInterpreter.swift`, and `Sources/ASACore/TaskReducer.swift`.
- [FACT] Test behavior is evidence-backed by `Tests/`.
- [FACT] Generated verification artifacts are isolated under `Verification/` when regenerated.
- [UNKNOWN] Live provider pass remains environment-dependent and must not be claimed from missing-env evidence.
- [UNKNOWN] Git cleanliness, GitHub remote destination, and tracked artifact status cannot be established without repository metadata.

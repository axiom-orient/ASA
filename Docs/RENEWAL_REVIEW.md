# ASA Renewal Review

## Conclusion

- [FACT] The package now has an explicit public SwiftPM surface: `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, `ASA`, and `asa`. Evidence: `Package.swift`.
- [FACT] The implementation still preserves Core, Runtime, Application, Adapters, provider, CLI kit, and command targets. Evidence: `Package.swift`.
- [INFERENCE] This matches the current product direction better than the stale facade-only docs: standalone callers use `ASA`, while downstream integrators can compose the exposed kits.

## Rulebook Review

- [FACT] Core has no adapter/application/runtime imports and is guarded by tests. Evidence: `Tests/ASACommandTests/RepositoryGuardTests.swift`.
- [FACT] Core reducer and action/parser/verification tests cover deterministic state transitions and verification failure paths. Evidence: `Tests/ASACoreTests/TaskReducerTests.swift`, `Tests/ASACoreTests/ActionParserTests.swift`, `Tests/ASACoreTests/VerificationTests.swift`.
- [FACT] Runtime and adapter stateful resources are actors or bounded values. Evidence: `Sources/ASARuntime/JournalStore.swift`, `Sources/ASARuntime/EffectStore.swift`, `Sources/ASAAdapters/LocalFilePort.swift`.
- [FACT] CLI assembly is no longer a single 545-line file; it is split by routing, options, runtime assembly, usage, and helpers. Evidence: `Sources/ASACommand/`.
- [UNKNOWN] OpenAI API key transport and ChatGPT auth transport require live credentials and must be proven in the release environment.

## Problems Fixed

- [FACT] Stale verification commands using removed final override options were removed from `Verification/README.md`.
- [FACT] Stale build/test logs will be regenerated from the current code and `/tmp/asa-verification-build`.
- [FACT] Historical docs that duplicated old phase reports were removed.

## Current Acceptance

- [FACT] Local proof commands are documented in `Verification/README.md` and `Docs/RELEASE_RUNBOOK.md`.
- [FACT] Repository guard tests now assert the public product surface. Evidence: `Tests/ASACommandTests/RepositoryGuardTests.swift`.
- [FACT] Public facade behavior is covered by `Tests/ASATests/ASAClientTests.swift`.

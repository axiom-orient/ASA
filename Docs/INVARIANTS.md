# ASA Invariants

1. [FACT] `ASACore` must not import `ASARuntime`, `ASAApplication`, `ASAAdapters`, `ASACommand`, `ASASoaCLIKit`, or external provider module `soaKit`. Evidence: `Tests/ASACommandTests/RepositoryGuardTests.swift`.
2. [FACT] The public SwiftPM products must remain exactly `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, `ASA`, and `asa`. Evidence: `Package.swift`, `Tests/ASACommandTests/RepositoryGuardTests.swift`.
3. [FACT] `ASAApplication` must not import `ASARuntime`; journal/effect persistence enters through `TaskJournalPort` and `TaskEffectPort`. Evidence: `Package.swift`, `Sources/ASAApplication/CoreService.swift`, `Sources/ASACore/Ports.swift`, `Tests/ASACommandTests/RepositoryGuardTests.swift`.
4. [FACT] Core transitions must be deterministic value transformations over `TaskState` and `TaskEvent`. Evidence: `Sources/ASACore/TaskReducer.swift`, `Tests/ASACoreTests/TaskReducerTests.swift`.
5. [FACT] Core port protocols are `Sendable` and live in `ASACore`. Evidence: `Sources/ASACore/Ports.swift`.
6. [FACT] Journal and effect persistence must remain outside Core and Application implementation code. Evidence: `Sources/ASARuntime/JournalStore.swift`, `Sources/ASARuntime/EffectStore.swift`, `Package.swift`.
7. [FACT] Shared mutable runtime resources must be isolated by actors. Evidence: `Sources/ASAApplication/CoreService.swift`, `Sources/ASARuntime/JournalStore.swift`, `Sources/ASARuntime/EffectStore.swift`, `Sources/ASAAdapters/LocalFilePort.swift`.
8. [FACT] File writes through `LocalFilePort` require policy checks and fresh-read protection. Evidence: `Sources/ASAAdapters/LocalFilePort.swift`, `Tests/ASAAdaptersTests/AdapterTests.swift`.
9. [FACT] Web access is disabled unless a web adapter is explicitly selected. Evidence: `Sources/ASAAdapters/DisabledWebPort.swift`, `Sources/ASACommand/RunOptions+Runtime.swift`.
10. [FACT] Prompt-only skills must stay bounded by byte and line budgets. Evidence: `Sources/ASAAdapters/SkillPromptLoader.swift`, `Tests/ASAAdaptersTests/AdapterTests.swift`.
11. [UNKNOWN] Release provider behavior is not deterministic without release-environment credentials and network access; release logs must record whether that live gate passed or was blocked.

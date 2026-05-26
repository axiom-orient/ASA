# ASA Architecture

## Package Shape

- [FACT] `Package.swift` declares Swift tools 6.0, macOS 14, Swift language mode 6, public integration products `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, the `ASA` facade library, and the `asa` executable. Evidence: `Package.swift`.
- [FACT] Internal targets remain explicit: `ASACore`, `ASARuntime`, `ASAApplication`, `ASAAdapters`, `ASASoaCLIKit`, and `ASACommand`; provider transport comes from the external `providers-soa` package product `soaKit`. Evidence: `Package.swift`.
- [INFERENCE] The package now follows a facade-plus-integration-kit model: standalone callers import `ASA`, while downstream integrators can compose the explicit Core/Application/Runtime/LocalAdapters products without vendoring source.

## Dependency Direction

- [FACT] `ASA` depends on `ASACore`, `ASARuntime`, `ASAApplication`, and `ASAAdapters`. Evidence: `Package.swift`, `Sources/ASA/ASAClient.swift`.
- [FACT] `ASARuntime` depends only on `ASACore`. Evidence: `Package.swift`.
- [FACT] `ASAApplication` depends only on `ASACore`; it receives journal and effect persistence through `TaskJournalPort` and `TaskEffectPort`. Evidence: `Package.swift`, `Sources/ASAApplication/CoreService.swift`, `Sources/ASACore/Ports.swift`.
- [FACT] `ASAAdapters` depends on `ASACore`, external `soaKit`, and `ASALocalAdapters`. Evidence: `Package.swift`.
- [FACT] `ASACommand` depends on the runtime/application/adapters stack plus `ASASoaCLIKit`. Evidence: `Package.swift`.
- [INFERENCE] The dependency direction is one-way from facade/CLI toward Core and edge implementations; Core and Application do not import persistence, adapter, provider, or command implementation targets.

## Boundaries

- [FACT] `ASACore` owns value state, reducer transitions, action parsing, verification rules, and port protocols. Evidence: `Sources/ASACore/TaskTypes.swift`, `Sources/ASACore/TaskReducer.swift`, `Sources/ASACore/Ports.swift`, `Sources/ASACore/Verification.swift`.
- [FACT] `ASARuntime` owns JSONL journal persistence, JSON effect persistence, and clock implementations. Evidence: `Sources/ASARuntime/JournalStore.swift`, `Sources/ASARuntime/EffectStore.swift`, `Sources/ASARuntime/RuntimeClock.swift`.
- [FACT] `ASAApplication` owns planning, command interpretation, service orchestration, and result rendering. Evidence: `Sources/ASAApplication/PlanningPolicy.swift`, `Sources/ASAApplication/CommandInterpreter.swift`, `Sources/ASAApplication/CoreService.swift`, `Sources/ASAApplication/CoreResultRenderer.swift`.
- [FACT] `ASAAdapters` owns filesystem, evidence, web, provider, skill, and hook adapters. Evidence: `Sources/ASAAdapters/LocalFilePort.swift`, `Sources/ASAAdapters/LocalEvidencePort.swift`, `Sources/ASAAdapters/HTTPWebPort.swift`, `Sources/ASAAdapters/ASASoaModelPort.swift`, `Sources/ASAAdapters/SkillPromptLoader.swift`, `Sources/ASAAdapters/PluginHookAdapters.swift`.
- [FACT] `ASACommand` owns executable routing, argument parsing, runtime assembly, and output dispatch. Evidence: `Sources/ASACommand/ASACommandMain.swift`, `Sources/ASACommand/CommandRoute.swift`, `Sources/ASACommand/RunArgumentParser.swift`, `Sources/ASACommand/RunOptions+Runtime.swift`.

## Entrypoints

- [FACT] Public library entrypoint: `ASAClient` in `Sources/ASA/ASAClient.swift`.
- [FACT] CLI entrypoint: `ASACommand` in `Sources/ASACommand/ASACommandMain.swift`.
- [FACT] Provider subcommands delegate to `ASASoaCLIKit.CLIApplication`. Evidence: `Sources/ASACommand/ASACommandMain.swift`, `Sources/ASASoaCLIKit/CLIApplication.swift`.

## Rulebook Status

- [FACT] Shared mutable runtime state is actor-owned in `CoreService`, `JSONLTaskJournalStore`, `JSONTaskEffectStore`, `LocalFilePort`, and upstream `soaKit.SoaClient`. Evidence: `Sources/ASAApplication/CoreService.swift`, `Sources/ASARuntime/JournalStore.swift`, `Sources/ASARuntime/EffectStore.swift`, `Sources/ASAAdapters/ASASoaModelPort.swift`, `Package.swift`.
- [FACT] The CLI entrypoint uses I/O and process exit behavior; this is outside Core. Evidence: `Sources/ASACommand/ASACommandMain.swift`.
- [UNKNOWN] The package does not yet prove every possible CLI/live provider combination in checked-in logs; live provider gates remain environment-dependent.

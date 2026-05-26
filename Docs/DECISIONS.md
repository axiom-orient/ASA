# ASA Decisions

## Facade Plus Integration Product Surface

- [FACT] Before renewal, `Package.swift` vended library products named directly after implementation targets: `ASACore`, `ASARuntime`, `ASAApplication`, and `ASAAdapters`.
- [FACT] The current manifest vends public integration products `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, the `ASA` facade library, and the `asa` executable. Evidence: `Package.swift`.
- [INFERENCE] This is a package-surface cleanup that keeps standalone use simple through `ASA` while preserving explicit downstream composition points.
- [INFERENCE] Internal target separation is still useful for compile-time layering, tests, and architecture guards.

## Public Facade

- [FACT] `ASAClient` is the public facade for programmatic use. Evidence: `Sources/ASA/ASAClient.swift`.
- [FACT] `ASAClient` exposes nested `Configuration`, `Provider`, and `Result` types. Evidence: `Sources/ASA/ASAClient.swift`.
- [INFERENCE] The facade keeps standalone package usage clear at the call site; integration products are intentionally separate for consumers that need lower-level composition.

## CLI Split

- [FACT] The executable entrypoint is now `Sources/ASACommand/ASACommandMain.swift`. Evidence: `Sources/ASACommand/ASACommandMain.swift`.
- [FACT] Routing, global provider parsing, run option parsing, runtime assembly, usage rendering, and CLI helpers are split into focused files under `Sources/ASACommand/`. Evidence: `Sources/ASACommand/CommandRoute.swift`, `Sources/ASACommand/GlobalProviderArgumentParser.swift`, `Sources/ASACommand/RunArgumentParser.swift`, `Sources/ASACommand/RunOptions+Runtime.swift`, `Sources/ASACommand/UsageRenderer.swift`, `Sources/ASACommand/CLIArgumentHelpers.swift`.
- [INFERENCE] `@main` was moved out of `main.swift` because SwiftPM rejected the multi-file executable target with `@main` in a file named `main.swift`.

## Docs Cleanup

- [FACT] Historical phase and renewal report documents were removed from `Docs/`.
- [FACT] The retained docs are current operator docs, brownfield analysis, release runbook, and parity references that tests still require. Evidence: `Docs/README.md`, `Tests/ASACommandTests/RepositoryGuardTests.swift`.
- [INFERENCE] The docs surface is now smaller and navigable from one canonical index.

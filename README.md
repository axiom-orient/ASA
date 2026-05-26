# ASA

ASA is a Swift package and CLI for running local agent tasks through a durable, replayable state machine with explicit I/O boundaries.

## Requirements

- Swift 6 toolchain
- macOS 14 or newer for the CLI and local adapters
- iOS 13 or newer for package products that do not depend on unavailable local shell/process behavior

## Products

- `ASA`: public facade for standalone clients.
- `ASACoreKit`: value core, task state, reducer, ports, and verification.
- `ASAApplicationKit`: CoreService orchestration and command interpretation.
- `ASARuntimeKit`: journal and effect persistence.
- `ASALocalAdapters`: local file, evidence, deterministic, and disabled-web adapters.
- `asa`: executable CLI.

## Run

```bash
swift run asa --help
swift run asa --provider deterministic provider-status
swift run asa --provider deterministic run \
  --run-id demo \
  --root . \
  --journal-root /tmp/asa-demo/journals \
  --effect-root /tmp/asa-demo/effects \
  --text "Reply with exactly OK"
```

## Verify

```bash
swift package dump-package
swift build --build-path /tmp/asa-verification-build --jobs 1 --disable-index-store
swift test --build-path /tmp/asa-verification-build --jobs 1
```

CLI smoke from the verified build:

```bash
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic provider-status
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic run \
  --run-id release-smoke \
  --root . \
  --journal-root /tmp/asa-release/journals \
  --effect-root /tmp/asa-release/effects \
  --text "Reply with exactly OK"
```

## Provider Mode

The CLI uses [`axiom-orient/providers-soa`](https://github.com/axiom-orient/providers-soa) `soaKit` for ChatGPT/Codex and OpenAI-compatible Responses transports.

```bash
swift run asa auth status
swift run asa models list
swift run asa provider-status
```

Default provider behavior uses Codex ChatGPT credentials from `CODEX_HOME/auth.json` or `~/.codex/auth.json`. When no model is provided, `providers-soa` resolves the current ChatGPT model list and selects the provider-recommended default. `--api-key` switches to OpenAI API transport using an `OPENAI_API_KEY` or `api_key` stored in the resolved auth.json. `--provider deterministic` is the local smoke-test path.

## Safety Defaults

- Core reducer executes no I/O.
- Web is disabled unless `--web` is passed.
- Hooks are disabled unless explicitly enabled.
- Existing file mutation requires a prior fresh read.
- Large file snapshots, evidence, provider prompts, web output, and skill prompt blocks are bounded.

## Docs

- [Docs overview](Docs/README.md)
- [Verification evidence](Verification/README.md)
- [Release runbook](Docs/RELEASE_RUNBOOK.md)

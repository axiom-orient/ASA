# ASA verification

Current verification scope: macOS 14+ package verification for the facade plus integration kit surface, `ASACommand` routing, `ASAApplication` runtime boundary, and provider/client naming.

Generated evidence logs are not retained in this directory. Recreate them from the commands below when release evidence is needed.

## Verified Behaviors

- `Package.swift` manifest parses with public products `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, `ASA`, and `asa`.
- `swift build` completes with a disposable build path.
- `swift test` completes with XCTest and Swift Testing green.
- `asa --help` renders the current subcommand surface, including the ChatGPT backend `--client-version` override.
- `asa --provider deterministic provider-status` works without credentials.
- Deterministic `asa run` works in text and JSON modes.
- Prompt-only skill loading still works through `asa run`.
- Live provider gates use `providers-soa` and the resolved `auth.json`; they are release-environment dependent and must be rerun during the release window.
- GitHub publication readiness also requires this source tree to be inside the intended Git repository with a verified remote.

## Commands

```bash
swift package dump-package
swift build --build-path /tmp/asa-verification-build --jobs 1 --disable-index-store
swift test --build-path /tmp/asa-verification-build --jobs 1
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --help
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic provider-status
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic run --run-id cli-text --root . --journal-root /tmp/asa-verification/journals --effect-root /tmp/asa-verification/effects --text "Reply with exactly OK"
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic run --json --run-id cli-json --root . --journal-root /tmp/asa-verification/json-journals --effect-root /tmp/asa-verification/json-effects --text "Reply with exactly OK"
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic run --run-id cli-skill --root /tmp/asa-verification-skill-root --journal-root /tmp/asa-verification/skill-journals --effect-root /tmp/asa-verification/skill-effects --skill summarize --text "Reply with exactly SKILL_OK"
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa models list
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --auth-path "${ASA_AUTH_PATH:-$HOME/.codex/auth.json}" send "Reply with exactly OK"
git status --short
git remote -v
```

## Optional Evidence Files

If a release requires checked evidence, regenerate logs under `Verification/` from the commands above and keep only current outputs. Stale logs from earlier target names must be deleted instead of carried forward.

# ASA Release Runbook

Release this package only after the current repository evidence and live environment checks both pass.

## Supported Surface

- Product: Swift package with public integration kits, `ASA` library facade, and `asa` CLI
- Platform: macOS 14 or newer
- Swift language mode: Swift 6
- Public runtime surfaces: `ASACoreKit`, `ASARuntimeKit`, `ASAApplicationKit`, `ASALocalAdapters`, `ASA`, `asa`
- Internal implementation targets: `ASACore`, `ASARuntime`, `ASAApplication`, `ASAAdapters`, `ASASoaCLIKit`, `ASACommand`
- Provider package: `axiom-orient/providers-soa` exact `0.2.0`, product `soaKit`
- Network behavior: provider and web calls are release-environment dependent

## Local Required Gates

```bash
swift package dump-package
swift build --build-path /tmp/asa-verification-build --jobs 1 --disable-index-store
swift test --build-path /tmp/asa-verification-build --jobs 1
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --help
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic provider-status
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa --provider deterministic run --run-id release-run --root . --journal-root /tmp/asa-release/journals --effect-root /tmp/asa-release/effects --text "Reply with exactly OK"
```

## GitHub Source Gate

This directory must be inside the Git repository that will be pushed to GitHub before publishing a release. Do not claim a GitHub-ready release from a plain copied source directory.

Required checks:

```bash
git status --short
git remote -v
git branch --show-current
git diff -- Package.swift Package.resolved README.md Docs Verification Sources Tests
```

Pass condition:

- the working tree contains only intentional release changes
- the GitHub remote is the intended destination repository
- `Package.swift` and `Package.resolved` still pin `https://github.com/axiom-orient/providers-soa.git` exact `0.2.0`
- no generated `.build`, `.swiftpm`, credential, auth, or local smoke-output files are staged

If `git status` reports `fatal: not a git repository`, the release is `blocked` for GitHub publication until the verified source is placed in the intended Git repository or the repository metadata is restored.

## Live Provider Gate

```bash
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa models list
/tmp/asa-verification-build/arm64-apple-macosx/debug/asa \
  --auth-path "${ASA_AUTH_PATH:-$HOME/.codex/auth.json}" \
  ${OPENAI_BASE_URL:+--base-url "$OPENAI_BASE_URL"} \
  send "Reply with exactly OK" \
  ${OPENAI_MODEL:+--model "$OPENAI_MODEL"}
```

Pass condition: `models list` exits 0 and includes a supported provider model such as `gpt-5.5`; the send command outputs exactly the expected provider answer and exits 0. When no model is supplied, `providers-soa` resolves the ChatGPT model list and selects the provider default instead of relying on a stale hardcoded fallback.

If the resolved auth.json is missing or is not ready for the selected provider transport, record the auth block instead of claiming a provider pass.

## Live Web Gate

Run an opt-in web fetch smoke in the same network environment that release operators will use. The checked-in evidence uses `https://example.com`.

## Rollout

1. Build and test on a macOS 14+ environment with the commands above.
2. Confirm the GitHub source gate passes in the repository that will be pushed.
3. Produce the release artifact from the verified source only after local and live gates pass or live provider is explicitly marked blocked by missing environment.
4. Start with an operator-only or canary distribution before wider rollout.
5. Confirm the CLI still completes a deterministic task and the intended live-provider smoke after distribution.

## Rollback

Rollback is required if any of these occur after distribution:

- CLI exits non-zero for the deterministic smoke path
- live provider smoke fails with the release configuration
- journal or effect persistence breaks compatibility for existing runs

Rollback procedure:

1. Stop distributing the new artifact.
2. Re-ship the last known-good artifact built from the previous verified source.
3. Re-run the deterministic CLI smoke and the live provider smoke on the rollback artifact.
4. Preserve failing logs, the released source id, and the rollback timestamp for follow-up analysis.

## Monitoring

Minimum operator checks after release:

- non-zero `asa` exit rate
- unexpected `phase: failed` results in smoke runs
- provider HTTP failures or auth failures
- journal file creation and replay still working for new runs

## Evidence To Keep

- `Verification/README.md` as the reproducible command list.
- Current release-window logs only when they were regenerated from the current source.
- live smoke command output captured during the release window

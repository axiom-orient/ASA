# Docs

Canonical documentation for ASA.

## Current Operator Docs

- [ARCHITECTURE.md](ARCHITECTURE.md): target map, dependency direction, public facade, and CLI boundary.
- [INVARIANTS.md](INVARIANTS.md): rules that must stay true across Core, Runtime, Adapters, CLI, and public API.
- [DECISIONS.md](DECISIONS.md): why the package now vends a facade plus integration products and how the CLI split is handled.
- [RENEWAL_REVIEW.md](RENEWAL_REVIEW.md): Swift Package Rulebook review result and cleanup summary.
- [RELEASE_RUNBOOK.md](RELEASE_RUNBOOK.md): local, live provider, GitHub source, rollout, rollback, and monitoring gates for macOS 14+ builds.

## Brownfield And Parity

- [brownfield/full/BROWNFIELD_ANALYSIS.md](brownfield/full/BROWNFIELD_ANALYSIS.md): current repository source of truth.
- [ASA_RGXA_PARITY_MATRIX.md](ASA_RGXA_PARITY_MATRIX.md): remaining RGXA comparison decisions.
- [MINIGO_PARITY_BROWNFIELD_AND_IMPLEMENTATION_PLAN.md](MINIGO_PARITY_BROWNFIELD_AND_IMPLEMENTATION_PLAN.md): retained parity source used by repository guard tests.

## Verification

- Root operator entrypoint: [README.md](../README.md)
- Current verification commands: [Verification/README.md](../Verification/README.md)

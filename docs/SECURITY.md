# Security

This template has **not** been professionally audited. The notes below and the files in
[`audit/`](../audit/) are a first-pass static analysis plus a focused manual review, meant
to be handed to a future auditor and to anyone forking the repo.

## What's in `audit/`

| File | What it is |
|---|---|
| [TRIAGE.md](../audit/TRIAGE.md) | Every Slither and Aderyn finding, with severity, status (fixed / false-positive / informational / leftover), and rationale |
| [THREAT-MODEL.md](../audit/THREAT-MODEL.md) | Actors, trust assumptions, assets, and known limitations |
| [slither-before.txt](../audit/slither-before.txt) | Raw Slither 0.11.6 output **before** the fixes in this pass |
| [slither.txt](../audit/slither.txt) / [slither.json](../audit/slither.json) | Raw Slither output **after** those fixes |
| [aderyn-report.md](../audit/aderyn-report.md) / [aderyn-report.json](../audit/aderyn-report.json) | Raw Aderyn 0.6.8 report on `contracts/src` |

## Re-running the tools

```bash
# from the repo root
bash scripts/analyze.sh          # writes audit/slither.* and audit/aderyn-report.*
bash scripts/analyze.sh --ci     # also fails if slither is missing or still reports High impact
npm run analyze --prefix contracts
```

**Slither.** `pip install slither-analyzer solc-select`, then
`solc-select install 0.8.28 && solc-select use 0.8.28`. This pass used Slither 0.11.6 and
solc-select 1.2.0, compiling with solc 0.8.28. The `timestamp` detector is excluded in
`contracts/slither.config.json` and `scripts/analyze.sh` (timing is in seconds by design;
see TRIAGE.md).

**Aderyn (Cyfrin).** The official installer was retired on 2026-11-13 (the `cyfrinup` /
released-binary path now prints a retirement notice and exits; crates.io versions are
stubs). This pass built [aderyn v0.6.8](https://github.com/Cyfrin/aderyn/releases/tag/aderyn-v0.6.8)
from the retained source tarball (sha256 `2d4afdb52bae30f8488e5d9470a281d284c0b286455b61b474e6c2e7dafe343a`)
with rustc 1.92.0-nightly (the tree's `rust-toolchain.toml` pins `nightly-2025-09-20`;
rustc 1.88+ is required). Put the `aderyn` binary on `PATH` (or at `.tools/aderyn`) before
running the script. No alternative (Solhint / Mythril) was needed because Aderyn built
and ran successfully.

Scope: `contracts/src` only, excluding `vendor/`, `mocks/`, `extras/`, tests and scripts.

## Snapshot of this pass (2026-11-28)

| Tool | Before (by severity) | After (by severity) |
|---|---|---|
| Slither 0.11.6 | High 1, Medium 4, Low 15, Informational 6 (26) | High 0, Medium 0, Low 0, Informational 1 (constructor complexity, left as-is) |
| Aderyn 0.6.8 | High 0, Low 6 (style / centralization / pragma / PUSH0 / literals / shadowing) | High 0, Low 3 (centralization; `BPS = 10_000` style; Config field names matching immutables) |

Real issues that were fixed, false positives, and items that still need a human auditor's
judgment are listed in [audit/TRIAGE.md](../audit/TRIAGE.md) and
[audit/THREAT-MODEL.md](../audit/THREAT-MODEL.md). High-level product limitations also appear
in the [README security section](../README.md#security-notes-and-known-limitations).

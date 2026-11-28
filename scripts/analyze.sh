#!/usr/bin/env bash
# CI-friendly static analysis for contracts/src (excludes vendor, mocks, extras, tests, scripts).
# Writes raw reports under audit/.
#
# Install:
#   pip install slither-analyzer solc-select
#   solc-select install 0.8.28 && solc-select use 0.8.28
#   aderyn: official installer was retired 2026-11-13. Build tag aderyn-v0.6.8 from
#   https://github.com/Cyfrin/aderyn (needs rustc 1.88+; that tree pins a nightly via rust-toolchain.toml).
#
# Usage:
#   bash scripts/analyze.sh          # run both tools; findings are expected and triaged in audit/TRIAGE.md
#   bash scripts/analyze.sh --ci     # also fail if a tool is missing or Slither still reports High impact
#   npm run analyze --prefix contracts
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONTRACTS="$ROOT/contracts"
AUDIT="$ROOT/audit"
mkdir -p "$AUDIT"

CI=0
if [[ "${1:-}" == "--ci" ]]; then
  CI=1
fi

# Optional local toolchains (not shipped in the zip).
if [[ -x "$ROOT/.tools/slither-venv/bin/slither" ]]; then
  export PATH="$ROOT/.tools/slither-venv/bin:$PATH"
fi
if [[ -x /tmp/aderyn-target/release/aderyn ]]; then
  export PATH="/tmp/aderyn-target/release:$PATH"
fi
if [[ -x "$ROOT/.tools/aderyn" ]]; then
  export PATH="$ROOT/.tools:$PATH"
fi
# Foundry's solc / forge should be on PATH for compilation.
if [[ -d "$HOME/.foundry/bin" ]]; then
  export PATH="$HOME/.foundry/bin:$PATH"
fi

missing=0
if ! command -v slither >/dev/null 2>&1; then
  echo "ERROR: slither not found. Install with: pip install slither-analyzer" >&2
  echo "       Also: pip install solc-select && solc-select install 0.8.28 && solc-select use 0.8.28" >&2
  missing=1
fi
if ! command -v aderyn >/dev/null 2>&1; then
  echo "ERROR: aderyn not found on PATH." >&2
  echo "       Official Cyfrin installer was retired 2026-11-13 (crates.io versions are stubs)." >&2
  echo "       Build from source: https://github.com/Cyfrin/aderyn/releases (tag aderyn-v0.6.8), rustc 1.88+." >&2
  missing=1
fi
if [[ "$missing" -ne 0 ]]; then
  exit 127
fi

if command -v solc-select >/dev/null 2>&1; then
  solc-select install 0.8.28 >/dev/null 2>&1 || true
  solc-select use 0.8.28 >/dev/null 2>&1 || true
fi

echo "== slither $(slither --version) =="
set +e
# Exit 255 with findings is normal; only other codes are a crash.
# `timestamp` is excluded project-wide: rounds, claim windows, EIP-712 deadlines and the
# VRF timeout are specified in seconds (see audit/TRIAGE.md). Other detectors stay on.
slither "$CONTRACTS" \
  --filter-paths "vendor|mocks|extras|lib|node_modules|test|script" \
  --exclude-dependencies \
  --exclude timestamp \
  --json "$AUDIT/slither.json" \
  >"$AUDIT/slither.txt" 2>&1
SLITHER_EXIT=$?
set -e
echo "slither wrote $AUDIT/slither.txt and $AUDIT/slither.json (exit $SLITHER_EXIT)"
if grep -q "SlitherException\|Traceback (most recent call last)" "$AUDIT/slither.txt"; then
  echo "ERROR: slither crashed. See $AUDIT/slither.txt" >&2
  exit 1
fi
if [[ ! -s "$AUDIT/slither.json" ]]; then
  echo "ERROR: slither did not write a JSON report" >&2
  exit 1
fi
if [[ "$SLITHER_EXIT" -ne 0 && "$SLITHER_EXIT" -ne 255 ]]; then
  echo "ERROR: slither crashed (exit $SLITHER_EXIT). See $AUDIT/slither.txt" >&2
  exit "$SLITHER_EXIT"
fi

echo "== aderyn $(aderyn --version) =="
aderyn "$CONTRACTS" -s src -x vendor,mocks,extras,test,script,lib -o "$AUDIT/aderyn-report.md"
aderyn "$CONTRACTS" -s src -x vendor,mocks,extras,test,script,lib -o "$AUDIT/aderyn-report.json"
echo "aderyn wrote $AUDIT/aderyn-report.md and $AUDIT/aderyn-report.json"

if [[ "$CI" -eq 1 ]]; then
  python3 - "$AUDIT/slither.json" <<'PY'
import json, sys
from collections import Counter
path = sys.argv[1]
data = json.load(open(path))
dets = (data.get("results") or data).get("detectors") or []
counts = Counter(d.get("impact") for d in dets)
print("Slither remaining findings:", dict(counts), "total", len(dets))
high = [d for d in dets if d.get("impact") == "High"]
if high:
    print("ERROR: --ci fails while High-impact Slither findings remain:", file=sys.stderr)
    for d in high:
        print(f"  - {d.get('check')}", file=sys.stderr)
    sys.exit(2)
PY
fi

echo "Done. Triage lives in audit/TRIAGE.md."

#!/usr/bin/env bash
# VSCForms: full verification.
#
#   1. build the engine
#   2. Roslyn tier  — parse/refuse/surgical-patch invariants
#   3. compile tier — the generated C# builds as a real WinForms project
#   4. canvas       — DOM harness for the webview canvas
#   5. e2e          — canvas -> engine -> file, the real message contract
set -uo pipefail
cd "$(dirname "$0")/.."
FAIL=0
step() { echo; echo "########## $1"; }

step "build engine"
dotnet build engine -v q --nologo 2>&1 | grep -E "error|Build succ|Build FAIL" | sort -u || true
dotnet build engine -v q --nologo >/dev/null 2>&1 || { echo "engine build FAILED"; exit 1; }

step "build extension (typescript)"
(cd extension && npm run --silent compile) && echo "tsc OK" || { echo "tsc FAILED"; FAIL=1; }

step "single-install VSIX regressions"
python3 test/test-vsix.py || FAIL=1

step "roslyn + compile tiers"
./test/verify.sh || FAIL=1

step "differential matrix (permutation matrix over every type x property x dialect)"
./test/verify-differential-matrix.sh || FAIL=1

step "Designer dialects (templated, bare, this-style)"
./test/verify-dialects.sh || FAIL=1

step "control rename (the one operation that leaves the Designer File)"
./test/verify-rename.sh || FAIL=1

step "event wiring & scaffolding (dual-file patch + code-behind)"
./test/verify-events.sh || FAIL=1

step "project generator"
./test/verify-generator.sh || FAIL=1

# The generator is the engine's `new` command, and the shell script that used to own it is
# gone. If this file reappears, two implementations of the csproj edit exist and the CRLF bug
# in docs/adr/0007 is one fix away from coming back.
[ -e scripts/new-project.sh ] && { echo "scripts/new-project.sh is back; the generator lives in the engine"; FAIL=1; }

step "WinForms project and designer command detection"
node test/form-detection.js || FAIL=1

step "canvas harness"
node extension/test/hostHarness.js || FAIL=1

step "end-to-end"
node test/e2e.js || FAIL=1

step "UX metrics verification"
if [ "${VSCFORMS_SKIP_UX:-0}" = "1" ]; then
  echo "  SKIP  VSCFORMS_SKIP_UX=1"
elif [ -f out/ux-snapshots/dom-metrics.json ]; then
  node scripts/verify-ux.js || FAIL=1
else
  echo "  (skipping verify: no snapshot present — run npm run ux:capture to capture)"
fi

# Installed VSIX offline: needs a current platform VSIX and desktop VS Code.
# The wrapper is macOS-only, so this skips cleanly elsewhere; see docs/offline-verification.md.
step "installed VSIX offline (real VS Code)"
if [ "${VSCFORMS_SKIP_INSTALLED_VSIX:-0}" = "1" ]; then
  echo "  SKIP  VSCFORMS_SKIP_INSTALLED_VSIX=1"
elif [ "$(uname -s)" != "Darwin" ]; then
  echo "  SKIP  offline installed-VSIX isolation is macOS-only"
else
  case "$(uname -m)" in
    arm64) VSIX_RID=darwin-arm64 ;;
    x86_64) VSIX_RID=darwin-x64 ;;
    *) VSIX_RID= ;;
  esac
  VSIX="dist/vscforms-${VSIX_RID}.vsix"
  CODE_BIN="${VSCFORMS_VSCODE_BIN:-/Applications/Visual Studio Code.app/Contents/MacOS/Code}"
  if [ -z "$VSIX_RID" ]; then
    echo "  SKIP  unsupported macOS architecture $(uname -m)"
  elif [ ! -f "$VSIX" ]; then
    echo "  SKIP  $VSIX not found — run: node scripts/package-all.js"
  elif [ ! -x "$CODE_BIN" ]; then
    echo "  SKIP  desktop VS Code not found at $CODE_BIN (set VSCFORMS_VSCODE_BIN)"
  else
    node test/run-installed-vsix.js "$VSIX" "$CODE_BIN" || FAIL=1
  fi
fi

# Real VS Code. Needs a display and the bundled engine, so it is opt-out via
# VSCFORMS_SKIP_INTEGRATION=1 and skips cleanly on a headless machine.
step "integration (real VS Code)"
if [ "${VSCFORMS_SKIP_INTEGRATION:-0}" = "1" ]; then
  echo "  SKIP  VSCFORMS_SKIP_INTEGRATION=1"
elif ! ls extension/bin/*/vscforms-engine* >/dev/null 2>&1; then
  echo "  SKIP  no bundled engine — run: node scripts/publish-engine.js"
else
  # Capture the summary line rather than grep-piping: VS Code's own logging interleaves with
  # the suite's output, and grep's exit status says nothing about whether tests passed.
  INT_LOG="test/.integration.log"
  if node test/run-integration.js > "$INT_LOG" 2>&1; then
    grep -E "PASS|FAIL|rivals|integration:" "$INT_LOG"
    rm -f "$INT_LOG"
  else
    grep -E "PASS|FAIL|rivals|integration:" "$INT_LOG"
    # Keep the log. VS Code interleaves its own output with the suite's, and the assertion
    # message alone is often not enough to tell a wrong expectation from a real bug.
    echo "  (integration suite failed; full log at $INT_LOG)"
    FAIL=1
  fi
fi

echo
if [ "$FAIL" -eq 0 ]; then echo "############ ALL GREEN"; else echo "############ FAILURES PRESENT"; fi
exit "$FAIL"

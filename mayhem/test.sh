#!/usr/bin/env bash
#
# mayhem/test.sh — RUN dateutils' own test suite (already built by mayhem/build.sh):
# `make check` in build-tests/ — 893 automake tests (clitosis golden-output CLI
# tests + C unit tests). Asserts real output (known-answer diffs), emits CTRF.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

BT="$SRC/build-tests"
if [ ! -x "$BT/src/dsort" ] || [ ! -f "$BT/test/Makefile" ]; then
  echo "build-tests/ runner missing — mayhem/build.sh should have built it" >&2
  emit_ctrf "automake-check" 0 1
  exit 1
fi

log=/tmp/make-check.log
( cd "$BT" && make check -j"$MAYHEM_JOBS" ) >"$log" 2>&1
rc=$?

# Parse the automake parallel-tests summary:
#   # TOTAL: 893 / # PASS: ... / # SKIP: ... / # XFAIL: ... / # FAIL: ... / # XPASS: ... / # ERROR: ...
num() { grep -h "^# $1:" "$log" | grep -oE '[0-9]+' | awk '{s+=$1} END {print s+0}'; }
pass=$(num PASS); fail=$(num FAIL); skip=$(num SKIP)
xfail=$(num XFAIL); xpass=$(num XPASS); err=$(num ERROR)
pass=${pass:-0}; fail=${fail:-0}; skip=${skip:-0}; xfail=${xfail:-0}; xpass=${xpass:-0}; err=${err:-0}

if [ "$rc" -ne 0 ] && [ "$((fail + err + xpass))" -eq 0 ]; then
  echo "make check failed (rc=$rc) but no summary parsed — tail of log:" >&2
  tail -40 "$log" >&2
  emit_ctrf "automake-check" "$pass" 1 "$skip"
  exit 1
fi

tail -15 "$log"
# xfail counts as pass (expected failure); xpass counts as failure.
emit_ctrf "automake-check" "$((pass + xfail))" "$((fail + err + xpass))" "$skip"

#!/bin/sh
# Regression tests for tests/run.sh to prevent false positives on timeouts, crashes,
# wrong exit codes, missing/empty/invalid result files, and to verify full failure log retention.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d "$ROOT/.runner-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

fails=0
check() {
  desc=$1
  shift
  if "$@"; then
    echo "OK   runner: $desc"
  else
    echo "FAIL runner: $desc"
    fails=$((fails + 1))
  fi
}

# Create mock test binaries and a mock scion executable
TESTS_DIR="$TMP/tests"
FAIL_DIR="$TMP/failed-logs"
mkdir -p "$TESTS_DIR"
touch "$TESTS_DIR/prog_ok" "$TESTS_DIR/prog_42" "$TESTS_DIR/prog_134" "$TESTS_DIR/prog_timeout" \
      "$TESTS_DIR/prog_crash" "$TESTS_DIR/prog_wrong_rc" "$TESTS_DIR/prog_mismatch"

MOCK_SCION="$TMP/mock_scion"
cat > "$MOCK_SCION" << 'EOF'
#!/bin/sh
case "$1" in
  prog_ok)       echo "ALL GOOD"; exit 0 ;;
  prog_42)       echo "ANSWER 42"; exit 42 ;;
  prog_134)      echo "uncaught exception 'NSRangeException'"; exit 134 ;;
  prog_timeout)  echo "PRINTED OK BEFORE HANG"; sleep 10; exit 0 ;;
  prog_crash)    echo "PRINTED OK BEFORE CRASH"; kill -11 $$ ;;
  prog_wrong_rc) echo "uncaught exception 'NSRangeException'"; exit 1 ;;
  prog_mismatch) echo "SOMETHING ELSE"; exit 0 ;;
  *)             echo "UNKNOWN $1"; exit 99 ;;
esac
EOF
chmod +x "$MOCK_SCION"

# 1. Positive suite: explicit exit codes 0, 42, and 134 all pass when matching
CASES_OK="$TMP/cases_ok.txt"
cat > "$CASES_OK" << 'EOF'
ok zero      | ALL GOOD                            | 0   | - | prog_ok
ok exit 42   | ANSWER 42                           | 42  | - | prog_42
ok exit 134  | uncaught exception 'NSRangeException' | 134 | - | prog_134
EOF

out_ok=$(SCION="$MOCK_SCION" SCION_CASES="$CASES_OK" SCION_TESTS_DIR="$TESTS_DIR" \
         SCION_FAIL_LOG_DIR="$FAIL_DIR" SCION_NO_XVFB=1 SCION_TEST_TIMEOUT=5 JOBS=2 \
         sh "$ROOT/tests/run.sh" 2>&1)
rc_ok=$?
check "matching exit codes 0/42/134 pass with rc=0" test "$rc_ok" -eq 0
check "positive suite summary reports 3 passed, 0 failed" sh -c 'printf "%s" "$1" | grep -q "passed: 3, failed: 0, skipped: 0"' _ "$out_ok"

# 2. False-positive guard suite: timeout, signal crash, arbitrary exit code, and output mismatch must all FAIL
CASES_FAIL="$TMP/cases_fail.txt"
cat > "$CASES_FAIL" << 'EOF'
hang after ok      | PRINTED OK BEFORE HANG              | 0   | - | prog_timeout
crash after ok     | PRINTED OK BEFORE CRASH             | 0   | - | prog_crash
wrong exc exit     | uncaught exception 'NSRangeException' | 134 | - | prog_wrong_rc
wrong 42 exit      | ANSWER 42                           | 0   | - | prog_42
output mismatch    | EXPECTED STRING                     | 0   | - | prog_mismatch
EOF

out_fail=$(SCION="$MOCK_SCION" SCION_CASES="$CASES_FAIL" SCION_TESTS_DIR="$TESTS_DIR" \
           SCION_FAIL_LOG_DIR="$FAIL_DIR" SCION_NO_XVFB=1 SCION_TEST_TIMEOUT=2 JOBS=4 \
           sh "$ROOT/tests/run.sh" 2>&1)
rc_fail=$?
check "false-positive guard suite exits non-zero (5 failures)" test "$rc_fail" -eq 5
check "timeout after printing expected output is FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL hang after ok (TIMEOUT"' _ "$out_fail"
check "signal crash after printing expected output is FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL crash after ok (exit "' _ "$out_fail"
check "exception test with arbitrary exit 1 instead of 134 is FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL wrong exc exit (exit 1, expected 134"' _ "$out_fail"
check "exit 42 when expecting 0 is FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL wrong 42 exit (exit 42, expected 0"' _ "$out_fail"
check "output mismatch with exit 0 is FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL output mismatch (output mismatch"' _ "$out_fail"
check "full failure logs are preserved for all 5 failures" sh -c '[ "$(ls -1 "$1"/*.log 2>/dev/null | wc -l)" -eq 5 ]' _ "$FAIL_DIR"
check "saved timeout failure log contains full output" sh -c 'grep -q "PRINTED OK BEFORE HANG" "$1"/*hang_after_ok*.log' _ "$FAIL_DIR"

# 3. Missing, empty, and invalid result files must be counted as FAIL, never SKIP
RES_DIR="$TMP/res_corrupt"
mkdir -p "$RES_DIR"
printf 'missing case' > "$RES_DIR/1.name"
# $RES_DIR/1 intentionally missing
printf 'empty case' > "$RES_DIR/2.name"
: > "$RES_DIR/2"
printf 'invalid case' > "$RES_DIR/3.name"
echo "GARBAGE RESULT" > "$RES_DIR/3"
printf 'valid skip' > "$RES_DIR/4.name"
echo "SKIP" > "$RES_DIR/4"

out_res=$(sh "$ROOT/tests/run.sh" --collect-only "$RES_DIR" 4 2>&1)
rc_res=$?
check "missing/empty/invalid result files fail with rc=3" test "$rc_res" -eq 3
check "missing result file reported as FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL missing case (missing result file)"' _ "$out_res"
check "empty result file reported as FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL empty case (empty result file)"' _ "$out_res"
check "invalid result file reported as FAIL" sh -c 'printf "%s" "$1" | grep -q "FAIL invalid case (invalid result file"' _ "$out_res"
check "only valid SKIP counted as skipped" sh -c 'printf "%s" "$1" | grep -q "passed: 0, failed: 3, skipped: 1"' _ "$out_res"

if [ "$fails" -eq 0 ]; then
  echo "RUNNER TESTS OK"
else
  echo "RUNNER TESTS FAIL ($fails)"
fi
exit "$fails"

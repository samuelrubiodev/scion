#!/bin/sh
# Opt-in stress matrix for the native Linux UI thread (SDL2/X11):
# compares x86_64 vs arm64, sequential vs parallel, JOBS=1 vs JOBS=4,
# and shared Xvfb vs isolated per-process Xvfb servers.
#
# Usage:
#   SCION=bin/scion sh tests/stress_native.sh
#
# Environment:
#   SCION                  Path to native scion binary (default: bin/scion)
#   SCION_TESTS_DIR        Directory with built tests (default: out/tests)
#   SCION_TEST_STRESS      Passed to test binaries (default: 1)
#   SCION_STRESS_TIMEOUT   Per-process timeout in seconds (default: 35)
#   SCION_STRESS_ROUNDS    Iterations per cell (default: 3)
#   SCION_STRESS_STRICT    If 1, exit non-zero when any cell fails/hangs (default: 0)

cd "$(dirname "$0")/.." || exit 1
R=$(pwd)
SCION=${SCION:-$R/bin/scion}
TESTS_DIR=${SCION_TESTS_DIR:-$R/out/tests}
T_LIMIT=${SCION_STRESS_TIMEOUT:-35}
ROUNDS=${SCION_STRESS_ROUNDS:-3}
STRICT=${SCION_STRESS_STRICT:-0}
STRESS_VAL=${SCION_TEST_STRESS:-1}

[ -x "$SCION" ] || { echo "[stress] missing native scion binary: $SCION"; exit 1; }
[ -d "$TESTS_DIR" ] || { echo "[stress] missing tests dir: $TESTS_DIR"; exit 1; }

if [ -e "$TESTS_DIR/window_teardown_x86_64" ] && [ -e "$TESTS_DIR/window_teardown_arm64" ]; then
  BIN_X64="window_teardown_x86_64"
  BIN_A64="window_teardown_arm64"
  EXPECT_STR="WINDOW TEARDOWN OK"
else
  BIN_X64="autolayout2_x86_64"
  BIN_A64="autolayout2_arm64"
  EXPECT_STR="AUTOLAYOUT OK"
fi

TMP=$(mktemp -d)
XVFB_PIDS=""
cleanup() {
  for p in $XVFB_PIDS; do
    kill "$p" 2>/dev/null || true
  done
  rm -rf "$TMP"
}
trap cleanup EXIT

start_xvfb() {
  disp=$1
  if ! pgrep -f "Xvfb :$disp" >/dev/null 2>&1; then
    Xvfb ":$disp" -screen 0 1280x1024x24 -nolisten tcp >/dev/null 2>&1 &
    XVFB_PIDS="$XVFB_PIDS $!"
    sleep 1
  fi
}

# Run one scion process with watchdog; on timeout capture /proc/<pid>/task/*/wchan + output tail.
run_one() {
  ro_label=$1 ro_disp=$2 ro_bin=$3 ro_log=$4
  ro_t0=$(date +%s)
  (
    cd "$TESTS_DIR" || exit 1
    exec env DISPLAY=":$ro_disp" SCION_TEST_STRESS="$STRESS_VAL" "$SCION" "$ro_bin" >"$ro_log" 2>&1
  ) &
  ro_pid=$!
  ro_waited=0
  ro_hung=0
  while kill -0 "$ro_pid" 2>/dev/null; do
    if [ "$ro_waited" -ge "$T_LIMIT" ]; then
      ro_hung=1
      echo "[stress] HANG $ro_label after ${T_LIMIT}s (pid=$ro_pid, DISPLAY=:$ro_disp)"
      for tdir in /proc/"$ro_pid"/task/*; do
        [ -d "$tdir" ] || continue
        tid=$(basename "$tdir")
        tcomm=$(cat "$tdir/comm" 2>/dev/null || echo "?")
        twchan=$(cat "$tdir/wchan" 2>/dev/null || echo "?")
        tstate=$(awk '/^State:/ {print $2, $3}' "$tdir/status" 2>/dev/null || echo "?")
        echo "  thread tid=$tid comm=$tcomm state=$tstate wchan=$twchan"
      done
      kill -TERM "$ro_pid" 2>/dev/null || true
      sleep 1
      kill -KILL "$ro_pid" 2>/dev/null || true
      break
    fi
    sleep 1
    ro_waited=$((ro_waited + 1))
  done
  wait "$ro_pid" 2>/dev/null
  ro_rc=$?
  ro_dt=$(($(date +%s) - ro_t0))
  if [ "$ro_hung" = "1" ]; then
    echo "  last 12 lines of $ro_label:"
    tail -n 12 "$ro_log" 2>/dev/null | sed 's/^/    /'
    return 124
  fi
  if [ "$ro_rc" -ne 0 ] || ! grep -q "$EXPECT_STR" "$ro_log" 2>/dev/null; then
    echo "[stress] FAIL $ro_label rc=$ro_rc (${ro_dt}s)"
    tail -n 12 "$ro_log" 2>/dev/null | sed 's/^/    /'
    return 1
  fi
  echo "[stress] OK   $ro_label (${ro_dt}s)"
  return 0
}

echo "=== Linux Native Stress Matrix (target=$BIN_X64/$BIN_A64, SCION_TEST_STRESS=$STRESS_VAL, timeout=${T_LIMIT}s, rounds=${ROUNDS}) ==="
start_xvfb 88
FAILS=0

# Cell 1: Sequential x86_64 on shared Xvfb :88
r=1
while [ "$r" -le "$ROUNDS" ]; do
  run_one "seq-x86_64-shared-r$r" 88 "$BIN_X64" "$TMP/seq-x64-$r.log" || FAILS=$((FAILS + 1))
  r=$((r + 1))
done

# Cell 2: Sequential arm64 on shared Xvfb :88
r=1
while [ "$r" -le "$ROUNDS" ]; do
  run_one "seq-arm64-shared-r$r" 88 "$BIN_A64" "$TMP/seq-a64-$r.log" || FAILS=$((FAILS + 1))
  r=$((r + 1))
done

# Cell 3: Parallel 4 workers (2x x86_64 + 2x arm64) on SHARED Xvfb :88
r=1
while [ "$r" -le "$ROUNDS" ]; do
  c3_t0=$(date +%s)
  pids=""
  for idx in 1 2 3 4; do
    if [ $((idx % 2)) -eq 1 ]; then bin="$BIN_X64"; arch="x86_64"; else bin="$BIN_A64"; arch="arm64"; fi
    (run_one "par4-shared-r${r}-w${idx}-${arch}" 88 "$bin" "$TMP/par4-shared-${r}-${idx}.log") &
    pids="$pids $!"
  done
  for p in $pids; do wait "$p" || FAILS=$((FAILS + 1)); done
  echo "[stress] cell par4-shared-r$r total=$(($(date +%s) - c3_t0))s"
  r=$((r + 1))
done

# Cell 4: Parallel 4 workers (2x x86_64 + 2x arm64) on ISOLATED Xvfb :91..:94
start_xvfb 91
start_xvfb 92
start_xvfb 93
start_xvfb 94
r=1
while [ "$r" -le "$ROUNDS" ]; do
  c4_t0=$(date +%s)
  pids=""
  for idx in 1 2 3 4; do
    disp=$((90 + idx))
    if [ $((idx % 2)) -eq 1 ]; then bin="$BIN_X64"; arch="x86_64"; else bin="$BIN_A64"; arch="arm64"; fi
    (run_one "par4-isolated-r${r}-w${idx}-${arch}" "$disp" "$bin" "$TMP/par4-iso-${r}-${idx}.log") &
    pids="$pids $!"
  done
  for p in $pids; do wait "$p" || FAILS=$((FAILS + 1)); done
  echo "[stress] cell par4-isolated-r$r total=$(($(date +%s) - c4_t0))s"
  r=$((r + 1))
done

# Cell 5 & 6: run.sh UI subset with SCION_TEST_STRESS=1, JOBS=1 vs JOBS=4
SUB_CASES="$TMP/ui-cases.txt"
grep -E '^(AppKit|2D drawing|Auto Layout|Window teardown|NSTableView|NSStatusItem)' "$R/tests/cases.txt" >"$SUB_CASES"

echo "[stress] --- run.sh UI subset: SCION_TEST_STRESS=$STRESS_VAL JOBS=1 ---"
c5_t0=$(date +%s)
if DISPLAY=:88 SCION="$SCION" SCION_TEST_STRESS="$STRESS_VAL" SCION_TEST_TIMEOUT="$T_LIMIT" SCION_CASES="$SUB_CASES" SCION_NO_XVFB=1 JOBS=1 sh "$R/tests/run.sh"; then
  echo "[stress] OK   suite-jobs1 ($(($(date +%s) - c5_t0))s)"
else
  echo "[stress] FAIL suite-jobs1 ($(($(date +%s) - c5_t0))s)"
  FAILS=$((FAILS + 1))
fi

echo "[stress] --- run.sh UI subset: SCION_TEST_STRESS=$STRESS_VAL JOBS=4 ---"
c6_t0=$(date +%s)
if DISPLAY=:88 SCION="$SCION" SCION_TEST_STRESS="$STRESS_VAL" SCION_TEST_TIMEOUT="$T_LIMIT" SCION_CASES="$SUB_CASES" SCION_NO_XVFB=1 JOBS=4 sh "$R/tests/run.sh"; then
  echo "[stress] OK   suite-jobs4 ($(($(date +%s) - c6_t0))s)"
else
  echo "[stress] FAIL suite-jobs4 ($(($(date +%s) - c6_t0))s)"
  FAILS=$((FAILS + 1))
fi

echo "=== Linux Native Stress Matrix done (failures=$FAILS) ==="
if [ "$STRICT" = "1" ] && [ "$FAILS" -ne 0 ]; then
  exit 1
fi
exit 0

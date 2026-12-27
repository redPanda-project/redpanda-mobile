#!/usr/bin/env bash
# Offline tests for the host gate of the emulator duo harness
# (tool/emu_duo_e2e/host_gate.sh, sourced by run.sh): both guests must reach the
# host before the app is launched. `adb` is a fake on PATH whose behaviour is
# set per serial, so no emulator and no network is needed. Not covered: a real
# guest, its `nc` and its Wi-Fi.
#
# Requires bash 4+ and coreutils `timeout`, like the harness itself.
#
# Usage: tool/test_emu_duo_host_gate.sh   (exit 0 and last line
#        "emu_duo_host_gate tests: N passed" on success)
set -euo pipefail

command -v timeout >/dev/null 2>&1 \
  || { echo "test_emu_duo_host_gate: 'timeout' (coreutils) not found" >&2; exit 1; }

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUT="$SCRIPT_DIR/emu_duo_e2e/host_gate.sh"
RUN="$SCRIPT_DIR/emu_duo_e2e/run.sh"
[ -f "$SUT" ] || { echo "missing $SUT" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
PASSED=0
FAILED=0

# Modes (file $FAKE_DIR/<serial>.mode): ok | slow (reachable after 3 s) |
# slow_nc (every probe takes 2 s and fails) | after_wifi | flaky (after_wifi,
# but the second connect fails) | never (and `svc wifi disable` hangs) |
# silent | hang | hang_ignoring_term. Only an nc or wget command for the right
# host and port can connect. Every call is appended to $FAKE_DIR/calls.
cat >"$TMP/bin/adb" <<'ADB'
#!/usr/bin/env bash
serial="$2"
shift 3
echo "$serial $*" >>"$FAKE_DIR/calls"
# The real `adb shell` reads stdin; the gate must not hand it the caller's.
if read -r _; then echo "$serial read stdin" >>"$FAKE_DIR/calls"; fi
mode="$(cat "$FAKE_DIR/$serial.mode")"
case "$mode" in
  silent) exit 1 ;;
  # exec: like the real adb client, one process.
  hang) exec sleep 600 ;;
  hang_ignoring_term) trap '' TERM; exec sleep 600 ;;
esac
probe='^(toybox )?(nc -w 2 10\.0\.2\.2 8123 |wget .* http://10\.0\.2\.2:8123/)'
connects() {
  case "$mode" in
    ok) true ;;
    slow) (( $(date +%s) - $(cat "$FAKE_DIR/start") >= 3 )) ;;
    slow_nc) sleep 2; false ;;
    after_wifi) [[ -f "$FAKE_DIR/$serial.wifi" ]] ;;
    flaky)
      [[ -f "$FAKE_DIR/$serial.wifi" ]] || return 1
      echo >>"$FAKE_DIR/$serial.tries"
      # The second round after the switch fails with all three commands.
      local n
      n="$(wc -l <"$FAKE_DIR/$serial.tries")"
      (( n < 2 || n > 4 )) ;;
    *) false ;;
  esac
}
case "$*" in
  "svc wifi disable") [[ "$mode" != never ]] || exec sleep 600 ;;
  "svc wifi enable") touch "$FAKE_DIR/$serial.wifi" ;;
  *"echo rc="*)
    if [[ "$*" =~ $probe ]] && connects; then
      printf 'rc=0\r\n'
    else
      printf 'rc=1\r\n'
    fi
    ;;
esac
ADB
chmod +x "$TMP/bin/adb"

# run_gate <alice mode> <bob mode> <budget sec> [grace sec] -> sets OUT, RC, ELAPSED, CALLS
run_gate() {
  export FAKE_DIR="$TMP/case"
  rm -rf "$FAKE_DIR"
  mkdir -p "$FAKE_DIR"
  : >"$FAKE_DIR/calls"
  date +%s >"$FAKE_DIR/start"
  echo "$1" >"$FAKE_DIR/emulator-5554.mode"
  echo "$2" >"$FAKE_DIR/emulator-5556.mode"
  local start=$SECONDS
  RC=0
  # Same shell options as run.sh; the outer timeout keeps a broken gate from
  # hanging the test.
  # shellcheck disable=SC2016 # expanded by the inner shell
  OUT="$(PATH="$TMP/bin:$PATH" RP_HOST_GATE_SEC="$3" \
    RP_HOST_GATE_GRACE_SEC="${4:-}" SUT="$SUT" timeout -k 1 40 bash -c '
    set -euo pipefail
    log() { echo "$*"; }
    die() { echo "ERROR: $*" >&2; exit 1; }
    PROBE_HOST=10.0.2.2
    COORD_PORT=8123
    SERIAL_ALICE=emulator-5554
    SERIAL_BOB=emulator-5556
    source "$SUT"
    require_host_reachable
    echo LAUNCH' 2>&1 <<<"from the terminal")" || RC=$?
  ELAPSED=$(( SECONDS - start ))
  CALLS="$(cat "$FAKE_DIR/calls")"
}

check() { # description command...
  local what="$1"
  shift
  if "$@"; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    printf 'FAIL: %s (rc=%s, %ss)\n%s\n' "$what" "$RC" "$ELAPSED" "$OUT" >&2
  fi
}

has() { [[ "$1" == *"$2"* ]]; }
lacks() { [[ "$1" != *"$2"* ]]; }
count() { grep -c "^$1\$" "$FAKE_DIR/calls" || true; }

# --- both guests reach the host ---------------------------------------------
run_gate ok ok 20
check "both ok: passes" test "$RC" -eq 0
check "both ok: alice logged" has "$OUT" "rp_alice (emulator-5554) reaches 10.0.2.2:8123"
check "both ok: bob logged" has "$OUT" "rp_bob (emulator-5556) reaches 10.0.2.2:8123"
check "both ok: alice probed by TCP" has "$CALLS" "emulator-5554 nc -w 2 10.0.2.2 8123"
check "both ok: bob probed by TCP" has "$CALLS" "emulator-5556 nc -w 2 10.0.2.2 8123"
check "both ok: Wi-Fi untouched" lacks "$CALLS" "svc wifi"
check "both ok: adb gets no stdin" lacks "$CALLS" "read stdin"

# --- a slow network comes up within the default grace period -----------------
run_gate ok slow 30
check "slow: passes" test "$RC" -eq 0
check "slow: Wi-Fi untouched" lacks "$CALLS" "svc wifi"

# --- guests that reach the host only after their Wi-Fi was switched ----------
# For bob one success is not enough: the next connect fails.
run_gate after_wifi flaky 30 0
check "late: passes" test "$RC" -eq 0
check "late: Wi-Fi off" has "$CALLS" "emulator-5554 svc wifi disable"
check "late: Wi-Fi on" has "$CALLS" "emulator-5554 svc wifi enable"
check "late: connected three times" \
  test "$(count "emulator-5554 nc .*")" -eq 4
check "late: three in a row after the failure" \
  test "$(count "emulator-5556 nc .*")" -eq 6
check "late: no stdin for svc wifi" lacks "$CALLS" "read stdin"

# --- a guest never reaches the host, or adb fails for it ---------------------
# Also: a hanging `disable` is still followed by `enable`, one switch only, and
# none for the guest whose adb is silent.
run_gate silent never 15 0
check "never: fails" test "$RC" -eq 1
check "never: app not launched" lacks "$OUT" "LAUNCH"
check "never: names both reasons" has "$OUT" \
  "not reachable within 15s from emulator rp_alice (emulator-5554): adb did not answer, emulator rp_bob (emulator-5556): TCP connect fails"
check "never: switched once" test "$(count "emulator-5556 svc wifi disable")" -eq 1
check "never: enabled again" test "$(count "emulator-5556 svc wifi enable")" -eq 1
check "never: silent adb not switched" lacks "$CALLS" "emulator-5554 svc wifi"
check "never: within the budget" test "$ELAPSED" -le 17

expect_abort() { # label budget reason
  check "$1: fails" test "$RC" -eq 1
  check "$1: app not launched" lacks "$OUT" "LAUNCH"
  check "$1: names bob and the reason" has "$OUT" \
    "not reachable within ${2}s from emulator rp_bob (emulator-5556): $3"
  check "$1: does not blame alice" lacks "$OUT" "emulator rp_alice"
  # 1 s clock granularity, 1 s `timeout -k`, 1 s slack for a loaded runner.
  check "$1: within the budget" test "$ELAPSED" -le $(($2 + 3))
}
# A probe that takes its time is not mistaken for a silent adb at the end.
run_gate ok slow_nc 5
expect_abort "slow nc" 5 "TCP connect fails"
run_gate ok hang_ignoring_term 6
expect_abort "adb ignores TERM" 6 "adb did not answer"

# One budget for both guests, not one each.
run_gate hang hang 6
check "both hang: fails" test "$RC" -eq 1
check "both hang: names alice" has "$OUT" "emulator rp_alice (emulator-5554)"
check "both hang: names bob" has "$OUT" "emulator rp_bob (emulator-5556)"
check "both hang: within one budget" test "$ELAPSED" -le 9

# --- run.sh runs the gate before it launches the app -------------------------
OUT="" RC=0 ELAPSED=0
gate_line="$(grep -n '^require_host_reachable$' "$RUN" | cut -d: -f1 || true)"
launch_line="$(grep -n '^log "launching app on both emulators"' "$RUN" | cut -d: -f1 || true)"
check "run.sh calls the gate before the launch" \
  test -n "$gate_line" -a -n "$launch_line" -a "${gate_line:-0}" -lt "${launch_line:-0}"

if [[ $FAILED -gt 0 ]]; then
  echo "emu_duo_host_gate tests: $PASSED passed, $FAILED failed"
  exit 1
fi
echo "emu_duo_host_gate tests: $PASSED passed"

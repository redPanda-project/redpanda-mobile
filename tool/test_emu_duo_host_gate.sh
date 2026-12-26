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

# Modes (file $FAKE_DIR/<serial>.mode): ok | after_wifi | never | silent |
# hang | hang_ignoring_term. Every call is appended to $FAKE_DIR/calls.
cat >"$TMP/bin/adb" <<'ADB'
#!/usr/bin/env bash
serial="$2"
shift 3
echo "$serial $*" >>"$FAKE_DIR/calls"
mode="$(cat "$FAKE_DIR/$serial.mode")"
case "$mode" in
  silent) exit 1 ;;
  # exec: like the real adb client, one process.
  hang) exec sleep 600 ;;
  hang_ignoring_term) trap '' TERM; exec sleep 600 ;;
esac
case "$*" in
  "svc wifi enable") touch "$FAKE_DIR/$serial.wifi" ;;
  *"echo rc="*)
    if [[ "$mode" == ok || ( "$mode" == after_wifi && -f "$FAKE_DIR/$serial.wifi" ) ]]; then
      printf 'rc=0\r\n'
    else
      printf 'rc=1\r\n'
    fi
    ;;
esac
ADB
chmod +x "$TMP/bin/adb"

# run_gate <alice mode> <bob mode> <budget sec> -> sets OUT, RC, ELAPSED, CALLS
run_gate() {
  export FAKE_DIR="$TMP/case"
  rm -rf "$FAKE_DIR"
  mkdir -p "$FAKE_DIR"
  : >"$FAKE_DIR/calls"
  echo "$1" >"$FAKE_DIR/emulator-5554.mode"
  echo "$2" >"$FAKE_DIR/emulator-5556.mode"
  local start=$SECONDS
  RC=0
  # Same shell options as run.sh; the outer timeout keeps a broken gate from
  # hanging the test.
  # shellcheck disable=SC2016 # expanded by the inner shell
  OUT="$(PATH="$TMP/bin:$PATH" RP_HOST_GATE_SEC="$3" SUT="$SUT" timeout -k 1 40 bash -c '
    set -euo pipefail
    log() { echo "$*"; }
    die() { echo "ERROR: $*" >&2; exit 1; }
    PROBE_HOST=10.0.2.2
    COORD_PORT=8123
    SERIAL_ALICE=emulator-5554
    SERIAL_BOB=emulator-5556
    source "$SUT"
    require_host_reachable
    echo LAUNCH' 2>&1)" || RC=$?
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

# --- both guests reach the host ---------------------------------------------
run_gate ok ok 20
check "both ok: passes" test "$RC" -eq 0
check "both ok: alice logged" has "$OUT" "rp_alice (emulator-5554) reaches 10.0.2.2:8123"
check "both ok: bob logged" has "$OUT" "rp_bob (emulator-5556) reaches 10.0.2.2:8123"
check "both ok: Wi-Fi untouched" lacks "$CALLS" "svc wifi"

# --- one guest reaches the host only after its Wi-Fi was switched ------------
for late in 5554 5556; do
  if [[ $late == 5554 ]]; then run_gate after_wifi ok 20; other=5556; else run_gate ok after_wifi 20; other=5554; fi
  check "late $late: passes" test "$RC" -eq 0
  check "late $late: its Wi-Fi off" has "$CALLS" "emulator-$late svc wifi disable"
  check "late $late: its Wi-Fi on" has "$CALLS" "emulator-$late svc wifi enable"
  check "late $late: other Wi-Fi untouched" lacks "$CALLS" "emulator-$other svc wifi"
  check "late $late: logged as reachable" has "$OUT" "(emulator-$late) reaches"
done

# --- a guest never reaches the host, or adb fails for it ---------------------
expect_abort() { # label budget reason
  check "$1: fails" test "$RC" -eq 1
  check "$1: app not launched" lacks "$OUT" "LAUNCH"
  check "$1: names bob and the reason" has "$OUT" \
    "not reachable within ${2}s from emulator rp_bob (emulator-5556): $3"
  check "$1: does not blame alice" lacks "$OUT" "emulator rp_alice"
  # 1 s clock granularity, 1 s `timeout -k`, 1 s slack for a loaded runner.
  check "$1: within the budget" test "$ELAPSED" -le $(($2 + 3))
}
run_gate ok never 4
expect_abort "never" 4 "TCP connect fails"
run_gate ok silent 4
expect_abort "adb silent" 4 "adb did not answer"
run_gate ok hang 4
expect_abort "adb hangs" 4 "adb did not answer"
run_gate ok hang_ignoring_term 4
expect_abort "adb ignores TERM" 4 "adb did not answer"

# The Wi-Fi is switched again while the guest stays cut off.
export RP_HOST_GATE_RETOGGLE_SEC=2
run_gate ok never 7
unset RP_HOST_GATE_RETOGGLE_SEC
check "retoggle: fails" test "$RC" -eq 1
check "retoggle: switched more than once" \
  test "$(grep -c '^emulator-5556 svc wifi disable$' "$FAKE_DIR/calls")" -ge 2

# One budget for both guests, not one each.
run_gate hang hang 4
check "both hang: fails" test "$RC" -eq 1
check "both hang: names alice" has "$OUT" "emulator rp_alice (emulator-5554)"
check "both hang: names bob" has "$OUT" "emulator rp_bob (emulator-5556)"
check "both hang: within one budget" test "$ELAPSED" -le 7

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

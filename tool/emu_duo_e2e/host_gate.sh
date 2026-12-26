# shellcheck shell=bash
# Guest -> host reachability: the probe S4 uses and the gate in front of the app
# launch. Sourced by run.sh and by tool/test_emu_duo_host_gate.sh. The caller
# provides log(), die(), PROBE_HOST, COORD_PORT, SERIAL_ALICE and SERIAL_BOB.

# probe_cmd [serial] [timeout_sec] -> 0 when the host is reachable from that
# guest (default: Bob's).
run_probe() {
  local out limit=(10)
  # -k for callers with a wall-clock budget: an adb that ignores TERM must not
  # outlive it.
  [[ -n "${3:-}" ]] && limit=(-k 1 "$3")
  # `|| out=""` so this is a predicate in every context, not just inside an
  # `if`/`&&`/`||` (which is where `set -e` happens to be suppressed today):
  # with `pipefail` on, an adb hiccup would otherwise take the assignment's
  # exit status and, from a bare call site, the whole harness with it. An adb
  # failure reads as "not reachable", which is NOT safe on its own (TD124): it
  # would count as a quiet check in the settling window and hide a breach in
  # the silence. So every call also reports whether adb delivered an answer
  # (PROBE_ADB_FAILED); the settling loop does not count an adb failure as
  # quiet, and the silence loop fails the run if adb went blind for too long.
  # `timeout 10`: the probe runs in wall-clock-bounded loops (30 attempts
  # before the cut, ~28 across the silence, 30 after the restore), and those
  # bounds only hold if a single call cannot hang. A wedged `adb shell` would
  # otherwise stall the loop until the workflow's 90-minute job timeout kills
  # the run — trading a named S4 diagnosis for an opaque CI timeout with no
  # artifacts. Measured cost of one call on the runner: ~0.3 s (27 checks in
  # the 92.9 s silence of run 33775793655), so 10 s is pure headroom.
  out="$(timeout "${limit[@]}" adb -s "${2:-$SERIAL_BOB}" shell "$1 >/dev/null 2>&1; echo rc=\$?" 2>/dev/null | tr -d '\r')" || out=""
  if [[ "$out" =~ ^rc=[0-9]+$ ]]; then PROBE_ADB_FAILED=0; else PROBE_ADB_FAILED=1; fi
  [[ "$out" == "rc=0" ]]
}

# Both guests must open a TCP connection to the coord server before the app is
# launched. A guest that cannot gets its Wi-Fi switched off and on (again after
# HOST_GATE_RETOGGLE_SEC without success). One wall-clock budget covers both
# guests and every adb call; when it is used up the run dies naming the guest.
HOST_GATE_RETOGGLE_SEC="${RP_HOST_GATE_RETOGGLE_SEC:-15}"

# deadline -> seconds one adb call may still take (at most 10), 1 when none left
host_gate_slice() {
  local left=$(( $1 - SECONDS ))
  [[ $left -gt 0 ]] || return 1
  echo $(( left < 10 ? left : 10 ))
}

# serial deadline -> 0 when one of the TCP probes connects. `ip route get` is
# not among them: a route does not show that the host answers.
host_gate_probe() {
  local c t
  for c in "nc -w 2 $PROBE_HOST $COORD_PORT </dev/null" \
           "toybox nc -w 2 $PROBE_HOST $COORD_PORT </dev/null" \
           "toybox wget -T 2 -O /dev/null http://$PROBE_HOST:$COORD_PORT/kv/scenarios"; do
    t="$(host_gate_slice "$2")" || return 1
    run_probe "$c" "$1" "$t" && return 0
    [[ $PROBE_ADB_FAILED -eq 0 ]] || return 1
  done
  return 1
}

host_gate_wifi() { # serial deadline
  local state t
  for state in disable enable; do
    t="$(host_gate_slice "$2")" || return 0
    timeout -k 1 "$t" adb -s "$1" shell svc wifi "$state" >/dev/null 2>&1 || true
  done
}

require_host_reachable() {
  local budget="${RP_HOST_GATE_SEC:-60}"
  [[ "$budget" =~ ^[1-9][0-9]*$ ]] || die "RP_HOST_GATE_SEC must be a number of seconds (got '$budget')"
  local deadline=$(( SECONDS + budget ))
  local -A name=(["$SERIAL_ALICE"]=rp_alice ["$SERIAL_BOB"]=rp_bob)
  local -A why=() toggled=()
  local pending=("$SERIAL_ALICE" "$SERIAL_BOB") still serial failed=""
  while :; do
    still=()
    for serial in "${pending[@]}"; do
      if [[ $SECONDS -ge $deadline ]]; then
        still+=("$serial")
      elif host_gate_probe "$serial" "$deadline"; then
        log "host gate: ${name[$serial]} ($serial) reaches $PROBE_HOST:$COORD_PORT"
      else
        still+=("$serial")
        if [[ $PROBE_ADB_FAILED -eq 1 ]]; then
          why[$serial]="adb did not answer"
        else
          why[$serial]="TCP connect fails"
        fi
      fi
    done
    [[ ${#still[@]} -gt 0 ]] || return 0
    pending=("${still[@]}")
    [[ $SECONDS -lt $deadline ]] || break
    for serial in "${pending[@]}"; do
      if [[ -z "${toggled[$serial]:-}" ]] \
         || (( SECONDS - toggled[$serial] >= HOST_GATE_RETOGGLE_SEC )); then
        log "host gate: ${name[$serial]} ($serial) does not reach the host (${why[$serial]:-not checked}) — switching its Wi-Fi off and on"
        host_gate_wifi "$serial" "$deadline"
        toggled[$serial]=$SECONDS
      fi
    done
    sleep 1
  done
  for serial in "${pending[@]}"; do
    failed+="${failed:+, }emulator ${name[$serial]} ($serial): ${why[$serial]:-not checked}"
  done
  die "host $PROBE_HOST:$COORD_PORT not reachable within ${budget}s from $failed"
}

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
  # artifacts. `</dev/null`: `timeout` puts adb into a background process group,
  # where `adb shell` reading a terminal gets stopped. Measured cost of one call on the runner: ~0.3 s (27 checks in
  # the 92.9 s silence of run 33775793655), so 10 s is pure headroom.
  out="$(timeout "${limit[@]}" adb -s "${2:-$SERIAL_BOB}" shell "$1 >/dev/null 2>&1; echo rc=\$?" </dev/null 2>/dev/null | tr -d '\r')" || out=""
  if [[ "$out" =~ ^rc=[0-9]+$ ]]; then PROBE_ADB_FAILED=0; else PROBE_ADB_FAILED=1; fi
  [[ "$out" == "rc=0" ]]
}

# Both guests must open a TCP connection to the coord server before the app is
# launched. For the first HOST_GATE_GRACE_SEC the gate only probes; a guest that
# still cannot connect then gets its Wi-Fi switched off and on, once, and has to
# connect three times in a row. One wall-clock budget covers both guests; when
# it is used up the run dies naming the guest.
HOST_GATE_CALL_SEC=4 # one probe call; none starts with less time left
HOST_GATE_WIFI_SEC=5 # one `svc wifi` call

# serial deadline -> 0 when one of the TCP probes connects. `ip route get` is
# not among them: a route does not show that the host answers.
host_gate_probe() {
  local c
  for c in "nc -w 2 $PROBE_HOST $COORD_PORT </dev/null" \
           "toybox nc -w 2 $PROBE_HOST $COORD_PORT </dev/null" \
           "toybox wget -T 2 -O /dev/null http://$PROBE_HOST:$COORD_PORT/kv/scenarios"; do
    (( $2 - SECONDS >= HOST_GATE_CALL_SEC )) || return 1
    run_probe "$c" "$1" "$HOST_GATE_CALL_SEC" && return 0
    [[ $PROBE_ADB_FAILED -eq 0 ]] || return 1
  done
  return 1
}

# `enable` is sent whatever happened to `disable`: the AVDs are reused.
host_gate_wifi() { # serial
  local state
  for state in disable enable; do
    timeout -k 1 "$HOST_GATE_WIFI_SEC" adb -s "$1" shell svc wifi "$state" </dev/null >/dev/null 2>&1 || true
  done
}

require_host_reachable() {
  local budget="${RP_HOST_GATE_SEC:-60}" grace="${RP_HOST_GATE_GRACE_SEC:-20}"
  [[ "$budget" =~ ^[1-9][0-9]*$ ]] || die "RP_HOST_GATE_SEC must be a number of seconds (got '$budget')"
  [[ "$grace" =~ ^(0|[1-9][0-9]*)$ ]] || die "RP_HOST_GATE_GRACE_SEC must be a number of seconds (got '$grace')"
  local start=$SECONDS
  local deadline=$(( start + budget ))
  local -A name=(["$SERIAL_ALICE"]=rp_alice ["$SERIAL_BOB"]=rp_bob)
  local -A why=() toggled=() streak=()
  local pending=("$SERIAL_ALICE" "$SERIAL_BOB") still serial failed=""
  while :; do
    still=()
    for serial in "${pending[@]}"; do
      if (( deadline - SECONDS < HOST_GATE_CALL_SEC )); then
        still+=("$serial") # keeps the reason of its last probe
      elif host_gate_probe "$serial" "$deadline"; then
        streak[$serial]=$(( ${streak[$serial]:-0} + 1 ))
        if [[ -z "${toggled[$serial]:-}" ]] || (( streak[$serial] >= 3 )); then
          log "host gate: ${name[$serial]} ($serial) reaches $PROBE_HOST:$COORD_PORT"
        else
          still+=("$serial")
          why[$serial]="TCP connect not yet stable after the Wi-Fi switch"
        fi
      else
        still+=("$serial")
        streak[$serial]=0
        if [[ $PROBE_ADB_FAILED -eq 1 ]]; then
          why[$serial]="adb did not answer"
        else
          why[$serial]="TCP connect fails"
        fi
      fi
    done
    [[ ${#still[@]} -gt 0 ]] || return 0
    pending=("${still[@]}")
    for serial in "${pending[@]}"; do
      # Not for a silent adb, and only while a probe still fits afterwards.
      if [[ -z "${toggled[$serial]:-}" && "${why[$serial]:-}" == "TCP connect fails" ]] \
         && (( SECONDS - start >= grace
               && deadline - SECONDS >= 2 * HOST_GATE_WIFI_SEC + HOST_GATE_CALL_SEC )); then
        log "host gate: ${name[$serial]} ($serial) does not reach the host — switching its Wi-Fi off and on"
        host_gate_wifi "$serial"
        toggled[$serial]=1
      fi
    done
    (( deadline - SECONDS >= HOST_GATE_CALL_SEC )) || break
    sleep 2
  done
  for serial in "${pending[@]}"; do
    failed+="${failed:+, }emulator ${name[$serial]} ($serial): ${why[$serial]:-not checked}"
  done
  die "host $PROBE_HOST:$COORD_PORT not reachable within ${budget}s from $failed"
}

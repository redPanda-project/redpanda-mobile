# Emulator Duo E2E Harness (T23/T24)

Two headless Android emulators (Alice + Bob) chat with each other through a
**local** backend node — the deterministic variant of the desktop duo E2E.

It runs in two places, from this one script:

- **GitHub Actions** (`.github/workflows/emu_duo_e2e.yml`, T103) — nightly and
  on demand via `workflow_dispatch`. Dispatch reads the workflow from the ref
  you select, so a branch can only be gated once it contains this file: merge
  `main` into the branch first, then dispatch it. This is the primary path:
  hosted Linux runners have exposed `/dev/kvm` since 2024-04 and give 4 vCPU /
  16 GB, so the gate no longer competes with whatever else is using the dev
  host. (The earlier claim here that it "does not run in GitHub CI" was wrong;
  run 32982989702 was the first full s1–s4 pass on a runner, 11m43s.)
- **Locally** — the fallback when you want the emulators in front of you.
  Needs KVM, an Android system image and ~4.5 GB of effective free RAM by
  default; `run.sh` computes and prints the exact threshold up front and
  refuses to start when the host cannot hold a full run, rather than being
  OOM-killed halfway (see "Known limits").

## Scenarios

Selected via `RP_SCENARIOS` (comma list, default `s1,s2,s3,s4`); S1 is the
pairing foundation and always runs, even when omitted from the list.

- **S1** — fresh pairing: Alice creates the channel through the real UI, Bob
  joins by opening the production `JoinChannelScreen` with the QR JSON
  injected (route `extra`; same handler as the camera scan, T140),
  Alice sends one message, delivery is timed.
- **S2** — 10 messages ping-pong (odd from Alice, even from Bob), latency per
  message; report contains p50/p95/max (nearest-rank).
- **S3** — kill/restart catch-up (T24): the harness force-stops Bob's app
  (`am force-stop` — the in-app test process dies with it), Alice sends while
  Bob is dead, the harness restarts the app. The restarted process detects
  the resume phase via the coord key `bob_phase=resume-s3`, skips
  onboarding/pairing (everything is persisted; **no** `pm clear` on resume)
  and must show the message within the **60 s catch-up budget**
  (`s3.catchupMs` = `recv` − `s3-bob-restart`, enforced by run.sh). Proves
  the T18 restart-requeue (PR #50).
- **S4** — airplane-mode reconnect (T24): with both apps running, the
  harness cuts Bob's network (`svc data disable` + `svc wifi disable` +
  `cmd connectivity airplane-mode enable`, in that order), Alice sends into
  the silence (`RP_S4_SILENCE_SEC`, default 90 s), then the network goes
  back on. Bob must reconnect and receive; `s4.reconnectDeliveryMs` =
  `recv` − `s4-net-up`. run.sh fails the scenario if the message arrived
  *before* the network was restored (that would mean the disconnect never
  happened). Proves the T15 isolate resilience + the #55 host-node fix.

  **Airplane mode alone is not a blackout on these images (T119).** The API
  35 `google_apis` image boots two default-capable networks — WIFI on
  `wlan0` and CELLULAR on `eth0` (the qemu slirp NIC, with the default route
  to 10.0.2.2) — and airplane mode tears them down out of lockstep: Wi-Fi
  first, and while the modem powers off ConnectivityService promotes the
  still-connected cellular network to default. On 2026-09-03 that promotion
  lasted 18 s, Bob redialled the node 6 s into the "silence" and fetched
  Alice's message; in the green runs before it, the same promotion happened
  and only lasted 3 s. Hence the two extra `svc` calls, and hence the cut is
  now verified by *effect*: run.sh picks a guest-side reachability probe
  (`nc` → `toybox nc` → `toybox wget` → `ip route get`, first one that works
  **while the network is still up** — a check that cannot succeed cannot
  detect a failure, which is what the old `ping 10.0.2.2` loop was: it broke
  out on its first iteration in every archived run, green and red, because
  ICMP to the slirp gateway never answers).

  Before Alice is green-lit the harness waits for the guest to be offline by
  **two** signals — the TCP probe ("can the app talk to the host") and
  `ip route get 10.0.2.2` ("is any default network up") — three checks in a
  row, restarting the count whenever either says the guest is back. One
  signal is not enough: in gate run 33778527272 the `svc data disable` lost
  the race, cellular was promoted 5 s after the cut and held for 17 s, and
  the TCP probe happened to fail through most of that window while the route
  was there the whole time. Three checks are not enough either (T137/TD154:
  a late promotion tail still reached the host 1 s into the silence once),
  so the quiet streak must also span a **settling window** of
  `RP_S4_SETTLE_SEC` (default 15 s) before Alice is green-lit; an adb
  failure is "unknown", never "quiet", and restarts the streak. Across the
  silence the same two signals are checked every 3 s; either one seeing the
  guest online fails the run and names the second the blackout ended.
  Because a probe that adb failed to deliver reads as "unreachable", the
  harness also tracks the longest stretch from the last settling check to
  the end of the silence without an adb-delivered observation (retrying
  1 s after an adb failure) and fails the run as **inconclusive** when it
  exceeds `RP_S4_MAX_BLIND_SEC` (default 15 s: one probe hung until its
  10 s timeout is tolerated, two lost observations in a row are not, and
  15 s stays below the 17-18 s promotions of T119).
  The tally lands in `counters.s4Probe`.

  **The silence must outlast the node's `Settings.pingTimeout` (65 s)**
  — that is what makes S4 deterministic (T89a). Below the timeout the node
  keeps Bob's peer entry alive across the outage and the returning client
  slots straight back into it; above it `PeerJobs` disconnects the silent
  peer and the next pass evicts the entry (light clients announce port 0, so
  the entry is undialable), and the client has to run a full fresh
  handshake. Both are real paths, but only the second exercises the
  stale-peer reconnect — and at the old 45 s which one a run took was
  decided by a few seconds, which is exactly how T88 produced three
  different verdicts in four runs. run.sh therefore *verifies* the eviction
  (`counters.node.undialableEvictions.duringS4`) and fails the run if it did
  not happen, with a message that names it as a harness precondition rather
  than a product defect. `RP_S4_SILENCE_SEC` ≤ `RP_NODE_PING_TIMEOUT_SEC`
  (default 65) is refused up front. Cost: ~45 s more per run than the old
  budget.
- **S5 (OH expiry / re-announce) is NOT covered**: the node clamps every OH
  registration to `MIN_TTL_MS` = 10 min … `MAX_TTL_MS` = 7 d in
  `OutboundService.java` (`private static final`, no env/property override),
  so a short-expiry run is impossible without a redpandaj change — out of
  scope for this harness by decision (T24).

Latency timestamps are taken **on the host** by the coordination server when
the `sent-<id>` / `recv-<id>` markers arrive, so guest clock drift cannot
skew the numbers (resolution: UI poll interval of ~250 ms + one HTTP hop).
The S3/S4 lifecycle markers (`s3-bob-killed`, `s3-bob-restart`,
`s4-net-down`, `s4-net-up`) are PUT by run.sh itself and timestamped the
same way.

## Prerequisites

- KVM available (`/dev/kvm` readable+writable).
- Android SDK in `~/tools/android-sdk` (override root via `RP_TOOLS` or
  `ANDROID_HOME`) with `platform-tools`, `emulator` and the system image
  `system-images;android-35;google_apis;x86_64` installed:
  `sdkmanager emulator "system-images;android-35;google_apis;x86_64"`
- Flutter in `~/tools/flutter`, JDK in `~/tools/jdk` (or on `PATH`).
- Backend jar at `references/redPandaj/target/redpanda.jar`:
  `gh release download latest --repo redPanda-project/redpandaj --pattern 'redpanda.jar' --dir references/redPandaj/target --clobber`
- Ports free: `29558` (node — override with `RP_NODE_PORT` if a stray node
  already holds it; keep it below 32768, the start of the Linux ephemeral
  range, where an outbound socket can occupy the port before the node binds
  it), `8123` (coord server, `RP_COORD_PORT`), `5554`/`5556`
  (adb).

## Run

```sh
tool/emu_duo_e2e/run.sh                        # all scenarios, local node
RP_SCENARIOS=s1,s2 tool/emu_duo_e2e/run.sh     # only pairing + ping-pong
tool/emu_duo_e2e/run.sh --testnet              # live testnet seeds (no local node)
```

The scenario list is served to the apps via the coord server key
`scenarios` (no dart-define), so changing `RP_SCENARIOS` does not require
an apk rebuild.

The script:

1. checks the host RAM budget (T101 pre-flight: `MemAvailable` plus half the
   free swap must cover two emulators, the node and headroom — it aborts with
   the numbers instead of letting the OOM killer end the run 15 minutes in;
   override with `RP_MIN_AVAIL_MB`, `0` disables),
2. creates the AVDs `rp_alice` / `rp_bob` once (API 35, 1024 MB RAM, 2 cores,
   swiftshader) and reuses them afterwards,
3. builds ONE debug apk with `integration_test/emu_duo_e2e_test.dart` as the
   entrypoint (`RP_SEEDS`/`RP_COORD` are dart-defines; the role is derived
   from the AVD name at runtime, so both emulators run the identical apk),
4. starts the local node with `PORT=29558 REDPANDA_KNOWN_NODES=none` and
   the coord server (`tool/emu_duo_e2e/coord_server.dart`). `none` (T29)
   starts the node without any bootstrap peers and keeps it isolated:
   peers gossiped from other nodes have addresses that are wrong or
   unreachable from inside an emulator and break garlic routing. An empty
   `REDPANDA_KNOWN_NODES` does NOT isolate — the jar falls back to its
   default known nodes (which include `127.0.0.1:59558`). Before T29 the
   harness used the blackhole seed `127.0.0.1:9` instead; `none` requires
   the jar from the 2026-07-19 release or newer.
5. boots the emulators sequentially (tight RAM), installs the apk (app data
   is wiped via `pm clear` so reused AVDs still start fresh), launches the
   app on both — but only after each guest opens a TCP connection to the coord
   server (`host_gate.sh`: a guest that still cannot after
   `RP_HOST_GATE_GRACE_SEC`, default 20 s, gets its Wi-Fi switched off and on
   once and must then connect three times in a row; after `RP_HOST_GATE_SEC`,
   default 60 s, the run aborts naming the guest),
6. orchestrates the lifecycle scenarios: S3 (force-stop Bob → Alice sends →
   restart with `bob_phase=resume-s3`) and S4 (airplane mode on → Alice
   sends → silence → airplane mode off), and
7. waits for both verdicts, then writes the artifacts.

Exit code 0 iff both roles report `ok:true` AND S1 stayed within its 30 s
budget AND (with s3 enabled) the catch-up stayed within the 60 s budget AND
(with s4 enabled) delivery happened only after the network came back and the
node actually evicted the stale peer during the silence.

## Artifacts (`build/e2e-artifacts/`, git-ignored)

| File | Content |
| --- | --- |
| `report.json` | S1 latency, S2 per-message latencies with p50/p95/max, S3 `catchupMs`/`withinCatchupBudget`, S4 `silenceMs`/`reconnectDeliveryMs`, plus `counters` (see below) |
| `counters.json` | the same counter block, written straight to disk so it survives a run that dies before the report can be fetched |
| `alice.logcat`, `bob.logcat` | full logcat per emulator (`flutter: [emu-duo]` lines are the test's own log) |
| `node.log`, `coord.log`, `emulator-*.log` | host-side process logs |
| `mem.csv` | T101 memory samples (5 s interval): `MemAvailable`, free swap, RSS of each qemu and the node — the peaks are also printed at the end of every run, including failed ones |
| `guest-meminfo-*.txt`, `qemu-smaps-*.txt` | one guest `/proc/meminfo` + host `smaps_rollup` snapshot per emulator, taken when counters are collected — tells guest page cache from qemu-side overhead |

### Run counters (T89c)

`report.json` → `counters` (and `counters.json`) is a grep-derived summary of
node.log and the two logcats, refreshed on every report save — including the
failure paths, which is where it earns its keep. Node counters come with a
`duringS4` slice (node.log is cut at the line it had reached when the radio
went down); the per-role client counters are whole-run totals. It exists so a red run can be
triaged as "the gate flaked" or "the gate found something" without opening a
3 MB logcat:

| Field | Reads as |
| --- | --- |
| `node.undialableEvictions.duringS4` | 0 ⇒ S4 never exercised the reconnect-after-eviction path (harness precondition, run fails) |
| `s4Probe.{method,checks,breaches,firstBreachSec}` | T119 cut verification. `breaches` >0 ⇒ Bob's guest could reach the host (TCP) or had a route to it again during the silence, so the blackout was not one (run fails, `firstBreachSec` says when it came back). `method: null` ⇒ no probe was usable and S4 refused to run; `checks: 0` ⇒ the run never reached the silence. The probe targets the coord port, not the node port, so it cannot inflate `undialableEvictions.duringS4` by making the node accept and evict a peer |
| `s4Probe.{adbOk,adbErrors,maxBlindSec,maxBlindLimitSec}` | T137 adb liveness across the silence. `maxBlindSec` = longest gap (s) between two adb-delivered observations (both signals), from the last settling check to the silence end; above `maxBlindLimitSec` the run is red as inconclusive, since a breach in that gap would have been read as "unreachable" |
| `s4Probe.settle.{minSec,minChecks,checks,quietChecks,resets,adbErrors,windowSec,startedAt,endedAt}` | T137 settling window that green-lit Alice: the final quiet streak (`quietChecks` checks over `windowSec` s, UTC `startedAt`→`endedAt`) must reach `minChecks` and `minSec`; `checks`/`adbErrors` cover the whole wait-for-cut loop; `resets` = quiet streaks broken by an online or unknown reading (each is logged with its length — the late-promotion evidence). `windowSec: null` ⇒ the loop ended without a current quiet streak (the run died with the "never stayed offline" message while the guest read online/unknown) |
| `node.duplicateConnections.{total,duringS4}` | the T88 signature (`duplicate parallel connection from the same identity`); >0 during S4 means peer bookkeeping went out of sync again |
| `node.handshakes.wedged` | `parsed ACTIVATE_ENCRYPTION` − `received first encrypted command`, the T80 metric; 3–4 before redpandaj#288, 0 after — anything >0 means that class is back |
| `node.exceptionLines` | lines containing `Exception` in node.log |
| `clients.<role>.workerDied` / `workerRespawns` / `commandsDropped` | a network worker isolate that kept dying (the app recovers by replaying state, but every respawn costs a full reconnect) |
| `clients.<role>.hostNodeNotConnected` / `noActivePeer` | mailbox polls that found no usable connection. Whole-run totals — only the node counters are sliced per scenario — and in a healthy run nearly all of them fall in the S4 silence (~20 at 90 s); the T88 run had 171 |
| `clients.<role>.clientInitialized` / `connectRoutineStarts` | 1 per app process (Bob has 2: S3 restarts him) — higher means the worker was recreated |
| `clients.<role>.pollCycles` / `testTimeouts` | poll activity, and how often the in-app test gave up on a `pumpUntil` |
| `clients.<role>.lmkdKills` | `lmkd` lines in the logcat — with real 1024 MB guests (T101) the in-guest lowmemorykiller is a possible failure mode; >0 alongside a dead app means the guest, not the host, took it |

## Known limits

- RAM: the number that decides is the qemu *resident* size ≈ guest RAM +
  ~0.7 GB qemu-side overhead per emulator (measured per run in `mem.csv`).
  Until T101 (2026-08-24) the `RP_AVD_RAM_MB` knob was dead: the script
  wrote the wrong config key (`hw.ram.size` instead of `hw.ramSize`) and
  the emulator clamps even the right key up to the image minimum
  ("Increasing RAM size to 2560MB"), so every run booted 2.5 GB guests and
  the pair peaked near 3 GB resident *each* — which is how the OOM killer
  (or systemd-oomd) kept ending runs on an 8 GB host with a desktop session
  (`Getötet`/`Beendet` in the run log, `Out of memory: Killed process …
  qemu-system-x86` in `dmesg`). run.sh now passes the size directly to qemu
  (`-qemu -m`), the apk is built before the emulators boot, the gradle
  daemon is stopped, and the T101 pre-flight refuses to start a run the
  host cannot hold. Do not run RAM-heavy jobs in parallel.
  The CI gate (`.github/workflows/emu_duo_e2e.yml`, 16 GB runner) sets
  `RP_AVD_RAM_MB=2048` (TD058): at 1024 MB Alice's guest logged ~33 lmkd
  kills per run; local runs keep the 1024 default.
- Only the camera is bypassed (headless emulators have none): Bob's join
  feeds Alice's QR JSON into `JoinChannelScreen` through its `injectedCode`
  hook, which calls the same handler a scan does (parse, `addChannel`,
  `registerChannel`, own-OH registration, back to home) (T140). The peer OH is
  exchanged over the coord server instead of the rendezvous DHT and attached
  on both sides via `addChannel` (in-place update since #82) +
  `MessageSyncService.registerChannel`.
- OH registration is rate-limited node-side (5/min per connection): the test
  waits for `ConnectionStatus.connected` and retries every 30 s.
- First delivery on a fresh pairing should land in <60 s since the retry
  backoff rework (redpandaj#254, mobile#53). If S1 hangs for minutes, check
  the logcats for garlic/OH-resolve errors instead of raising timeouts.
- The harness assumes the emulator serials `emulator-5554`/`emulator-5556`
  and AVD names `rp_alice`/`rp_bob` (the role detection depends on them).

#!/usr/bin/env bash
# Pre-push validation — mirrors .github/workflows/flutter_ci.yml step by step.
#
# Usage:  tool/pre_push_validation.sh [--with-e2e] [--skip-tests]
#         tool/pre_push_validation.sh --pins-only
#
#   --with-e2e    also run all node-backed E2E suites (locally opt-in: they
#                 take ~20 min and need a backend JAR + Java 21). Not required
#                 before a push. A PR runs only a short selection of them in
#                 CI, which must be green on the PR's head before the merge;
#                 CI runs all of them nightly and on a manual run
#                 (gh workflow run flutter_ci.yml --ref <branch>).
#   --skip-tests  formatting + analysis + build_runner only (quick loop while
#                 iterating; NOT sufficient before a push). Cannot be combined
#                 with --with-e2e.
#   --pins-only   only check that flutter_ci.yml and emu_duo_e2e.yml pin the
#                 same Flutter version, then stop. Needs neither flutter nor
#                 dart; CI runs it so a workflow edit cannot merge a pin drift
#                 that would then turn every local pre-push red (TD280).
#
# Verdict contract: the LAST line of output is exactly one of
#   PRE_PUSH_VALIDATION_OK
#   PRE_PUSH_VALIDATION_FAILED: <step>
# and the exit code is 0 only for OK (usage/toolchain errors exit 2, a failing
# step exits with that step's status). Check BOTH — and never do
# `tool/pre_push_validation.sh | tail -1; echo $?`: a pipeline returns the
# status of its last command (tail), which is exactly how a failing
# `dart format --set-exit-if-changed` was reported as OK on 2026-08-18 (TD048).
# Safe pattern for capturing output:
#   tool/pre_push_validation.sh 2>&1 | tee validation.log; rc=${PIPESTATUS[0]}

if [ -z "${BASH_VERSION:-}" ]; then
  echo "PRE_PUSH_VALIDATION_FAILED: must run under bash (sh/dash lacks pipefail)" >&2
  exit 2
fi
set -euo pipefail

fail_usage() {
  echo "PRE_PUSH_VALIDATION_FAILED: $1" >&2
  exit 2
}

WITH_E2E=0
SKIP_TESTS=0
PINS_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --with-e2e)   WITH_E2E=1 ;;
    --skip-tests) SKIP_TESTS=1 ;;
    --pins-only)  PINS_ONLY=1 ;;
    -h|--help)    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail_usage "unknown argument: $arg (see --help)" ;;
  esac
done
if [ "$WITH_E2E" -eq 1 ] && [ "$SKIP_TESTS" -eq 1 ]; then
  fail_usage "--with-e2e and --skip-tests contradict each other"
fi
# --pins-only stops after the pin check; combined with another flag its OK
# would read as if that flag's work had run.
if [ "$PINS_ONLY" -eq 1 ] && { [ "$WITH_E2E" -eq 1 ] || [ "$SKIP_TESTS" -eq 1 ]; }; then
  fail_usage "--pins-only cannot be combined with --with-e2e or --skip-tests"
fi

# Resolve symlinks without `readlink -f` (absent on macOS/BSD).
resolve_path() {
  local p="$1" t
  while [ -L "$p" ]; do
    t="$(readlink "$p")"
    case "$t" in /*) p="$t" ;; *) p="$(dirname "$p")/$t" ;; esac
  done
  printf '%s\n' "$p"
}
SCRIPT_PATH="$(resolve_path "$0")"
REPO_ROOT="$(git -C "$(dirname "$SCRIPT_PATH")" rev-parse --show-toplevel)"
PKG_DIR="$REPO_ROOT/packages/redpanda_light_client"
CURRENT_STEP="(startup)"

on_error() {
  local rc=$?
  echo
  echo "PRE_PUSH_VALIDATION_FAILED: $CURRENT_STEP" >&2
  exit "$rc"
}
trap on_error ERR

step() {
  CURRENT_STEP="$1"
  echo
  echo "=== $CURRENT_STEP ==="
}

# --- Workflow toolchain pins (T98/TD087) -------------------------------------
# read_flutter_pin <workflow> <var>: stores the workflow's single
# flutter-version pin in <var> (not via `$(...)`, so a fail_usage here exits
# the script itself with its own verdict line). Every `flutter-version:` line
# is read (not just the first), quotes and CR are stripped, and more than one
# distinct value inside one file fails.
read_flutter_pin() {
  local wf="$1" pins
  [ -r "$wf" ] || fail_usage "cannot read $wf (T98/TD087)"
  pins="$(awk '/^[[:space:]]*flutter-version:/ { v = $2; gsub(/[\047"\r]/, "", v); if (!(v in seen)) { seen[v] = 1; printf "%s%s", (n++ ? " " : ""), v } }' "$wf")"
  [ -n "$pins" ] || fail_usage "cannot read the flutter-version pin from $wf (T98)"
  case "$pins" in
    *" "*) fail_usage "$wf pins more than one Flutter version: $pins (TD087)" ;;
  esac
  printf -v "$2" '%s' "$pins"
}
CI_WORKFLOW="$REPO_ROOT/.github/workflows/flutter_ci.yml"
read_flutter_pin "$CI_WORKFLOW" PINNED_FLUTTER
# The emulator gate pins the same toolchain a second time; if the two drift,
# the gate silently tests a different Flutter than PR CI (TD087). Flutter CI
# runs this block via --pins-only (TD280).
GATE_WORKFLOW="$REPO_ROOT/.github/workflows/emu_duo_e2e.yml"
read_flutter_pin "$GATE_WORKFLOW" GATE_FLUTTER
[ "$GATE_FLUTTER" = "$PINNED_FLUTTER" ] \
  || fail_usage "flutter-version pin drift: flutter_ci.yml=$PINNED_FLUTTER but emu_duo_e2e.yml=$GATE_FLUTTER. Both workflows must pin the same Flutter (TD087)."
if [ "$PINS_ONLY" -eq 1 ]; then
  echo "flutter-version pins agree: flutter_ci.yml = emu_duo_e2e.yml = $PINNED_FLUTTER"
  echo "PRE_PUSH_VALIDATION_OK"
  exit 0
fi

# --- Toolchain --------------------------------------------------------------
command -v flutter >/dev/null 2>&1 \
  || fail_usage "flutter not on PATH (local toolchain: export PATH=~/tools/flutter/bin:\$PATH)"
command -v dart >/dev/null 2>&1 || fail_usage "dart not on PATH"

# No `cmd | head -1` here: under pipefail a SIGPIPE from the producer would
# fail the whole run. Capture, then print the first line.
step "0. toolchain"
FLUTTER_VER="$(flutter --version)"
echo "${FLUTTER_VER%%$'\n'*}"
dart --version
# The toolchain version is NOT duplicated here — it is read out of the CI
# workflow, which is the single source of truth (T98). A local Flutter that
# differs from the pin makes this whole validation meaningless: `dart format`
# changes its output between Dart releases, so it would either reformat
# untouched files locally or let CI reformat them after the push.
# No `| head -1` in the extractions: as the header of this file explains, a
# `head` that closes the pipe early can SIGPIPE the producer and fail the whole
# run under `set -o pipefail`. awk reads the workflow directly; the local
# version is parsed out of the already-captured `$FLUTTER_VER` rather than
# invoking flutter a second time.
#
LOCAL_FLUTTER="$(printf '%s\n' "$FLUTTER_VER" | sed -n 's/^Flutter \([0-9][^ ]*\).*/\1/p' | tr -d '\n')"
[ -n "$LOCAL_FLUTTER" ] \
  || fail_usage "cannot parse the local Flutter version out of 'flutter --version' (T98)"
echo "CI pin (flutter_ci.yml = emu_duo_e2e.yml): $PINNED_FLUTTER — local: $LOCAL_FLUTTER"
[ "$LOCAL_FLUTTER" = "$PINNED_FLUTTER" ] \
  || fail_usage "local Flutter $LOCAL_FLUTTER != CI pin $PINNED_FLUTTER. Install the pinned version — do NOT 'flutter upgrade' (that moves you further off the pin). To move the pin, bump it in both workflows + CLAUDE.md + the pre-push-validation skill in one PR (T98)."

if [ "$WITH_E2E" -eq 1 ]; then
  command -v java >/dev/null 2>&1 \
    || fail_usage "--with-e2e needs java on PATH (CI: Temurin 21; local: export PATH=~/tools/jdk/bin:\$PATH)"
  JAVA_VER="$(java -version 2>&1)"
  echo "${JAVA_VER%%$'\n'*}"
  JAR=""
  for cand in "$REPO_ROOT/references/redPandaj/target/redpanda.jar" "$REPO_ROOT/redpandaj/target/redpanda.jar"; do
    if [ -s "$cand" ]; then JAR="$cand"; break; fi
  done
  # The E2E suites SKIP (not fail) when the JAR is missing, so an absent JAR
  # would otherwise yield a hollow PRE_PUSH_VALIDATION_OK.
  [ -n "$JAR" ] || fail_usage "--with-e2e needs a non-empty backend JAR at references/redPandaj/target/redpanda.jar (or redpandaj/target/redpanda.jar); CI downloads the latest redpandaj release: gh release download latest --repo redPanda-project/redpandaj --pattern redpanda.jar --dir references/redPandaj/target"
  echo "E2E backend JAR: $JAR ($(wc -c < "$JAR" | tr -d ' ') bytes)"
  ls -l "$JAR"
  echo "NOTE: CI always uses the LATEST redpandaj release; make sure this JAR is current."
fi

# The wire schemas live in redpandaj; the copies under
# packages/redpanda_light_client/protos are vendored artefacts (T107). This
# checks (a) that they still hash to protos/UPSTREAM.lock and (b) — when a
# redpandaj checkout or the GitHub API is reachable — that they still equal
# upstream. (a) is additionally enforced offline by
# test/unit/vendored_protos_test.dart, which is what guards CI.
step "0b. vendored protos in sync with redpandaj (T107)"
"$REPO_ROOT/tool/sync_protos.sh" --check

# The crypto registry lives in redpandaj; the copy under
# packages/redpanda_light_client/crypto-registry is a vendored artefact
# (T189). (a) integrity, always (it still hashes to its UPSTREAM.lock);
# (b) pin content: it equals the file at the commit pinned in the lock, read
# from a local git dir that holds the pin ($REDPANDAJ_GIT_DIR,
# ../redpandaj/.git) or from raw.githubusercontent.com; (c) provenance: the
# pin is a commit on the redpandaj branch the lock names (local git dir with
# that branch, or GitHub's compare API); that branch must be on the script's
# allowlist (only main); (d) freshness: it is the registry at the tip of
# redpandaj main and the pin is the commit that last changed it there (a
# registry change on main fails here and in CI until it is re-synced). If
# (b), (c) or (d) cannot be checked, a NOTICE is printed and passes here;
# a tip known to differ fails. CI runs the strict mode
# (--require-pin-source). The script's own tests run offline (they need jq
# or python3 and fail with a message without both). What the
# Dart registry must equal is enforced by
# test/crypto_core/registry_mirror_test.dart.
step "0b2. vendored crypto registry equals its pinned redpandaj commit and main (T189)"
"$REPO_ROOT/tool/sync_crypto_registry.sh" --check
"$REPO_ROOT/tool/test_sync_crypto_registry.sh"

# The repo-mapper skill map must not point agents at files that are gone (TD100).
step "0c. repo map has no dead paths (T130)"
"$REPO_ROOT/tool/check_repo_map.sh"

# The emulator harness's host gate, run against a fake adb (no emulator).
step "0d. emulator duo host gate (T250)"
"$REPO_ROOT/tool/test_emu_duo_host_gate.sh"

TREE_BEFORE="$(git -C "$REPO_ROOT" status --porcelain --untracked-files=no)"

# --- Light client package ---------------------------------------------------
step "cd packages/redpanda_light_client"
cd "$PKG_DIR"

# Must run before ANY analyze/format, including the root-level ones below:
# both resolve files under this package through the package's OWN
# .dart_tool/package_config.json, and a stale one (old languageVersion) makes
# a healthy main look broken — "90 errors" from analyze, "33 files changed"
# from format (TD083/TD088). A root-level `flutter pub get` does not refresh it.
step "1. pub get (light client)"
flutter pub get

step "2. dart format --set-exit-if-changed (light client)"
dart format --output=none --set-exit-if-changed .

step "3. flutter analyze (light client)"
flutter analyze

E2E_NOTE=""
if [ "$SKIP_TESTS" -eq 0 ]; then
  step "4. flutter test --exclude-tags 'e2e || lab' --concurrency=8 (light client)"
  flutter test --exclude-tags 'e2e || lab' --concurrency=8

  if [ "$WITH_E2E" -eq 1 ]; then
    step "4b. flutter test test/e2e --tags e2e --concurrency=1 (light client)"
    flutter test test/e2e --tags e2e --concurrency=1
  else
    E2E_NOTE="E2E suites NOT run (a PR runs a short selection in CI, the nightly and manual runs all) — pass --with-e2e to run all here"
  fi
else
  E2E_NOTE="tests skipped via --skip-tests — NOT sufficient before a push"
fi

# --- App ---------------------------------------------------------------------
step "cd repo root"
cd "$REPO_ROOT"

step "5. pub get (app)"
flutter pub get

step "6. dart format --set-exit-if-changed (app)"
dart format --output=none --set-exit-if-changed .

step "7. build_runner (app)"
# A file deleted from the path dependency (redpanda_light_client) stays listed
# in build_runner's incremental state, and the build then crashes on every
# re-run ("InvalidOutputException … Tried to delete from package not in the
# build"). So: on a failure drop that state — the asset graph only — and
# retry ONCE; a second failure fails the step as any other.
if ! dart run build_runner build --delete-conflicting-outputs; then
  echo "build_runner failed — removing .dart_tool/build/asset_graph.json (stale incremental state) and retrying once"
  rm -f "$REPO_ROOT/.dart_tool/build/asset_graph.json"
  dart run build_runner build --delete-conflicting-outputs
fi

step "8. flutter analyze (app)"
flutter analyze

if [ "$SKIP_TESTS" -eq 0 ]; then
  step "9. flutter test (app)"
  if [ -d test ]; then
    flutter test
  else
    echo "No test directory found, skipping tests."
  fi
fi

# --- Side effects ------------------------------------------------------------
TREE_AFTER="$(git -C "$REPO_ROOT" status --porcelain --untracked-files=no)"
if [ "$TREE_BEFORE" != "$TREE_AFTER" ]; then
  echo
  echo "NOTE: this run changed tracked files (toolchain rewrite, see TD050) — review before committing:"
  diff <(echo "$TREE_BEFORE") <(echo "$TREE_AFTER") | grep '^>' | sed 's/^> /  /' || true
fi

echo
[ -z "$E2E_NOTE" ] || echo "WARNING: $E2E_NOTE"
echo "PRE_PUSH_VALIDATION_OK"

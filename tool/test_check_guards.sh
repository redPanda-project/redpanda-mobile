#!/usr/bin/env bash
# Offline test of tool/check_guards.sh on throw-away repositories.
# Usage: tool/test_check_guards.sh   (exit 0 and last line
#        "check_guards tests: N passed" on success)
set -euo pipefail

# A pre-push hook exports GIT_DIR & co.; they would redirect every git call.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR

SUT="$(cd "$(dirname "$0")" && pwd)/check_guards.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
REPO="$TMP/repo"
PASSED=0
FAILED=0

# lines <n> <file>
lines() { mkdir -p "$(dirname "$2")"; awk -v n="$1" 'BEGIN {for (i = 0; i < n; i++) print "//"}' >"$2"; }
fresh() {
  rm -rf "$REPO"
  git init -q "$REPO"
  mkdir -p "$REPO/tool" "$REPO/lib/screens" "$REPO/test" "$REPO/docs"
  cp "$SUT" "$REPO/tool/check_guards.sh"
  lines 1200 "$REPO/lib/big.dart"
  echo "import 'package:redpanda/database/database.dart';" >"$REPO/lib/screens/old.dart"
  echo "plaintextTransportForTesting" >"$REPO/test/old_test.dart"
  echo 'See `lib/big.dart`, `screens/` and [this](../lib/big.dart).' >"$REPO/docs/a.md"
  cat >"$REPO/tool/guards_baseline.txt" <<'BASE'
large lib/big.dart 1200 old
screen lib/screens/old.dart
plaintext test/old_test.dart
BASE
}
# expect <name> <exit code> <text in the output>
expect() {
  local out rc=0
  git -C "$REPO" add -A
  out="$(bash "$REPO/tool/check_guards.sh" 2>&1)" || rc=$?
  if [ "$rc" -eq "$2" ] && grep -qF -- "$3" <<< "$out"; then
    PASSED=$((PASSED + 1))
  else
    echo "FAIL $1: rc=$rc, output: $out" >&2
    FAILED=$((FAILED + 1))
  fi
}

fresh; expect "baseline" 0 "guards: ok"
fresh; lines 1201 "$REPO/lib/big.dart"; expect "listed file grew" 1 "1200 are listed"
fresh; lines 1001 "$REPO/lib/new.dart"; expect "new large file" 1 "over 1000"
fresh; lines 1000 "$REPO/lib/new.dart"; expect "at the limit" 0 "guards: ok"
fresh; lines 900 "$REPO/lib/big.dart"; expect "shrunk" 0 "can be lowered"
fresh; lines 2000 "$REPO/lib/generated/x.dart"; expect "generated" 0 "guards: ok"
fresh; echo "large lib/x.dart 1100" >>"$REPO/tool/guards_baseline.txt"; lines 1100 "$REPO/lib/x.dart"
expect "no reason" 1 "has no reason"
fresh; echo "ref.read(dbProvider);" >"$REPO/lib/screens/new.dart"
expect "new screen with database" 1 "lib/screens/new.dart uses the database"
fresh; echo "import '../database/database.dart';" >"$REPO/lib/screens/new.dart"
expect "relative import" 1 "lib/screens/new.dart uses the database"
fresh; echo "//" >"$REPO/lib/screens/old.dart"; expect "clean screen" 0 "no longer uses the database"
fresh; echo "plaintextTransportForTesting" >"$REPO/test/new_test.dart"
expect "new plaintext test" 1 "test/new_test.dart uses"
fresh; echo "//" >"$REPO/test/old_test.dart"; expect "clean test" 0 "no longer uses"
fresh; echo 'See `lib/gone.dart`.' >"$REPO/docs/a.md"; expect "dead path" 1 "names 'lib/gone.dart'"
fresh; echo 'See `screens/gone/`.' >"$REPO/docs/a.md"; expect "dead folder" 1 "names 'screens/gone/'"
fresh; echo '[x](gone.md#part)' >"$REPO/docs/a.md"; expect "dead link" 1 "links to 'gone.md'"
fresh; echo '[x](https://example.org/a.md) `lib/*.dart` `/chat/:id`' >"$REPO/docs/a.md"
expect "not paths" 0 "guards: ok"
fresh; mkdir "$REPO/milestones"; echo '`push/new.dart`' >"$REPO/milestones/m.md"
expect "planned file in a milestone" 0 "guards: ok"

if [ "$FAILED" -ne 0 ]; then echo "check_guards tests: $FAILED failed" >&2; exit 1; fi
echo "check_guards tests: $PASSED passed"

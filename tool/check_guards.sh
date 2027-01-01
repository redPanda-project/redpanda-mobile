#!/usr/bin/env bash
# Guards against slow decay. Baseline: tool/guards_baseline.txt.
#   1. hand-written product files stay at or below 1,000 lines, or their number
#      in the baseline
#   2. no further screen uses the database
#   3. no further file uses the plaintext transport of the protocol 23 tests
#   4. repo paths named in the guides exist
# Called by tool/check_repo_map.sh; self-test: tool/test_check_guards.sh.
# Only git and standard tools; must run under macOS' bash 3.2.
# Exit 0 = clean, 1 = a guard fails (on stderr).
set -euo pipefail

cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
BASELINE=tool/guards_baseline.txt
PKG=packages/redpanda_light_client
DOOR=plaintextTransportForTesting
LIMIT=1000
[ -f "$BASELINE" ] || { echo "missing $BASELINE" >&2; exit 1; }

failed=0
fail() { echo "GUARD: $*" >&2; failed=1; }
hint() { echo "guard hint: $*"; }
# listed <kind> <path>: is there a line "<kind> <path> ..." in the baseline?
listed() { awk -v k="$1" -v p="$2" '$1==k && $2==p {f=1} END {exit !f}' "$BASELINE"; }
entries() { awk -v k="$1" '$1==k {print $2}' "$BASELINE"; }
# The .dart files under the given paths, new ones included.
dart_files() {
  git ls-files --cached --others --exclude-standard -- "$@" |
    while IFS= read -r f; do
      case "$f" in *.dart) [ ! -f "$f" ] || printf '%s\n' "$f" ;; esac
    done
}

# 1. Large files. The word list and the database schema only grow by nature.
product="$(dart_files lib "$PKG/lib")"
while IFS= read -r f; do
  case "$f" in
    ''|*/generated/*|*.g.dart|lib/database/database.dart) continue ;;
    "$PKG/lib/src/crypto/pairing_words.dart") continue ;;
  esac
  lines=$(($(wc -l <"$f")))
  max="$(awk -v p="$f" '$1=="large" && $2==p {print $3; exit}' "$BASELINE")"
  if [ -z "$max" ]; then
    [ "$lines" -le "$LIMIT" ] || fail "$f has $lines lines, over $LIMIT." \
      "Split it, or add 'large $f $lines <reason>' to $BASELINE."
  elif [ "$lines" -gt "$max" ]; then
    fail "$f has $lines lines, $max are listed." \
      "Put the new code elsewhere, or raise the number in $BASELINE with a reason."
  else
    awk -v p="$f" '$1=="large" && $2==p && NF>3 {f=1} END {exit !f}' "$BASELINE" ||
      fail "'large $f' in $BASELINE has no reason after the number."
    [ "$lines" -gt $((max - 100)) ] ||
      hint "$f is down to $lines lines, its number in $BASELINE can be lowered."
  fi
done <<< "$product"

# 2. Screens and the database.
screen_re="package:redpanda/database|package:drift|dbProvider|['\"](\\.\\./)+database/"
screens="$(dart_files lib/screens)"
dirty=''
while IFS= read -r f; do
  [ -n "$f" ] || continue
  grep -qE "$screen_re" "$f" || continue
  dirty="$dirty$f
"
  listed screen "$f" || fail "$f uses the database." \
    "Screens go through lib/repositories/ or lib/services/."
done <<< "$screens"
while IFS= read -r f; do
  [ -z "$f" ] || grep -qxF -- "$f" <<< "$dirty" ||
    hint "$f no longer uses the database, remove its line from $BASELINE."
done <<< "$(entries screen)"

# 3. The protocol 23 test switch (declared in active_peer.dart).
all="$(dart_files .)"
using=''
while IFS= read -r f; do
  case "$f" in ''|"$PKG/lib/src/network/active_peer.dart") continue ;; esac
  grep -qF "$DOOR" "$f" || continue
  using="$using$f
"
  listed plaintext "$f" || fail "$f uses $DOOR." \
    "New tests do not use the plaintext transport of protocol 23."
done <<< "$all"
while IFS= read -r f; do
  [ -z "$f" ] || grep -qxF -- "$f" <<< "$using" ||
    hint "$f no longer uses $DOOR, remove its line from $BASELINE."
done <<< "$(entries plaintext)"

# 4. Paths in the guides. Backticked paths count when they have a "/" and end
# in "/" or a file extension (no globs, spaces or placeholders); they may be
# relative to the guide, the repo, lib/ or the package. Milestones also name
# planned files, so only their paths from the repo root count. Markdown links
# are relative to the guide.
tracked="$(git ls-files)"
# norm <path>: removes "./" and "x/../".
norm() { printf '%s' "$1" | sed -E -e ':a' -e 's#(^|/)\./#\1#' -e 'ta' -e ':b' \
  -e 's#(^|/)[^/]*[^/.][^/]*/\.\./#\1#' -e 'tb'; }
exists() {
  local p
  p="$(norm "$1")"; p="${p%/}"
  [ -n "$p" ] && [ -e "$p" ] || return 1
  grep -qxF -- "$p" <<< "$tracked" ||
    awk -v d="$p/" 'index($0, d)==1 {f=1} END {exit !f}' <<< "$tracked"
}
for guide in CLAUDE.md README.md docs/*.md "$PKG/lib/src/crypto/README.md" \
  .claude/skills/repo-mapper/map/_index.md milestones/*.md; do
  [ -f "$guide" ] || continue
  dir="$(dirname "$guide")"
  quoted="$(grep -oE '`[^`]+`' "$guide" | tr -d '`' |
    grep -E '^[A-Za-z0-9_./-]*/([A-Za-z0-9_./-]*(/|\.[A-Za-z0-9]+))?$' |
    grep -vE '^(/|references/|build/|\.dart_tool/|\.t/)' || true)"
  case "$guide" in milestones/*)
    quoted="$(printf '%s\n' "$quoted" |
      grep -E '^(lib|packages|test|tool|docs|integration_test|\.github)/' || true)" ;;
  esac
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    found=0
    for base in . "$dir" lib "$PKG" "$PKG/lib" "$PKG/lib/src"; do
      if exists "$base/$p"; then found=1; break; fi
    done
    [ "$found" -eq 1 ] || fail "$guide names '$p', which does not exist. Correct the guide."
  done <<< "$quoted"
  links="$(grep -oE '\]\([^) ]+\)|(href|src)="[^"]+"' "$guide" |
    sed -E 's/^\]\(//; s/\)$//; s/^(href|src)="//; s/"$//; s/#.*$//' |
    grep -vE '^$|^[a-z]+:' || true)"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    exists "$dir/$p" || fail "$guide links to '$p', which does not exist. Correct the link."
  done <<< "$links"
done

[ "$failed" -eq 0 ] || exit 1
echo "guards: ok"

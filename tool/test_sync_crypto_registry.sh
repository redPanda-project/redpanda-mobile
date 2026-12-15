#!/usr/bin/env bash
# Offline tests for tool/sync_crypto_registry.sh (integrity, pin content,
# provenance, freshness against main, branch allowlist, JSON parsers).
#
# Builds throw-away repositories in a temp dir: an "upstream" redpandaj git
# repo with the registry at a commit, and a fake mobile repo carrying a copy of
# the script under test plus the vendored directory. The GitHub paths are
# exercised through REDPANDAJ_RAW_BASE=file://… and REDPANDAJ_API_BASE=file://…
# (canned compare answers), so nothing here touches the network. Not covered:
# the real raw.githubusercontent.com and api.github.com, the GitHub token, and
# the CI runner environment.
#
# Requires git, curl, and jq or python3 (the script under test reads GitHub
# API answers with one of them; the GitHub-path cases need it). Without both
# the tests fail at once with a message, they do not skip. Each parser that is
# installed is also exercised on its own (REDPANDAJ_JSON_PARSER).
#
# Usage: tool/test_sync_crypto_registry.sh   (exit 0 and last line
#        "sync_crypto_registry tests: N passed" on success)
set -euo pipefail

PARSERS=()
for p in jq python3; do
  command -v "$p" >/dev/null 2>&1 && PARSERS+=("$p")
done
if [ "${#PARSERS[@]}" -eq 0 ]; then
  echo "test_sync_crypto_registry: neither jq nor python3 found — install one of them (the registry check reads GitHub API answers with it)" >&2
  exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SUT="$SCRIPT_DIR/sync_crypto_registry.sh"
[ -f "$SUT" ] || { echo "missing $SUT" >&2; exit 1; }

# A pre-push hook exports GIT_DIR & co.; they would redirect every git call.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR
unset REDPANDAJ_GIT_DIR REDPANDAJ_DIR REDPANDAJ_JSON_PARSER

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
REG_PATH="src/main/resources/crypto-registry.json"
NO_NET="file://$TMP/no-such-raw-base"   # every fetch from here fails
NO_API="file://$TMP/no-such-api-base"   # every compare from here fails
# Never the real GitHub (raw or API), never a real token.
export REDPANDAJ_API_BASE="$NO_API"
export REDPANDAJ_RAW_BASE="$NO_NET"
unset GITHUB_TOKEN
PASSED=0
FAILED=0

g() { git -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@"; }

if command -v sha256sum >/dev/null 2>&1; then
  sha() { sha256sum "$1" | awk '{print $1}'; }
else
  sha() { shasum -a 256 "$1" | awk '{print $1}'; }
fi

# --- upstream: C0 without the file, C1 adds it, C1b leaves it alone ---------
UP="$TMP/upstream"
mkdir -p "$UP"
g init -q -b main "$UP"
echo "redpandaj" > "$UP/README"
g -C "$UP" add README
g -C "$UP" commit -q -m c0
C0="$(g -C "$UP" rev-parse HEAD)"
mkdir -p "$UP/$(dirname "$REG_PATH")"
printf '{"formatVersion": 1, "x": "one"}\n' > "$UP/$REG_PATH"
g -C "$UP" add "$REG_PATH"
g -C "$UP" commit -q -m c1
C1="$(g -C "$UP" rev-parse HEAD)"
echo "redpandaj, later" > "$UP/README"
g -C "$UP" commit -q -am c1b
C1B="$(g -C "$UP" rev-parse HEAD)"
# main = C0-C1-C1b: the tip of main carries C1's registry, and C1 is the
# commit that last changed it (the pin the fixture syncs to is fresh).
# OB = C1-C2 changes the file (another branch); FB = C1-C3 (C3 is on FB
# only). FB is a feature branch that exists upstream but is not on the
# script's allowlist (only main is).
g -C "$UP" checkout -q -b other "$C1"
printf '{"formatVersion": 1, "x": "two"}\n' > "$UP/$REG_PATH"
g -C "$UP" commit -q -am c2
C2="$(g -C "$UP" rev-parse HEAD)"
FB="feature"
g -C "$UP" checkout -q -b "$FB" "$C1"
printf '{"formatVersion": 1, "x": "three"}\n' > "$UP/$REG_PATH"
g -C "$UP" commit -q -am c3
C3="$(g -C "$UP" rev-parse HEAD)"
# D: a commit with C1's tree that no branch reaches (dangling).
D="$(g -C "$UP" commit-tree -p "$C1" -m dangling "$C1^{tree}")"
# An annotated tag object and a tree: objects that are no commit.
g -C "$UP" tag -a -m t1 t1 "$C1"
TAG1="$(git -C "$UP" rev-parse t1)"
TREE1="$(git -C "$UP" rev-parse "$C1^{tree}")"
# A different branch is checked out: --check must read the object at the pin.
g -C "$UP" checkout -q -b elsewhere "$C0"
UPGIT="$UP/.git"

# --- fake mobile repo with the script under test -----------------------------
fresh_mobile() {
  rm -rf "$TMP/m"
  M="$TMP/m/mobile"
  mkdir -p "$M/tool" "$M/packages/redpanda_light_client/crypto-registry"
  cp "$SUT" "$M/tool/sync_crypto_registry.sh"
  g init -q "$M"
  VDIR="$M/packages/redpanda_light_client/crypto-registry"
  # The real sync writes the vendored file and the lock (pin C1).
  REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" \
    --git-dir "$UPGIT" --ref "$C1" > /dev/null
}

# Rewrites the lock: pin $1, branch $2 (default: unchanged), hash of the
# current vendored file.
set_lock() {
  local pin="$1" branch="${2:-}" f="$VDIR/UPSTREAM.lock"
  awk -v pin="$pin" -v branch="$branch" -v h="$(sha "$VDIR/crypto-registry.json")" '
    /^# upstream-commit:/ { print "# upstream-commit: " pin; next }
    /^# upstream-branch:/ && branch != "" { print "# upstream-branch: " branch; next }
    /^#/ { print; next }
    { print h "  crypto-registry.json" }' "$f" > "$f.new"
  mv "$f.new" "$f"
}

# Vendors the registry file of upstream commit $1, pins $1 on branch $2.
pin_to() {
  g -C "$UP" show "$1:$REG_PATH" > "$VDIR/crypto-registry.json"
  set_lock "$1" "$2"
}

# A canned compare answer of the GitHub API for <branch>...<pin>: status $3,
# merge base $4 (default: the pin, as GitHub answers for a pin on the branch).
API_DIR="$TMP/api"
canned_compare() {
  mkdir -p "$API_DIR/compare"
  # A nested "status" (files[]) and "sha" (commits[]) must not be taken for
  # the top-level ones.
  printf '{"url": "x", "status": "%s", "ahead_by": 0, "merge_base_commit": {"sha": "%s"}, "commits": [{"sha": "%s"}], "files": [{"status": "modified"}]}\n' \
    "$3" "${4:-$2}" "$2" > "$API_DIR/compare/$1...$2"
}

# expect <0|fail> <name> <stderr/stdout pattern or ""> -- command...
expect() {
  local want="$1" name="$2" pattern="$3" rc=0 out
  shift 4
  out="$("$@" 2>&1)" || rc=$?
  local ok=1
  if [ "$want" = 0 ]; then [ "$rc" -eq 0 ] || ok=0; else [ "$rc" -ne 0 ] || ok=0; fi
  if [ -n "$pattern" ] && ! printf '%s' "$out" | grep -Eq -e "$pattern"; then ok=0; fi
  if [ "$ok" -eq 1 ]; then
    PASSED=$((PASSED + 1))
    echo "ok   $name (exit $rc)"
  else
    FAILED=$((FAILED + 1))
    echo "FAIL $name (exit $rc, wanted $want${pattern:+, output matching /$pattern/})"
    printf '%s\n' "$out" | sed 's/^/     | /'
  fi
}

check() {
  REDPANDAJ_RAW_BASE="${RAW:-$NO_NET}" REDPANDAJ_API_BASE="${API:-$NO_API}" \
    "$M/tool/sync_crypto_registry.sh" --check "$@"
}

# (a) in sync with the pin, read from the git dir (on another branch).
fresh_mobile
expect 0 "a: in sync (plain)" "pin content OK" -- check --git-dir "$UPGIT"
expect 0 "a: in sync (strict)" "pin content OK" -- check --require-pin-source --git-dir "$UPGIT"
# ... via $REDPANDAJ_GIT_DIR and via <repo>/../redpandaj/.git.
expect 0 "a: in sync via REDPANDAJ_GIT_DIR" "pin content OK" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
cp -R "$UP" "$TMP/m/redpandaj"
expect 0 "a: in sync via ../redpandaj/.git" "pin content OK" -- check --require-pin-source
rm -rf "$TMP/m/redpandaj"

# (b) vendored file and lock changed together (C2 content, consistent hash, pin C1).
fresh_mobile
cp "$VDIR/crypto-registry.json" "$TMP/c1.json"
g -C "$UP" show "$C2:$REG_PATH" > "$VDIR/crypto-registry.json"
set_lock "$C1"
expect 0 "b: integrity alone passes (--no-upstream)" "integrity OK" -- check --no-upstream
expect fail "b: file+lock changed together (plain)" "differs from the file at the pinned commit" -- check --git-dir "$UPGIT"
expect fail "b: file+lock changed together (strict)" "differs from the file at the pinned commit" -- check --require-pin-source --git-dir "$UPGIT"

# (c) the pin is a commit without the registry file.
fresh_mobile
set_lock "$C0"
expect fail "c: pin commit lacks the file (plain)" "has no $REG_PATH" -- check --git-dir "$UPGIT"
expect fail "c: pin commit lacks the file (strict)" "has no $REG_PATH" -- check --require-pin-source --git-dir "$UPGIT"

# (d) the pin commit is not in the local repo and there is no network.
fresh_mobile
set_lock "0123456789abcdef0123456789abcdef01234567"
# An explicit --git-dir without the pin fails, plain and strict alike.
expect fail "d: explicit git dir lacks the pin, strict" "does not contain the pinned commit 0123456789abcdef" -- \
  check --require-pin-source --git-dir "$UPGIT"
expect fail "d: explicit git dir lacks the pin, plain" "does not contain the pinned commit 0123456789abcdef" -- \
  check --git-dir "$UPGIT"
# An implicit source without the pin is skipped: plain = notice + integrity.
expect 0 "d: REDPANDAJ_GIT_DIR lacks the pin, plain: notice + integrity" "integrity OK" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check
expect 0 "d: plain output carries the NOTICE" "NOTICE — pin content, provenance and freshness NOT verified" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check
expect fail "d: REDPANDAJ_GIT_DIR lacks the pin, strict" "cannot verify the vendored registry against pin 0123456789abcdef" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
expect fail "d: no source at all, strict" "cannot verify" -- check --require-pin-source
expect 0 "d: no source at all, plain: NOTICE" "NOTICE — pin content, provenance and freshness NOT verified" -- check

# (d2) an explicit --git-dir that does not exist or is no git dir fails.
fresh_mobile
expect fail "d2: explicit git dir does not exist, plain" "does not exist" -- check --git-dir "$TMP/nonexistent"
expect fail "d2: explicit git dir does not exist, strict" "does not exist" -- \
  check --require-pin-source --git-dir "$TMP/nonexistent"
mkdir -p "$TMP/not-a-git-dir"
expect fail "d2: explicit path is no git dir, plain" "is not a git dir" -- check --git-dir "$TMP/not-a-git-dir"

# (r) a refs/replace object for the pin must not substitute other content.
fresh_mobile
REPL="$TMP/replaced"
git clone -q --mirror "$UPGIT" "$REPL"
g --git-dir="$REPL" replace "$C1" "$C2"
# Sanity: without --no-replace-objects git really reads C2's content at C1.
expect 0 "r: replace object is active (sanity)" '"two"' -- git --git-dir="$REPL" show "$C1:$REG_PATH"
expect 0 "r: check reads the real pinned content (explicit git dir)" "pin content OK" -- \
  check --require-pin-source --git-dir "$REPL"
expect 0 "r: check reads the real pinned content (REDPANDAJ_GIT_DIR)" "pin content OK" -- \
  env REDPANDAJ_GIT_DIR="$REPL" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
# ... and a sync at the pin writes the real content.
expect 0 "r: sync at the pin ignores the replace object" "no content change" -- \
  env REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --git-dir "$REPL" --ref "$C1"

# (e) hash mismatch (file edited, lock not).
fresh_mobile
printf '{"formatVersion": 1, "x": "hand-edited"}\n' > "$VDIR/crypto-registry.json"
expect fail "e: hash mismatch (plain)" "disagree" -- check --git-dir "$UPGIT"
expect fail "e: hash mismatch (--no-upstream)" "disagree" -- check --no-upstream

# HTTP path (REDPANDAJ_RAW_BASE as file://): success, content mismatch, 404.
fresh_mobile
RAWDIR="$TMP/raw"
# The GitHub view of the tip of main: the raw file at main is the registry of
# commit $1, the commits API names $2 as the last change (default $1). curl
# drops the query string of a file:// URL, so commits?sha=main&… reads
# $API_DIR/commits.
canned_tip() {
  mkdir -p "$RAWDIR/main/$(dirname "$REG_PATH")" "$API_DIR"
  g -C "$UP" show "$1:$REG_PATH" > "$RAWDIR/main/$REG_PATH"
  printf '[{"sha": "%s", "commit": {"message": "x"}}]\n' "${2:-$1}" > "$API_DIR/commits"
}
canned_tip "$C1"
mkdir -p "$RAWDIR/$C1/$(dirname "$REG_PATH")"
cp "$TMP/c1.json" "$RAWDIR/$C1/$REG_PATH"
canned_compare main "$C1" behind
API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "http: pin content fetched and equal (strict)" "pin content OK.*file://" -- \
  check --require-pin-source
g init -q "$TMP/other"
RAW="file://$RAWDIR" expect fail "http: explicit git dir without the pin does not fall through" \
  "does not contain the pinned commit" -- check --require-pin-source --git-dir "$TMP/other/.git"
RAW="file://$RAWDIR" expect 0 "http: REDPANDAJ_GIT_DIR without the pin falls through to http" "pin content OK.*file://" -- \
  env REDPANDAJ_GIT_DIR="$TMP/other/.git" REDPANDAJ_RAW_BASE="file://$RAWDIR" REDPANDAJ_API_BASE="file://$API_DIR" \
  "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
printf '{"formatVersion": 1, "x": "other"}\n' > "$RAWDIR/$C1/$REG_PATH"
RAW="file://$RAWDIR" expect fail "http: fetched content differs" "differs from the file at the pinned commit" -- \
  check --require-pin-source
rm -f "$RAWDIR/$C1/$REG_PATH"
RAW="file://$RAWDIR" expect fail "http: fetch fails (strict)" "cannot verify" -- check --require-pin-source
RAW="file://$RAWDIR" expect 0 "http: fetch fails (plain)" "NOTICE" -- check

# Lock without a valid pin line.
fresh_mobile
set_lock "not-a-sha"
expect fail "lock: invalid upstream-commit" "no valid '# upstream-commit" -- check --git-dir "$UPGIT"

# Option set.
fresh_mobile
expect fail "opts: --check --ref" "not valid with --check" -- check --ref main
expect fail "opts: --check --source" "not valid with --check" -- check --source "$UP"
expect fail "opts: --no-upstream --git-dir" "excludes --git-dir" -- check --no-upstream --git-dir "$UPGIT"
expect fail "opts: --no-upstream --require-pin-source" "contradict" -- check --no-upstream --require-pin-source
expect fail "opts: --require-pin-source without --check" "only valid with --check" -- \
  "$M/tool/sync_crypto_registry.sh" --require-pin-source --git-dir "$UPGIT" --ref "$C1"
expect fail "opts: --no-upstream without --check" "only valid with --check" -- \
  "$M/tool/sync_crypto_registry.sh" --no-upstream

# Sync writes the pin and the branch (always main); --branch is gone.
fresh_mobile
expect 0 "sync: lock records the pin commit" "^# upstream-commit: $C1\$" -- cat "$VDIR/UPSTREAM.lock"
expect 0 "sync: lock records the branch (main)" "^# upstream-branch: main\$" -- cat "$VDIR/UPSTREAM.lock"
cp "$VDIR/UPSTREAM.lock" "$TMP/lock.before"
for b in main "$FB"; do
  expect fail "sync: --branch $b is refused (option removed)" "--branch was removed: the only allowed redpandaj branch is main" -- \
    env REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --git-dir "$UPGIT" --ref "$C3" --branch "$b"
done
expect 0 "sync: refused --branch wrote nothing" "" -- cmp "$TMP/lock.before" "$VDIR/UPSTREAM.lock"
# A sync at a later commit that did not touch the file pins the commit that
# last changed it (what --check's freshness demands).
for ref in main "$C1B"; do
  expect 0 "sync: --ref $ref pins the last change C1" "pinning $C1" -- \
    "$M/tool/sync_crypto_registry.sh" --git-dir "$UPGIT" --ref "$ref"
  expect 0 "sync: --ref $ref, lock pins C1" "^# upstream-commit: $C1\$" -- cat "$VDIR/UPSTREAM.lock"
  expect 0 "sync: --ref $ref, then --check is fresh" "freshness OK" -- check --require-pin-source --git-dir "$UPGIT"
done

# Sync refuses a pin that is not on the branch, and writes nothing.
fresh_mobile
cp "$VDIR/UPSTREAM.lock" "$TMP/lock.before"
expect fail "sync: pin on another branch only" "not on the redpandaj branch 'main'" -- \
  "$M/tool/sync_crypto_registry.sh" --git-dir "$UPGIT" --ref "$C3"
expect 0 "sync: refused sync wrote nothing" "" -- cmp "$TMP/lock.before" "$VDIR/UPSTREAM.lock"
expect fail "sync: dangling commit" "not on the redpandaj branch 'main'" -- \
  "$M/tool/sync_crypto_registry.sh" --git-dir "$UPGIT" --ref "$D"
# A git dir without the allowed branch (it was deleted there).
NOBR="$TMP/nobranch"
git clone -q --mirror "$UPGIT" "$NOBR"
git --git-dir="$NOBR" update-ref -d refs/heads/main
expect fail "sync: git dir lacks main" "neither refs/heads/main" -- \
  "$M/tool/sync_crypto_registry.sh" --git-dir "$NOBR" --ref "$C1"
# A tag id as --ref pins the commit it points to, not the tag object.
expect 0 "sync: annotated tag as --ref" "provenance OK" -- \
  "$M/tool/sync_crypto_registry.sh" --git-dir "$UPGIT" --ref "$TAG1"
expect 0 "sync: the lock pins the tag's commit" "^# upstream-commit: $C1\$" -- cat "$VDIR/UPSTREAM.lock"

# (p) provenance in --check: the pin must be on the lock's branch.
fresh_mobile
expect 0 "p: pin on the allowed branch (strict)" "provenance OK.*refs/heads/main" -- check --require-pin-source --git-dir "$UPGIT"
expect fail "p: --check --branch" "--branch was removed" -- check --branch main
pin_to "$C3" main
expect 0 "p: content of C3 alone is fine (--no-upstream)" "integrity OK" -- check --no-upstream
expect fail "p: pin on another branch only, explicit git dir (plain)" "is not on refs/heads/main" -- \
  check --git-dir "$UPGIT"
expect fail "p: pin on another branch only, explicit git dir (strict)" "cannot prove" -- \
  check --require-pin-source --git-dir "$UPGIT"
# An implicit git dir that cannot prove it falls through to GitHub.
expect fail "p: pin on another branch only, REDPANDAJ_GIT_DIR, no API (strict)" "cannot verify that the pin" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
expect 0 "p: pin on another branch only, REDPANDAJ_GIT_DIR, no API (plain): NOTICE" "NOTICE — provenance NOT verified" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" "$M/tool/sync_crypto_registry.sh" --check
canned_compare main "$C3" diverged
expect fail "p: ... and GitHub says diverged (plain)" "compares it as 'diverged'" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" REDPANDAJ_API_BASE="file://$API_DIR" "$M/tool/sync_crypto_registry.sh" --check
# The lock names the branch that carries the pin, but it is not on the
# allowlist: rejected, although the git dir would prove it.
pin_to "$C3" "$FB"
expect fail "p: same pin, lock names its branch $FB (strict)" "upstream-branch '$FB' is not an allowed redpandaj branch" -- \
  check --require-pin-source --git-dir "$UPGIT"
pin_to "$C1" main
expect fail "p: git dir has the pin but not the branch, explicit" "neither refs/heads/main nor refs/remotes/origin/main" -- \
  check --git-dir "$NOBR"
pin_to "$D" main
expect fail "p: dangling pin, explicit git dir (plain)" "not on refs/heads/main" -- check --git-dir "$UPGIT"
# A normal clone: the branch exists only as refs/remotes/origin/<branch>
# (upstream has 'elsewhere' checked out, so the clone's local branch is that).
CLONE="$TMP/clone"
git clone -q "$UP" "$CLONE"
git -C "$CLONE" rev-parse --verify --quiet refs/heads/main >/dev/null && { echo "setup: clone has a local main branch" >&2; exit 1; }
pin_to "$C1" main
expect 0 "p: branch only as refs/remotes/origin/<branch>" "provenance OK.*refs/remotes/origin/main" -- \
  check --require-pin-source --git-dir "$CLONE/.git"

# (t) the pin must be a commit object (a tag or tree id is not).
fresh_mobile
set_lock "$TAG1"
expect fail "t: annotated tag id as pin (plain)" "is a tag object.*not a commit" -- check --git-dir "$UPGIT"
expect fail "t: annotated tag id as pin, REDPANDAJ_GIT_DIR" "is a tag object.*not a commit" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" "$M/tool/sync_crypto_registry.sh" --check
set_lock "$TREE1"
expect fail "t: tree id as pin" "is a tree object.*not a commit" -- check --git-dir "$UPGIT"

# Lock without the branch line.
fresh_mobile
sed -i.bak '/^# upstream-branch:/d' "$VDIR/UPSTREAM.lock"
expect fail "lock: no upstream-branch line" "no valid '# upstream-branch" -- check --git-dir "$UPGIT"

# (g) provenance over the GitHub compare API (content over raw).
fresh_mobile
mkdir -p "$RAWDIR/$C1/$(dirname "$REG_PATH")"
cp "$TMP/c1.json" "$RAWDIR/$C1/$REG_PATH"
for st in behind identical; do
  canned_compare main "$C1" "$st"
  API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "g: compare status $st (strict)" "provenance OK.*: $st" -- \
    check --require-pin-source
done
for st in ahead diverged; do
  canned_compare main "$C1" "$st"
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: compare status $st (strict)" "compares it as '$st'" -- \
    check --require-pin-source
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: compare status $st (plain)" "compares it as '$st'" -- \
    check
done
# GitHub resolved the pin to another commit (e.g. a tag peeled): the merge
# base is not the pin.
for st in behind identical; do
  canned_compare main "$C1" "$st" "$C0"
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: $st, merge base is not the pin (strict)" "merge base $C0 instead of the pin" -- \
    check --require-pin-source
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: $st, merge base is not the pin (plain)" "merge base $C0 instead of the pin" -- \
    check
done
printf '{"status": "behind", "commits": [{"sha": "%s"}]}\n' "$C1" > "$API_DIR/compare/main...$C1"
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: behind without merge_base_commit (strict)" "no merge_base_commit.sha" -- \
  check --require-pin-source
API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "g: behind without merge_base_commit (plain): NOTICE" "NOTICE — provenance NOT verified" -- \
  check
printf '{"status": "identical", "merge_base_commit": "%s"}\n' "$C1" > "$API_DIR/compare/main...$C1"
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: merge_base_commit not an object (strict)" "no merge_base_commit.sha" -- \
  check --require-pin-source
printf '<html>rate limited</html>\n' > "$API_DIR/compare/main...$C1"
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: answer is not JSON (strict)" "not JSON" -- check --require-pin-source
printf '{"message": "Not Found"}\n' > "$API_DIR/compare/main...$C1"
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "g: answer without status (strict)" "no compare status" -- check --require-pin-source
API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "g: answer without status (plain): NOTICE" "NOTICE — provenance NOT verified" -- check
rm -f "$API_DIR/compare/main...$C1"
RAW="file://$RAWDIR" expect fail "g: API unreachable (strict)" "cannot verify that the pin" -- check --require-pin-source
RAW="file://$RAWDIR" expect 0 "g: API unreachable (plain): NOTICE" "NOTICE — provenance NOT verified" -- check

# (w) the branch allowlist: only main; never a name
# that git or GitHub could read as an object id or revision expression.
fresh_mobile
mkdir -p "$RAWDIR/$C1/$(dirname "$REG_PATH")"
cp "$TMP/c1.json" "$RAWDIR/$C1/$REG_PATH"
SHA40="$C1"
for bad in evil "$SHA40" "${SHA40:0:7}" HEAD; do
  # The lock alone names the branch (and GitHub would call the pin identical
  # to itself): rejected before any source is asked, plain and strict.
  canned_compare "$bad" "$C1" identical
  pin_to "$C1" "$bad"
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "w: lock branch '$bad' (plain)" "upstream-branch '$bad' is not" -- check
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "w: lock branch '$bad' (strict)" "upstream-branch '$bad' is not" -- \
    check --require-pin-source
  expect fail "w: lock branch '$bad', explicit git dir" "upstream-branch '$bad' is not" -- check --git-dir "$UPGIT"
done
# Revision expressions in the lock are rejected by shape.
fresh_mobile
for bad in 'main~0' 'main^' 'x:y' 'a..b'; do
  pin_to "$C1" "$bad"
  expect fail "w: lock branch '$bad'" "is not a plain branch name" -- check --git-dir "$UPGIT"
done
# The shape check holds even for names someone adds to the allowlist.
sed -i.bak 's/^ALLOWED_BRANCHES=(main)$/ALLOWED_BRANCHES=(main HEAD '"$SHA40"' 0123abc)/' "$M/tool/sync_crypto_registry.sh"
grep -q "^ALLOWED_BRANCHES=(main HEAD $SHA40 0123abc)\$" "$M/tool/sync_crypto_registry.sh" \
  || { echo "setup: could not extend ALLOWED_BRANCHES in the copy" >&2; exit 1; }
for bad in HEAD "$SHA40" 0123abc; do
  pin_to "$C1" "$bad"
  expect fail "w: '$bad' on the allowlist is still rejected (check)" "is not a plain branch name" -- check --git-dir "$UPGIT"
done
# main works (git dir and GitHub paths); a feature branch does not, even
# when the git dir or GitHub would prove the pin is on it.
fresh_mobile
expect 0 "w: main, git dir (strict)" "provenance OK.*'main'" -- check --require-pin-source --git-dir "$UPGIT"
canned_compare main "$C1" behind
API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "w: main, GitHub (strict)" "provenance OK.*'main'.*merge base = pin" -- \
  check --require-pin-source
pin_to "$C1" "$FB"
expect fail "w: $FB, git dir (strict)" "upstream-branch '$FB' is not an allowed" -- check --require-pin-source --git-dir "$UPGIT"
canned_compare "$FB" "$C1" behind
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "w: $FB, GitHub (strict)" "upstream-branch '$FB' is not an allowed" -- \
  check --require-pin-source

# (f) freshness: the vendored file must be the registry at the tip of main,
# and the pin the commit that last changed it there.
fresh_mobile
mkdir -p "$RAWDIR/$C1/$(dirname "$REG_PATH")"
cp "$TMP/c1.json" "$RAWDIR/$C1/$REG_PATH"
canned_compare main "$C1" behind
canned_tip "$C1"
expect 0 "f: tip equal, explicit git dir (strict)" "freshness OK.*refs/heads/main" -- check --require-pin-source --git-dir "$UPGIT"
expect 0 "f: tip equal, REDPANDAJ_GIT_DIR (strict)" "freshness OK.*refs/heads/main" -- \
  env REDPANDAJ_GIT_DIR="$UPGIT" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "f: tip equal, GitHub (strict)" "freshness OK.*file://.*/main/" -- \
  check --require-pin-source
# Clones whose main moved on after the pin C1.
# NEW: main C1b-C4, C4 changes the file.
# REV: main C1b-C5-C6, C5 changes the file, C6 changes it back to C1's.
# DEL: main C1b-C7, C7 deletes the file.
# STALE: a mirror whose main still is C0 (fetched before the pin).
mk_moved() {
  local dir="$TMP/$1"
  git clone -q "$UP" "$dir"
  g -C "$dir" checkout -q -B main origin/main
}
mk_moved upnew
printf '{"formatVersion": 1, "x": "four"}\n' > "$TMP/upnew/$REG_PATH"
g -C "$TMP/upnew" commit -q -am c4
C4="$(g -C "$TMP/upnew" rev-parse HEAD)"
mk_moved uprev
printf '{"formatVersion": 1, "x": "five"}\n' > "$TMP/uprev/$REG_PATH"
g -C "$TMP/uprev" commit -q -am c5
cp "$TMP/c1.json" "$TMP/uprev/$REG_PATH"
g -C "$TMP/uprev" commit -q -am c6
C6="$(g -C "$TMP/uprev" rev-parse HEAD)"
mk_moved updel
g -C "$TMP/updel" rm -q "$REG_PATH"
g -C "$TMP/updel" commit -q -m c7
STALE="$TMP/upstale"
git clone -q --mirror "$UPGIT" "$STALE"
git --git-dir="$STALE" update-ref refs/heads/main "$C0"
for mode in strict plain; do
  opt=(); [ "$mode" = strict ] && opt=(--require-pin-source)
  expect fail "f: tip changed after the pin, explicit git dir ($mode)" \
    "not the latest registry on redpandaj main.*" -- check "${opt[@]}" --git-dir "$TMP/upnew/.git"
  expect fail "f: tip changed after the pin, REDPANDAJ_GIT_DIR ($mode)" "not the latest registry on redpandaj main" -- \
    env REDPANDAJ_GIT_DIR="$TMP/upnew/.git" REDPANDAJ_RAW_BASE="$NO_NET" "$M/tool/sync_crypto_registry.sh" --check "${opt[@]}"
  expect fail "f: tip changed after the pin, message names the re-sync" "re-sync with tool/sync_crypto_registry.sh --ref $C4" -- \
    check "${opt[@]}" --git-dir "$TMP/upnew/.git"
  expect fail "f: content equal, pin is not the last change, explicit git dir ($mode)" \
    "is not the commit that last changed .* \\($C6" -- check "${opt[@]}" --git-dir "$TMP/uprev/.git"
  expect fail "f: main has no registry any more ($mode)" "has no $REG_PATH any more" -- \
    check "${opt[@]}" --git-dir "$TMP/updel/.git"
done
# GitHub: tip changed (content known) fails in both modes; same content but
# another last change, too.
g -C "$TMP/upnew" show "$C4:$REG_PATH" > "$TMP/c4.json"
cp "$TMP/c4.json" "$RAWDIR/main/$REG_PATH"
printf '[{"sha": "%s"}]\n' "$C4" > "$API_DIR/commits"
for mode in strict plain; do
  opt=(); [ "$mode" = strict ] && opt=(--require-pin-source)
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "f: tip changed after the pin, GitHub ($mode)" \
    "not the latest registry on redpandaj main" -- check "${opt[@]}"
done
canned_tip "$C1" "$C6"
for mode in strict plain; do
  opt=(); [ "$mode" = strict ] && opt=(--require-pin-source)
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "f: content equal, another last change, GitHub ($mode)" \
    "is not the commit that last changed" -- check "${opt[@]}"
done
canned_tip "$C1"
# An implicit git dir whose main does not contain the pin falls through to
# GitHub (pin content and provenance too: the mirror has C1 but main = C0).
API="file://$API_DIR" expect 0 "f: stale REDPANDAJ_GIT_DIR falls through to GitHub (strict)" "freshness OK.*file://" -- \
  env REDPANDAJ_GIT_DIR="$STALE" REDPANDAJ_RAW_BASE="file://$RAWDIR" REDPANDAJ_API_BASE="file://$API_DIR" \
  "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
# Tip unreachable (raw serves the pin, not main): strict red, plain notice.
mv "$RAWDIR/main" "$TMP/raw-main.off"
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "f: tip unreachable (strict)" \
  "cannot verify that the vendored registry is the latest" -- check --require-pin-source
API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "f: tip unreachable (plain): NOTICE" "NOTICE — freshness NOT verified" -- check
mv "$TMP/raw-main.off" "$RAWDIR/main"
# Content equal, but the last change is unknown: strict red, plain notice.
for answer in '[]' '{"message": "Not Found"}' '[{"sha": 42}]'; do
  printf '%s\n' "$answer" > "$API_DIR/commits"
  API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "f: commits answer '$answer' (strict)" \
    "last changed it there is unknown" -- check --require-pin-source
  API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "f: commits answer '$answer' (plain): NOTICE" \
    "NOTICE — freshness only half verified" -- check
done
rm -f "$API_DIR/commits"
API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "f: commits API unreachable (strict)" \
  "last changed it there is unknown" -- check --require-pin-source
canned_tip "$C1"

# (j) JSON parsers: availability is decided up front; a malformed answer is
# reported as such by every parser, never as a missing parser.
for p in "${PARSERS[@]}"; do
  canned_compare main "$C1" behind
  canned_tip "$C1"
  API="file://$API_DIR" RAW="file://$RAWDIR" expect 0 "j: $p reads good answers (strict)" "freshness OK" -- \
    env REDPANDAJ_JSON_PARSER="$p" REDPANDAJ_API_BASE="file://$API_DIR" REDPANDAJ_RAW_BASE="file://$RAWDIR" \
    "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
  for bad in '<html>rate limited</html>' '{"status": "behind",' ''; do
    printf '%s\n' "$bad" > "$API_DIR/compare/main...$C1"
    API="file://$API_DIR" RAW="file://$RAWDIR" expect fail "j: $p, malformed compare answer '$bad' (strict)" \
      "the answer is not JSON|no compare status" -- \
      env REDPANDAJ_JSON_PARSER="$p" REDPANDAJ_API_BASE="file://$API_DIR" REDPANDAJ_RAW_BASE="file://$RAWDIR" \
      "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
    printf '%s\n' "$bad" > "$API_DIR/commits"
    canned_compare main "$C1" behind
    expect fail "j: $p, malformed commits answer '$bad' (strict)" \
      "commits\\?sha=main.*(the answer is not JSON|no commit sha)" -- \
      env REDPANDAJ_JSON_PARSER="$p" REDPANDAJ_API_BASE="file://$API_DIR" REDPANDAJ_RAW_BASE="file://$RAWDIR" \
      "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
    canned_tip "$C1"
  done
  printf '<html>rate limited</html>\n' > "$API_DIR/compare/main...$C1"
  expect fail "j: $p, HTML compare answer says 'not JSON' (strict)" "compare/main\\.\\.\\.$C1: the answer is not JSON" -- \
    env REDPANDAJ_JSON_PARSER="$p" REDPANDAJ_API_BASE="file://$API_DIR" REDPANDAJ_RAW_BASE="file://$RAWDIR" \
    "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
done
canned_compare main "$C1" behind
expect fail "j: no parser (strict)" "neither jq nor python3" -- \
  env REDPANDAJ_JSON_PARSER=none REDPANDAJ_API_BASE="file://$API_DIR" REDPANDAJ_RAW_BASE="file://$RAWDIR" \
  "$M/tool/sync_crypto_registry.sh" --check --require-pin-source
expect 0 "j: no parser (plain): NOTICE" "neither jq nor python3 to read the answer" -- \
  env REDPANDAJ_JSON_PARSER=none REDPANDAJ_API_BASE="file://$API_DIR" REDPANDAJ_RAW_BASE="file://$RAWDIR" \
  "$M/tool/sync_crypto_registry.sh" --check
expect fail "j: unknown REDPANDAJ_JSON_PARSER" "must be jq, python3 or none" -- \
  env REDPANDAJ_JSON_PARSER=perl "$M/tool/sync_crypto_registry.sh" --check --no-upstream

echo
if [ "$FAILED" -ne 0 ]; then
  echo "sync_crypto_registry tests: $FAILED FAILED, $PASSED passed"
  exit 1
fi
echo "sync_crypto_registry tests: $PASSED passed"

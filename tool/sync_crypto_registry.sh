#!/usr/bin/env bash
# Vendor the crypto registry from redpandaj into the Dart light client.
#
# redpandaj generates `src/main/resources/crypto-registry.json` from
# `im.redpanda.crypto.suite.StandardSuites` (MS-CA spec §2). The copy under
# `packages/redpanda_light_client/crypto-registry/` is a vendored artefact,
# never edited by hand; `test/crypto_core/registry_mirror_test.dart` compares
# the Dart registry (`lib/src/crypto/suite/`) with it. Same pattern as
# tool/sync_protos.sh, for one file.
#
# The pin: crypto-registry/UPSTREAM.lock records the redpandaj commit the
# file was read from (`upstream-commit`, always a commit object: the commit
# that last changed the file, see "Sync" below) and the redpandaj branch it
# must belong to (`upstream-branch`, always `main`). --check verifies that the
# pin is on main (provenance), so a commit of an unmerged branch or of a fork
# cannot be pinned, and that the vendored file is the LATEST registry on main
# (freshness), so neither an old ancestor of main nor a pin that main has
# moved past passes. redpandaj merges with merge commits, so a branch commit
# stays on main after its branch is merged (a squash merge would orphan it).
#
# Freshness is the same policy as the vendored protos
# (`tool/sync_protos.sh --check --ref main` in CI): a registry change merged
# on redpandaj main turns mobile CI red until it is re-synced here. That is
# intended: change the registry in Java first, then re-sync and adapt the Dart
# rows.
#
# Allowed branches: the lock is changed by the same PR it guards, so its
# branch name is not trusted. --check accepts only the names in
# ALLOWED_BRANCHES below, today only `main`; a sync always writes `main`.
# Changing that list is a reviewed change of this script. Independently of
# the list, a name that looks like an object id (7-40 hex digits), `HEAD`, or
# contains `..`, `~`, `^` or `:` is rejected: GitHub's compare API takes any
# commit-ish as base, and a pin compared with itself is always "identical".
# (The former `--branch NAME` option is gone: its only accepted value was
# `main`, the default.)
#
# Usage:
#   tool/sync_crypto_registry.sh                        # sync from a local redpandaj checkout
#   tool/sync_crypto_registry.sh --source DIR           # ... from an explicit checkout
#   tool/sync_crypto_registry.sh --ref REF              # ... from GitHub at tag/branch/commit REF (gh)
#   tool/sync_crypto_registry.sh --git-dir PATH --ref REF
#                                                       # ... from a local git dir (bare repo or
#                                                       #     .git) at REF, no working tree needed
#   tool/sync_crypto_registry.sh --check                # verify, write nothing (pre-push)
#   tool/sync_crypto_registry.sh --check --require-pin-source
#                                                       # verify; fail if anything cannot be read (CI)
#   tool/sync_crypto_registry.sh --check --git-dir PATH # ... read pin and main from this git dir
#   tool/sync_crypto_registry.sh --check --no-upstream  # only the offline integrity check
#
# Sync source resolution order:
#   --git-dir PATH (at --ref, default main)  >  --ref REF (GitHub)  >
#   --source DIR  >  $REDPANDAJ_DIR  >  <repo>/../redpandaj  >  GitHub (main)
# Sync: REF (or the checkout's HEAD) must be on main (provenance, checked
# before anything is written). The lock then pins the commit that last
# changed the file at or before REF (`git log -1 REF -- <path>`, on GitHub
# the commits API through gh), so `--ref main` pins the latest registry
# change on main, which is what --check demands.
#
# --check runs four checks:
#   (A) integrity — the vendored file still hashes to UPSTREAM.lock. Offline,
#       always runs. Catches a hand-edit of either file and an interrupted sync.
#   (B) pin content — the vendored file is byte for byte the file AT THE
#       PINNED COMMIT of the lock (never a branch tip, never a work tree).
#       Catches a vendored file and lock changed together, and a pin that does
#       not carry the file. Sources, in this order:
#         1. a local git dir that contains the pin commit: --git-dir PATH,
#            $REDPANDAJ_GIT_DIR, <repo>/../redpandaj/.git (the object at the
#            pin is read, so the checkout may be on any branch). An explicit
#            --git-dir that does not exist, is no git dir or lacks the pin
#            commit fails the check (as it fails a sync); the implicit ones
#            ($REDPANDAJ_GIT_DIR, ../redpandaj) are skipped then, not a pass;
#         2. GitHub without a token:
#            ${REDPANDAJ_RAW_BASE:-https://raw.githubusercontent.com/redPanda-project/redpandaj}/<pin>/<path>
#            via curl (REDPANDAJ_RAW_BASE may be a file:// URL, for tests).
#       If no source delivers the file: plain --check prints a notice and
#       passes on integrity alone (offline developers; (C) and (D) are not
#       run); --require-pin-source fails (CI). --no-upstream skips (B)-(D).
#       --ref and --source select what a sync writes and are rejected with
#       --check (which reads pin and branch from the lock).
#   (C) provenance — the pin is a commit of redpandaj's history: equal to or
#       an ancestor of the `upstream-branch` of the lock. Sources, in order:
#         1. a local git dir that has refs/heads/<branch> or
#            refs/remotes/origin/<branch>: `git merge-base --is-ancestor`.
#            The same git dirs as in (B). An explicit --git-dir that cannot
#            prove it (branch missing, or the pin is not on it) fails; an
#            implicit one is skipped;
#         2. the GitHub REST API:
#            ${REDPANDAJ_API_BASE:-https://api.github.com/repos/redPanda-project/redpandaj}/compare/<branch>...<pin>
#            must report "status": "behind" or "identical" AND
#            "merge_base_commit": {"sha": <pin>} (for base...head =
#            branch...pin, the merge base of an ancestor-or-equal pin is the
#            pin itself; a tag id or any other commit-ish GitHub peels would
#            give another sha, so this also proves the pin is a commit).
#            "ahead", "diverged" or another merge base fails in every mode;
#            an answer without the merge base proves nothing.
#       If no source can tell: plain --check prints a notice and goes on;
#       --require-pin-source fails.
#   (D) freshness — the vendored file equals the file at the TIP of redpandaj
#       main, and the pin is the commit that last changed it on main. Sources,
#       in the same order and with the same strict/plain rules as (B):
#         1. a local git dir whose refs/heads/main or refs/remotes/origin/main
#            contains the pin: the file at that ref and
#            `git log -1 --format=%H <ref> -- <path>`. An explicit --git-dir
#            without such a ref fails; an implicit one (also one whose main
#            was not fetched since the pin) is skipped;
#         2. GitHub: ${REDPANDAJ_RAW_BASE}/main/<path> for the content (no
#            token) and
#            ${REDPANDAJ_API_BASE}/commits?sha=main&path=<path>&per_page=1
#            for the last change.
#       A different file at the tip, or another last-change commit, fails in
#       every mode (the content is known): re-sync with
#       `tool/sync_crypto_registry.sh --ref <that commit>`. If no source can
#       tell: plain --check prints a notice and passes; --require-pin-source
#       fails.
#   GitHub API calls ((C), (D)) send `Authorization: Bearer $GITHUB_TOKEN`
#   only if that variable is set (CI passes the workflow's own github.token
#   against the rate limit). Answers are read with jq, else python3 (decided
#   up front with `command -v`; REDPANDAJ_JSON_PARSER=jq|python3|none forces
#   one, for tests); an answer the parser rejects is a malformed answer, never
#   a pass. REDPANDAJ_API_BASE may be a file:// URL, for tests (curl drops
#   the query string there).
#   A sync verifies (C) before it writes: in the git dir it reads from
#   (--git-dir, or the checkout's .git), or over the GitHub API for --ref;
#   if that fails, nothing is written.
#
# Every git command against redpandaj runs with --no-replace-objects: a local
# refs/replace object must not substitute other content for the pinned commit.
# The pin must be a commit object, never a tag or tree id: in a git dir
# `git cat-file -t` = commit, on GitHub the compare's merge base = the pin.
#
# Tests: tool/test_sync_crypto_registry.sh (offline, throw-away repos).
#
# After a sync that changed the file, run the mirror test and adapt
# `lib/src/crypto/suite/standard_suites.dart` to what it reports:
#   (cd packages/redpanda_light_client && flutter test test/crypto_core/registry_mirror_test.dart)
set -euo pipefail

REPO="redPanda-project/redpandaj"
UPSTREAM_PATH="src/main/resources/crypto-registry.json"
FILE="crypto-registry.json"

CHECK_ONLY=0
SKIP_UPSTREAM=0
REQUIRE_PIN_SOURCE=0
SOURCE_DIR=""
GIT_DIR_SOURCE=""
REF=""
# A sync always pins on main; --check reads the branch from the lock.
BRANCH=main
FRESH_BRANCH=main

die() { echo "sync_crypto_registry: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --check)       CHECK_ONLY=1 ;;
    --no-upstream) SKIP_UPSTREAM=1 ;;
    --require-pin-source) REQUIRE_PIN_SOURCE=1 ;;
    --source)      shift; [ $# -gt 0 ] || die "--source needs a directory"; SOURCE_DIR="$1" ;;
    --git-dir)     shift; [ $# -gt 0 ] || die "--git-dir needs a path"; GIT_DIR_SOURCE="$1" ;;
    --ref)         shift; [ $# -gt 0 ] || die "--ref needs a git ref"; REF="$1" ;;
    --branch)      die "--branch was removed: the only allowed redpandaj branch is main, which a sync always uses.
     The allowlist is ALLOWED_BRANCHES in tool/sync_crypto_registry.sh; changing it is a reviewed change of that script." ;;
    -h|--help)     sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//; /^set -euo/d'; exit 0 ;;
    *)             die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done
[ -z "$GIT_DIR_SOURCE" ] || [ -z "$SOURCE_DIR" ] || die "--git-dir and --source exclude each other"
if [ "$CHECK_ONLY" -eq 1 ]; then
  # --check compares with the pinned commit of the lock, never with a ref or
  # a work tree; options that name one would be silently ignored.
  [ -z "$REF$SOURCE_DIR" ] || die "--check compares with the commit pinned in UPSTREAM.lock; --ref and --source select a sync source and are not valid with --check (use --git-dir PATH to name where the pin is read from)"
  if [ "$SKIP_UPSTREAM" -eq 1 ]; then
    [ -z "$GIT_DIR_SOURCE" ] || die "--no-upstream excludes --git-dir (it would ignore the named source)"
    [ "$REQUIRE_PIN_SOURCE" -eq 0 ] || die "--no-upstream and --require-pin-source contradict each other"
  fi
else
  [ "$SKIP_UPSTREAM" -eq 0 ] || die "--no-upstream is only valid with --check (without --check this would be a sync, which needs an upstream)"
  [ "$REQUIRE_PIN_SOURCE" -eq 0 ] || die "--require-pin-source is only valid with --check"
fi

# The redpandaj branches a pin may be on. The lock names one of them, but the
# lock is part of the PR under review; this list is not. Changing it is a
# reviewed change of this script.
ALLOWED_BRANCHES=(main)

# A plain branch name: it goes into a ref name and a URL path. Never a name
# that git or GitHub could read as an object id or a revision expression,
# even if it were added to ALLOWED_BRANCHES.
valid_branch() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._/-]*$' || return 1
  printf '%s' "$1" | grep -Eq '^[0-9A-Fa-f]{7,40}$' && return 1
  [ "$1" != HEAD ] || return 1
  case "$1" in *..*|*'~'*|*'^'*|*:*) return 1 ;; esac
  return 0
}

# Dies unless $1 (named by $2) is a plain branch name on ALLOWED_BRANCHES.
require_allowed_branch() {
  local b
  valid_branch "$1" || die "$2 '$1' is not a plain branch name (no object id, no HEAD, no '..', '~', '^' or ':')"
  for b in "${ALLOWED_BRANCHES[@]}"; do
    [ "$1" = "$b" ] && return 0
  done
  die "$2 '$1' is not an allowed redpandaj branch (allowed: ${ALLOWED_BRANCHES[*]}).
     The allowlist is ALLOWED_BRANCHES in tool/sync_crypto_registry.sh; changing it is a reviewed change of that script."
}
require_allowed_branch "$BRANCH" "the sync branch"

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
VENDOR_DIR="$REPO_ROOT/packages/redpanda_light_client/crypto-registry"
VENDORED="$VENDOR_DIR/$FILE"
LOCK="$VENDOR_DIR/UPSTREAM.lock"

# GNU coreutils ships `sha256sum`, macOS only `shasum` (see sync_protos.sh).
if command -v sha256sum >/dev/null 2>&1; then
  sha256_of() { sha256sum "$@"; }
elif command -v shasum >/dev/null 2>&1; then
  sha256_of() { shasum -a 256 "$@"; }
else
  die "neither sha256sum nor shasum found — cannot hash the vendored registry"
fi
vendored_hash() { (cd "$VENDOR_DIR" && sha256_of "$FILE" | awk '{print $1}'); }

# --- (A) integrity: vendored file vs. the checked-in hash --------------------
check_integrity() {
  [ -f "$LOCK" ] || die "missing $LOCK — run tool/sync_crypto_registry.sh to create it"
  [ -f "$VENDORED" ] || die "missing $VENDORED — run tool/sync_crypto_registry.sh"
  local listed expected actual
  listed="$(awk '/^#/ { next } NF >= 2 { print $2 }' "$LOCK")"
  [ "$listed" = "$FILE" ] || die "UPSTREAM.lock must list exactly $FILE (lists: ${listed:-nothing})"
  expected="$(awk -v want="$FILE" '/^#/ { next } NF >= 2 && $2 == want { print $1; exit }' "$LOCK")"
  actual="$(vendored_hash)"
  [ "$actual" = "$expected" ] || die "$FILE and UPSTREAM.lock disagree (one of them was edited by hand or a sync was interrupted) — re-run the sync
     (lock says $expected, file is $actual; sync: tool/sync_crypto_registry.sh).
     The registry is generated by $REPO; change it there, never here."
  echo "crypto-registry: integrity OK ($FILE matches UPSTREAM.lock)"
}

# --- source resolution ------------------------------------------------------
STAGE=""
# Must return 0: this runs as the EXIT trap, whose status can override the
# script's own exit code.
cleanup() { [ -n "$STAGE" ] && rm -rf "$STAGE"; return 0; }
trap cleanup EXIT

SOURCE_DESC=""
UPSTREAM_COMMIT=""
UPSTREAM_REF=""
SOURCE_DIRTY=0
SYNC_GIT_DIR=""   # the git dir a sync read from; empty for GitHub

stage_from_dir() {
  local dir="$1" sha
  [ -f "$dir/$UPSTREAM_PATH" ] || return 1
  STAGE="$(mktemp -d)"
  cp "$dir/$UPSTREAM_PATH" "$STAGE/$FILE"
  if sha="$(git --no-replace-objects -C "$dir" rev-parse HEAD 2>/dev/null)"; then
    # A detached HEAD has no branch name; "HEAD" would say nothing.
    UPSTREAM_REF="$(git --no-replace-objects -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null || echo '(detached)')"
    # Differs from HEAD (edited or untracked): HEAD would be a wrong pin.
    git --no-replace-objects -C "$dir" diff --quiet HEAD -- "$UPSTREAM_PATH" 2>/dev/null \
      && git --no-replace-objects -C "$dir" cat-file -e "HEAD:$UPSTREAM_PATH" 2>/dev/null || SOURCE_DIRTY=1
    UPSTREAM_COMMIT="$sha"
    SYNC_GIT_DIR="$(git --no-replace-objects -C "$dir" rev-parse --absolute-git-dir)"
    SOURCE_DESC="$dir @ ${sha:0:12} ($UPSTREAM_REF)"
    [ "$SOURCE_DIRTY" -eq 0 ] || SOURCE_DESC="$SOURCE_DESC DIRTY"
  else
    # No SHA to pin. Fine for --check (which only compares content), fatal for
    # a sync — see the guard before write_lock below.
    SOURCE_DESC="$dir (not a git checkout)"
  fi
  return 0
}

stage_from_git_dir() {
  local git_dir="$1" ref="${2:-main}" sha
  sha="$(git --no-replace-objects --git-dir="$git_dir" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null)" || return 1
  STAGE="$(mktemp -d)"
  git --no-replace-objects --git-dir="$git_dir" show "$sha:$UPSTREAM_PATH" > "$STAGE/$FILE" 2>/dev/null || return 1
  UPSTREAM_COMMIT="$sha"
  UPSTREAM_REF="$ref"
  SYNC_GIT_DIR="$git_dir"
  SOURCE_DESC="git-dir $git_dir @ ${sha:0:12} (ref $ref)"
  return 0
}

stage_from_github() {
  local ref="${1:-main}" sha
  command -v gh >/dev/null 2>&1 || return 1
  sha="$(gh api "repos/$REPO/commits/$ref" --jq .sha 2>/dev/null)" || return 1
  STAGE="$(mktemp -d)"
  gh api "repos/$REPO/contents/$UPSTREAM_PATH?ref=$sha" \
     -H 'Accept: application/vnd.github.raw' > "$STAGE/$FILE" 2>/dev/null || return 1
  UPSTREAM_COMMIT="$sha"
  UPSTREAM_REF="$ref"
  SOURCE_DESC="github:$REPO @ ${sha:0:12} (ref $ref)"
  return 0
}

# 0 = staged; 1 = no source reachable. Dies when an explicitly named source
# (--git-dir, --ref, --source) does not deliver the file.
resolve_source() {
  if [ -n "$GIT_DIR_SOURCE" ]; then
    stage_from_git_dir "$GIT_DIR_SOURCE" "$REF" && return 0
    die "cannot read $UPSTREAM_PATH at ref '${REF:-main}' from git dir $GIT_DIR_SOURCE"
  fi
  if [ -n "$REF" ]; then
    stage_from_github "$REF" && return 0
    die "cannot fetch $UPSTREAM_PATH from $REPO at ref '$REF' (not on that ref yet, network down, or gh missing / not authenticated — in CI set GH_TOKEN)"
  fi
  local candidates=() c
  [ -n "$SOURCE_DIR" ] && candidates+=("$SOURCE_DIR")
  [ -n "${REDPANDAJ_DIR:-}" ] && candidates+=("$REDPANDAJ_DIR")
  candidates+=("$REPO_ROOT/../redpandaj")
  for c in "${candidates[@]}"; do
    [ -d "$c" ] || continue
    stage_from_dir "$c" && return 0
  done
  [ -n "$SOURCE_DIR" ] && die "no $UPSTREAM_PATH under $SOURCE_DIR"
  stage_from_github main && return 0
  return 1
}

write_lock() {
  {
    echo "# Vendored crypto registry — DO NOT EDIT."
    echo "# Source of truth: $REPO $UPSTREAM_PATH"
    echo "#   (generated there from im.redpanda.crypto.suite.StandardSuites)"
    echo "# Sync: tool/sync_crypto_registry.sh   Verify: tool/sync_crypto_registry.sh --check"
    echo "# Mirror test: test/crypto_core/registry_mirror_test.dart"
    echo "# upstream-ref: $UPSTREAM_REF"
    echo "# upstream-commit: $UPSTREAM_COMMIT"
    echo "# upstream-branch: $BRANCH"
    echo "#   (--check verifies that upstream-commit is a commit on this redpandaj branch;"
    echo "#   the branch must be on the allowlist in tool/sync_crypto_registry.sh)"
    (cd "$VENDOR_DIR" && sha256_of "$FILE")
  } > "$LOCK"
}

# --- (B) pin content: vendored file vs. the file at the pinned commit -------
lock_pin() {
  local pin
  pin="$(awk '/^# upstream-commit:/ { print $3; exit }' "$LOCK")"
  printf '%s' "$pin" | grep -Eq '^[0-9a-f]{40}$' \
    || die "UPSTREAM.lock has no valid '# upstream-commit: <40 hex digits>' line (found: '${pin:-nothing}') — re-run the sync"
  printf '%s\n' "$pin"
}

lock_branch() {
  local branch
  branch="$(awk '/^# upstream-branch:/ { print $3; exit }' "$LOCK")"
  [ -n "$branch" ] || die "UPSTREAM.lock has no valid '# upstream-branch: <redpandaj branch>' line (found: nothing) — re-run the sync (it writes 'main', the only allowed branch)"
  require_allowed_branch "$branch" "UPSTREAM.lock upstream-branch"
  printf '%s\n' "$branch"
}

# Type of object $2 in git dir $1; empty if the git dir does not have it.
object_type() {
  git --no-replace-objects --git-dir="$1" cat-file -t "$2" 2>/dev/null || true
}

# Dies unless object $2 of git dir $1 is a commit (a tag or tree id is no pin).
require_commit() {
  local type
  type="$(object_type "$1" "$2")"
  [ "$type" = commit ] || die "the pin $2 is a ${type:-missing} object in git dir $1, not a commit — UPSTREAM.lock must pin a commit; re-run the sync"
}

PIN_REASONS=""
pin_reason() { PIN_REASONS="$PIN_REASONS
       - $*"; }

# Stages the file at commit $1 into $STAGE/$FILE. 0 = staged; 1 = no source
# could deliver it (reasons in PIN_REASONS). Dies when a git dir holds the pin
# but it is no commit, or the commit has no registry file: the lock pins a
# wrong object. Dies, too, when the explicit --git-dir does not exist, is no
# git dir or lacks the pin commit: a named source that cannot be read is
# never a pass.
stage_pin() {
  local pin="$1" gd candidates=() url err
  STAGE="$(mktemp -d)"
  if [ -n "$GIT_DIR_SOURCE" ]; then
    [ -e "$GIT_DIR_SOURCE" ] || die "--git-dir $GIT_DIR_SOURCE does not exist"
    git --no-replace-objects --git-dir="$GIT_DIR_SOURCE" rev-parse --git-dir >/dev/null 2>&1 \
      || die "--git-dir $GIT_DIR_SOURCE is not a git dir"
    [ -n "$(object_type "$GIT_DIR_SOURCE" "$pin")" ] \
      || die "--git-dir $GIT_DIR_SOURCE does not contain the pinned commit $pin (fetch it there, or drop --git-dir)"
    candidates+=("$GIT_DIR_SOURCE")
  fi
  [ -n "${REDPANDAJ_GIT_DIR:-}" ] && candidates+=("$REDPANDAJ_GIT_DIR")
  [ -e "$REPO_ROOT/../redpandaj/.git" ] && candidates+=("$REPO_ROOT/../redpandaj/.git")
  for gd in "${candidates[@]+"${candidates[@]}"}"; do
    if [ -z "$(object_type "$gd" "$pin")" ]; then
      pin_reason "git dir $gd does not contain commit $pin"
      continue
    fi
    require_commit "$gd" "$pin"
    git --no-replace-objects --git-dir="$gd" cat-file -e "$pin:$UPSTREAM_PATH" 2>/dev/null \
      || die "the pinned commit $pin has no $UPSTREAM_PATH (read from git dir $gd) — UPSTREAM.lock pins a wrong commit; re-run the sync"
    git --no-replace-objects --git-dir="$gd" show "$pin:$UPSTREAM_PATH" > "$STAGE/$FILE"
    SOURCE_DESC="git dir $gd at the pin ${pin:0:12}"
    return 0
  done
  if ! command -v curl >/dev/null 2>&1; then
    pin_reason "curl not found"
    return 1
  fi
  url="${REDPANDAJ_RAW_BASE:-https://raw.githubusercontent.com/$REPO}/$pin/$UPSTREAM_PATH"
  if err="$(curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 -o "$STAGE/$FILE" "$url" 2>&1)"; then
    SOURCE_DESC="$url"
    return 0
  fi
  pin_reason "$url: ${err:-curl failed}"
  return 1
}

# --- (C) provenance: the pin is on the allowed redpandaj branch -------------
PROV_REASONS=""
PROV_DESC=""
prov_reason() { PROV_REASONS="$PROV_REASONS
       - $*"; }

# 0 = git dir $1 proves that commit $2 is on branch $3 (refs/heads/<branch>
# or refs/remotes/origin/<branch>); 1 = it cannot (reason in PROV_REASONS).
# Dies when the git dir holds $2 as a non-commit object.
provenance_in_git_dir() {
  local gd="$1" pin="$2" branch="$3" ref seen=0
  if [ -z "$(object_type "$gd" "$pin")" ]; then
    prov_reason "git dir $gd does not contain commit $pin"
    return 1
  fi
  require_commit "$gd" "$pin"
  for ref in "refs/heads/$branch" "refs/remotes/origin/$branch"; do
    git --no-replace-objects --git-dir="$gd" rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1 || continue
    seen=1
    if git --no-replace-objects --git-dir="$gd" merge-base --is-ancestor "$pin" "$ref" 2>/dev/null; then
      PROV_DESC="git dir $gd: $ref contains the pin"
      return 0
    fi
    prov_reason "git dir $gd: $pin is not on $ref"
  done
  [ "$seen" -eq 1 ] || prov_reason "git dir $gd has neither refs/heads/$branch nor refs/remotes/origin/$branch"
  return 1
}

# The JSON parser for GitHub API answers, decided once by availability (never
# by a parser's exit code, which also signals malformed input).
# REDPANDAJ_JSON_PARSER=jq|python3|none forces one (tests).
case "${REDPANDAJ_JSON_PARSER:-}" in
  "")
    if command -v jq >/dev/null 2>&1; then JSON_PARSER=jq
    elif command -v python3 >/dev/null 2>&1; then JSON_PARSER=python3
    else JSON_PARSER=""; fi ;;
  jq|python3)
    command -v "$REDPANDAJ_JSON_PARSER" >/dev/null 2>&1 \
      || die "REDPANDAJ_JSON_PARSER=$REDPANDAJ_JSON_PARSER, but $REDPANDAJ_JSON_PARSER is not installed"
    JSON_PARSER="$REDPANDAJ_JSON_PARSER" ;;
  none) JSON_PARSER="" ;;
  *) die "REDPANDAJ_JSON_PARSER must be jq, python3 or none (got '$REDPANDAJ_JSON_PARSER')" ;;
esac

# Prints "<status> <merge base sha>" of the compare answer in the JSON file
# $1 (top level only; either may be empty). Non-zero = not JSON.
json_compare() {
  case "$JSON_PARSER" in
    jq)
      jq -r 'def s: if type == "string" then . else "" end;
        if type == "object" then
          "\(.status | s) \(.merge_base_commit | if type == "object" then (.sha | s) else "" end)"
        else " " end' "$1" ;;
    python3)
      python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
s = lambda v: v if isinstance(v, str) else ""
if not isinstance(d, dict):
    d = {}
mb = d.get("merge_base_commit")
print(s(d.get("status")), s(mb.get("sha")) if isinstance(mb, dict) else "")' "$1" ;;
    *) return 1 ;;
  esac
}

# Prints the sha of the first commit of the commits-API answer in the JSON
# file $1 (an array; empty if there is none). Non-zero = not JSON.
json_first_sha() {
  case "$JSON_PARSER" in
    jq)
      jq -r 'if type == "array" and length > 0 and (.[0] | type) == "object" and (.[0].sha | type) == "string"
        then .[0].sha else "" end' "$1" ;;
    python3)
      python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
ok = isinstance(d, list) and d and isinstance(d[0], dict) and isinstance(d[0].get("sha"), str)
print(d[0]["sha"] if ok else "")' "$1" ;;
    *) return 1 ;;
  esac
}

# GETs the GitHub API URL $1 into file $2. Sends `Authorization: Bearer
# $GITHUB_TOKEN` if set, through a curl config on stdin, not the command line
# (which other users of the machine can read). 0 = fetched; else the curl
# error is in API_ERR.
API_ERR=""
github_get() {
  local rc=0
  API_ERR="$(
    if [ -n "${GITHUB_TOKEN:-}" ]; then
      printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN"
    fi | curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 \
           -H 'Accept: application/vnd.github+json' -K - -o "$2" "$1" 2>&1
  )" || rc=$?
  [ -n "$API_ERR" ] || API_ERR="curl failed"
  return "$rc"
}

# 0 = GitHub's compare API says commit $1 is on branch $2 ("behind" or
# "identical", merge base = $1); 1 = no answer (reason in PROV_REASONS). Dies
# when GitHub says it is not ("ahead", "diverged", or another merge base).
provenance_from_github() {
  local pin="$1" branch="$2" url out answer status base
  if ! command -v curl >/dev/null 2>&1; then
    prov_reason "curl not found"
    return 1
  fi
  url="${REDPANDAJ_API_BASE:-https://api.github.com/repos/$REPO}/compare/$branch...$pin"
  if [ -z "$JSON_PARSER" ]; then
    prov_reason "$url: neither jq nor python3 to read the answer"
    return 1
  fi
  out="$(mktemp)"
  if ! github_get "$url" "$out"; then
    rm -f "$out"
    prov_reason "$url: $API_ERR"
    return 1
  fi
  if ! answer="$(json_compare "$out" 2>/dev/null)"; then
    rm -f "$out"
    prov_reason "$url: the answer is not JSON"
    return 1
  fi
  rm -f "$out"
  status="${answer%% *}"
  base="${answer#* }"
  case "$status" in
    behind|identical)
      # base...head = branch...pin: the merge base of a pin that is on the
      # branch is the pin itself. Another sha means GitHub resolved the pin
      # to something else (a tag peeled to its commit, say).
      if [ -z "$base" ]; then
        prov_reason "$url: '$status' but no merge_base_commit.sha in the answer"
        return 1
      fi
      [ "$base" = "$pin" ] || die "the pin $pin is not proven a commit on the redpandaj branch '$branch': GitHub compares it as '$status', but with the merge base $base instead of the pin itself.
     UPSTREAM.lock must pin a commit of '$branch'. Re-sync from one."
      PROV_DESC="GitHub compare $branch...${pin:0:12}: $status, merge base = pin"
      return 0 ;;
    ahead|diverged)
      die "the pin $pin is not on the redpandaj branch '$branch': GitHub compares it as '$status' (it would have to be 'behind' or 'identical').
     A commit of another branch or of a fork is no valid pin. Re-sync from a commit on '$branch' (tool/sync_crypto_registry.sh --ref main)." ;;
    *)
      prov_reason "$url: no compare status in the answer (got '${status}')"
      return 1 ;;
  esac
}

# --- (D) freshness: the vendored file is the latest registry on main --------
FRESH_REASONS=""
FRESH_DESC=""
TIP_LAST=""   # the commit that last changed the file on main, if known
fresh_reason() { FRESH_REASONS="$FRESH_REASONS
       - $*"; }

# 0 = git dir $1 has main (refs/heads/main or refs/remotes/origin/main)
# containing the pin $2: the file at that ref is staged as $STAGE/tip.json and
# TIP_LAST is set. 1 = it cannot (reason in FRESH_REASONS). Dies when main
# has no registry file any more.
tip_from_git_dir() {
  local gd="$1" pin="$2" ref seen=0
  for ref in "refs/heads/$FRESH_BRANCH" "refs/remotes/origin/$FRESH_BRANCH"; do
    git --no-replace-objects --git-dir="$gd" rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1 || continue
    seen=1
    if ! git --no-replace-objects --git-dir="$gd" merge-base --is-ancestor "$pin" "$ref" 2>/dev/null; then
      fresh_reason "git dir $gd: $ref does not contain the pin (not fetched since?)"
      continue
    fi
    git --no-replace-objects --git-dir="$gd" cat-file -e "$ref:$UPSTREAM_PATH" 2>/dev/null \
      || die "redpandaj $FRESH_BRANCH ($ref in git dir $gd) has no $UPSTREAM_PATH any more — the vendored registry cannot be the latest"
    git --no-replace-objects --git-dir="$gd" show "$ref:$UPSTREAM_PATH" > "$STAGE/tip.json"
    TIP_LAST="$(git --no-replace-objects --git-dir="$gd" log -1 --format=%H "$ref" -- "$UPSTREAM_PATH")"
    FRESH_DESC="git dir $gd, $ref"
    return 0
  done
  [ "$seen" -eq 1 ] || fresh_reason "git dir $gd has neither refs/heads/$FRESH_BRANCH nor refs/remotes/origin/$FRESH_BRANCH"
  return 1
}

# 0 = the file at the tip of main was fetched from GitHub (raw, no token) into
# $STAGE/tip.json; TIP_LAST is set from the commits API if that answered
# (else a reason is in FRESH_REASONS). 1 = the content could not be fetched.
tip_from_github() {
  local url api out sha err
  if ! command -v curl >/dev/null 2>&1; then
    fresh_reason "curl not found"
    return 1
  fi
  url="${REDPANDAJ_RAW_BASE:-https://raw.githubusercontent.com/$REPO}/$FRESH_BRANCH/$UPSTREAM_PATH"
  if ! err="$(curl -fsSL --connect-timeout 10 --max-time 60 --retry 2 -o "$STAGE/tip.json" "$url" 2>&1)"; then
    fresh_reason "$url: ${err:-curl failed}"
    return 1
  fi
  FRESH_DESC="$url"
  api="${REDPANDAJ_API_BASE:-https://api.github.com/repos/$REPO}/commits?sha=$FRESH_BRANCH&path=$UPSTREAM_PATH&per_page=1"
  if [ -z "$JSON_PARSER" ]; then
    fresh_reason "$api: neither jq nor python3 to read the answer"
    return 0
  fi
  out="$(mktemp)"
  if ! github_get "$api" "$out"; then
    rm -f "$out"
    fresh_reason "$api: $API_ERR"
    return 0
  fi
  if ! sha="$(json_first_sha "$out" 2>/dev/null)"; then
    rm -f "$out"
    fresh_reason "$api: the answer is not JSON"
    return 0
  fi
  rm -f "$out"
  if printf '%s' "$sha" | grep -Eq '^[0-9a-f]{40}$'; then
    TIP_LAST="$sha"
  else
    fresh_reason "$api: no commit sha in the answer (got '$sha')"
  fi
  return 0
}

# Non-strict: print a NOTICE (stderr) and go on. Strict: die.
not_verified() {
  if [ "$REQUIRE_PIN_SOURCE" -eq 1 ]; then die "$1"; fi
  echo "crypto-registry: NOTICE — $2" >&2
  echo "        CI verifies it (--require-pin-source)." >&2
}

if [ "$CHECK_ONLY" -eq 1 ]; then
  check_integrity
  if [ "$SKIP_UPSTREAM" -eq 1 ]; then
    echo "crypto-registry: pin-content, provenance and freshness checks skipped (--no-upstream)"
    exit 0
  fi
  PIN="$(lock_pin)"
  LOCK_BRANCH="$(lock_branch)"
  if ! stage_pin "$PIN"; then
    not_verified "cannot verify the vendored registry against pin $PIN: no source delivered $UPSTREAM_PATH at that commit:$PIN_REASONS
     (the pin must be on GitHub, on redpandaj branch '$LOCK_BRANCH', or pass --git-dir PATH)" \
      "pin content, provenance and freshness NOT verified: no source delivered $UPSTREAM_PATH at pin $PIN:$PIN_REASONS
        Integrity against UPSTREAM.lock passed."
    exit 0
  fi
  if ! cmp -s "$VENDORED" "$STAGE/$FILE"; then
    diff -u "$VENDORED" "$STAGE/$FILE" >&2 || true
    die "the vendored $FILE differs from the file at the pinned commit $PIN ($SOURCE_DESC):
     the vendored file and UPSTREAM.lock were changed together, or the pin is wrong.
     Fix: re-sync (tool/sync_crypto_registry.sh --ref main from GitHub, or --git-dir PATH --ref main from a local redpandaj), run the mirror test, commit."
  fi
  echo "crypto-registry: pin content OK ($FILE equals $UPSTREAM_PATH at $PIN, read from $SOURCE_DESC)"

  # (C) Explicit --git-dir: it must prove it. Implicit git dirs: first that
  # proves it wins. Then GitHub.
  if [ -n "$GIT_DIR_SOURCE" ]; then
    provenance_in_git_dir "$GIT_DIR_SOURCE" "$PIN" "$LOCK_BRANCH" \
      || die "--git-dir $GIT_DIR_SOURCE cannot prove that the pin $PIN is on the redpandaj branch '$LOCK_BRANCH':$PROV_REASONS
     (fetch that branch there, or re-sync from a commit on it)"
    proven=0
  else
    proven=1
    [ -n "${REDPANDAJ_GIT_DIR:-}" ] && provenance_in_git_dir "$REDPANDAJ_GIT_DIR" "$PIN" "$LOCK_BRANCH" && proven=0
    if [ "$proven" -ne 0 ] && [ -e "$REPO_ROOT/../redpandaj/.git" ]; then
      provenance_in_git_dir "$REPO_ROOT/../redpandaj/.git" "$PIN" "$LOCK_BRANCH" && proven=0
    fi
    if [ "$proven" -ne 0 ]; then
      provenance_from_github "$PIN" "$LOCK_BRANCH" && proven=0
    fi
  fi
  if [ "$proven" -eq 0 ]; then
    echo "crypto-registry: provenance OK ($PIN is on redpandaj branch '$LOCK_BRANCH'; $PROV_DESC)"
  else
    not_verified "cannot verify that the pin $PIN is on the redpandaj branch '$LOCK_BRANCH':$PROV_REASONS
     (the branch must be on GitHub, or pass --git-dir PATH with that branch)" \
      "provenance NOT verified (pin $PIN on redpandaj branch '$LOCK_BRANCH'):$PROV_REASONS"
  fi

  # (D) Same source order as (B): explicit --git-dir must tell; implicit git
  # dirs fall through; then GitHub.
  if [ -n "$GIT_DIR_SOURCE" ]; then
    tip_from_git_dir "$GIT_DIR_SOURCE" "$PIN" \
      || die "--git-dir $GIT_DIR_SOURCE cannot show the redpandaj $FRESH_BRANCH that the pin $PIN is on:$FRESH_REASONS
     (fetch $FRESH_BRANCH there, or drop --git-dir)"
    tipped=0
  else
    tipped=1
    [ -n "${REDPANDAJ_GIT_DIR:-}" ] && tip_from_git_dir "$REDPANDAJ_GIT_DIR" "$PIN" && tipped=0
    if [ "$tipped" -ne 0 ] && [ -e "$REPO_ROOT/../redpandaj/.git" ]; then
      tip_from_git_dir "$REPO_ROOT/../redpandaj/.git" "$PIN" && tipped=0
    fi
    if [ "$tipped" -ne 0 ]; then
      tip_from_github && tipped=0
    fi
  fi
  if [ "$tipped" -ne 0 ]; then
    not_verified "cannot verify that the vendored registry is the latest on redpandaj $FRESH_BRANCH:$FRESH_REASONS
     (pass --git-dir PATH with an up-to-date $FRESH_BRANCH, or check the network)" \
      "freshness NOT verified (is the vendored registry the latest on redpandaj $FRESH_BRANCH?):$FRESH_REASONS"
    exit 0
  fi
  if [ -n "$TIP_LAST" ]; then
    RESYNC="tool/sync_crypto_registry.sh --ref $TIP_LAST (GitHub, gh) or --git-dir PATH --ref $TIP_LAST"
  else
    RESYNC="tool/sync_crypto_registry.sh --ref <the commit that last changed $UPSTREAM_PATH on redpandaj $FRESH_BRANCH> (--ref $FRESH_BRANCH pins exactly that)"
  fi
  if ! cmp -s "$VENDORED" "$STAGE/tip.json"; then
    diff -u "$VENDORED" "$STAGE/tip.json" >&2 || true
    die "the vendored $FILE is not the latest registry on redpandaj $FRESH_BRANCH ($FRESH_DESC differs from the pin $PIN).
     A registry change on redpandaj $FRESH_BRANCH turns this check red until it is re-synced here (intended: Java first, then this repo).
     Fix: re-sync with $RESYNC, run the mirror test, adapt the Dart rows, commit."
  fi
  if [ -z "$TIP_LAST" ]; then
    not_verified "the vendored registry equals redpandaj $FRESH_BRANCH ($FRESH_DESC), but the commit that last changed it there is unknown:$FRESH_REASONS" \
      "freshness only half verified: the vendored registry equals redpandaj $FRESH_BRANCH ($FRESH_DESC), but whether the pin $PIN is the commit that last changed it there is unknown:$FRESH_REASONS"
    exit 0
  fi
  [ "$TIP_LAST" = "$PIN" ] || die "the pin $PIN is not the commit that last changed $UPSTREAM_PATH on redpandaj $FRESH_BRANCH ($TIP_LAST, per $FRESH_DESC);
     the content is equal, but the lock must pin the latest change.
     Fix: re-sync with $RESYNC."
  echo "crypto-registry: freshness OK ($FILE equals redpandaj $FRESH_BRANCH, read from $FRESH_DESC; the pin is the commit that last changed it there)"
  exit 0
fi

resolve_source || die "no registry source found (tried --source/\$REDPANDAJ_DIR/../redpandaj/GitHub main; see --help for --git-dir and --ref)"
# The lock pins the commit the file was read from; without one, or with a
# working-tree file that is not that commit's, the pin would be wrong.
[ -n "$UPSTREAM_COMMIT" ] || die "$SOURCE_DESC has no commit to pin.
     Use a real redpandaj clone, --git-dir PATH --ref REF, or --ref REF to fetch from GitHub."
[ "$SOURCE_DIRTY" -eq 0 ] || die "$UPSTREAM_PATH in $SOURCE_DESC is not the committed file — commit it there first."
# Provenance before anything is written: the requested commit must be on main.
if [ -n "$SYNC_GIT_DIR" ]; then
  provenance_in_git_dir "$SYNC_GIT_DIR" "$UPSTREAM_COMMIT" "$BRANCH" \
    || die "the commit $UPSTREAM_COMMIT ($SOURCE_DESC) is not on the redpandaj branch '$BRANCH':$PROV_REASONS
     (sync from a commit on '$BRANCH', e.g. --ref main; no other branch is allowed)"
else
  provenance_from_github "$UPSTREAM_COMMIT" "$BRANCH" \
    || die "cannot verify that $UPSTREAM_COMMIT ($SOURCE_DESC) is on the redpandaj branch '$BRANCH':$PROV_REASONS"
fi
echo "crypto-registry: provenance OK ($UPSTREAM_COMMIT is on redpandaj branch '$BRANCH'; $PROV_DESC)"
# The lock pins the commit that last changed the file at or before the
# requested one (same content, an ancestor, so also on main): --check
# demands that the pin is the last change on main.
if [ -n "$SYNC_GIT_DIR" ]; then
  LAST="$(git --no-replace-objects --git-dir="$SYNC_GIT_DIR" log -1 --format=%H "$UPSTREAM_COMMIT" -- "$UPSTREAM_PATH" 2>/dev/null || true)"
else
  LAST="$(gh api "repos/$REPO/commits?sha=$UPSTREAM_COMMIT&path=$UPSTREAM_PATH&per_page=1" --jq '.[0].sha' 2>/dev/null || true)"
fi
printf '%s' "$LAST" | grep -Eq '^[0-9a-f]{40}$' \
  || die "cannot tell which commit last changed $UPSTREAM_PATH at $UPSTREAM_COMMIT ($SOURCE_DESC); nothing written"
if [ "$LAST" != "$UPSTREAM_COMMIT" ]; then
  echo "crypto-registry: pinning $LAST, the commit that last changed $UPSTREAM_PATH at or before ${UPSTREAM_COMMIT:0:12}"
  UPSTREAM_COMMIT="$LAST"
fi

before=""
[ -f "$VENDORED" ] && before="$(vendored_hash)"
mkdir -p "$VENDOR_DIR"
cp "$STAGE/$FILE" "$VENDORED"
write_lock

echo "crypto-registry: synced from $SOURCE_DESC"
if [ "$before" != "$(vendored_hash)" ]; then
  echo "crypto-registry: registry CHANGED — run test/crypto_core/registry_mirror_test.dart and adapt the Dart rows."
else
  echo "crypto-registry: no content change."
fi

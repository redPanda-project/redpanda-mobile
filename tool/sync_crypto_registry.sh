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
# file was read from (`upstream-commit`). That commit must stay reachable from
# redpandaj `main` once the redpandaj change is merged (redpandaj merges with
# merge commits, so a branch commit qualifies once its branch is merged; a
# squash merge would orphan it). TD338: the current pin is a commit of a
# redpandaj feature branch; after that branch is merged, re-sync with a pin
# reachable from redpandaj main (e.g. `--ref main`).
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
#                                                       # verify; fail if the pin cannot be read (CI)
#   tool/sync_crypto_registry.sh --check --git-dir PATH # ... read the pin from this git dir first
#   tool/sync_crypto_registry.sh --check --no-upstream  # only the offline integrity check
#
# Sync source resolution order:
#   --git-dir PATH (at --ref, default main)  >  --ref REF (GitHub)  >
#   --source DIR  >  $REDPANDAJ_DIR  >  <repo>/../redpandaj  >  GitHub (main)
#
# --check runs two checks:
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
#       passes on integrity alone (offline developers);
#       --require-pin-source fails (CI). --no-upstream skips (B) explicitly.
#       --ref and --source select a sync source and are rejected with --check.
#
# Every git command against redpandaj runs with --no-replace-objects: a local
# refs/replace object must not substitute other content for the pinned commit.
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

die() { echo "sync_crypto_registry: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --check)       CHECK_ONLY=1 ;;
    --no-upstream) SKIP_UPSTREAM=1 ;;
    --require-pin-source) REQUIRE_PIN_SOURCE=1 ;;
    --source)      shift; [ $# -gt 0 ] || die "--source needs a directory"; SOURCE_DIR="$1" ;;
    --git-dir)     shift; [ $# -gt 0 ] || die "--git-dir needs a path"; GIT_DIR_SOURCE="$1" ;;
    --ref)         shift; [ $# -gt 0 ] || die "--ref needs a git ref"; REF="$1" ;;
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
    # Pending follow-up, written until the pin is read from redpandaj main.
    [ "$UPSTREAM_REF" = main ] || echo "# TD338: this pin is not read from redpandaj main; it must stay reachable from main after the merge (merge commit, no squash). After the redpandaj branch is merged, re-sync with a pin reachable from main (e.g. --ref main)."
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

PIN_REASONS=""
pin_reason() { PIN_REASONS="$PIN_REASONS
       - $*"; }

# Stages the file at commit $1 into $STAGE/$FILE. 0 = staged; 1 = no source
# could deliver it (reasons in PIN_REASONS). Dies when a git dir holds the pin
# commit but the commit has no registry file: the lock pins a wrong commit.
# Dies, too, when the explicit --git-dir does not exist, is no git dir or
# lacks the pin commit: a named source that cannot be read is never a pass.
stage_pin() {
  local pin="$1" gd candidates=() url err
  STAGE="$(mktemp -d)"
  if [ -n "$GIT_DIR_SOURCE" ]; then
    [ -e "$GIT_DIR_SOURCE" ] || die "--git-dir $GIT_DIR_SOURCE does not exist"
    git --no-replace-objects --git-dir="$GIT_DIR_SOURCE" rev-parse --git-dir >/dev/null 2>&1 \
      || die "--git-dir $GIT_DIR_SOURCE is not a git dir"
    git --no-replace-objects --git-dir="$GIT_DIR_SOURCE" cat-file -e "$pin^{commit}" 2>/dev/null \
      || die "--git-dir $GIT_DIR_SOURCE does not contain the pinned commit $pin (fetch it there, or drop --git-dir)"
    candidates+=("$GIT_DIR_SOURCE")
  fi
  [ -n "${REDPANDAJ_GIT_DIR:-}" ] && candidates+=("$REDPANDAJ_GIT_DIR")
  [ -e "$REPO_ROOT/../redpandaj/.git" ] && candidates+=("$REPO_ROOT/../redpandaj/.git")
  for gd in "${candidates[@]+"${candidates[@]}"}"; do
    if ! git --no-replace-objects --git-dir="$gd" cat-file -e "$pin^{commit}" 2>/dev/null; then
      pin_reason "git dir $gd does not contain commit $pin"
      continue
    fi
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

if [ "$CHECK_ONLY" -eq 1 ]; then
  check_integrity
  if [ "$SKIP_UPSTREAM" -eq 1 ]; then
    echo "crypto-registry: pin-content comparison skipped (--no-upstream)"
    exit 0
  fi
  PIN="$(lock_pin)"
  if ! stage_pin "$PIN"; then
    if [ "$REQUIRE_PIN_SOURCE" -eq 1 ]; then
      die "cannot verify the vendored registry against pin $PIN: no source delivered $UPSTREAM_PATH at that commit:$PIN_REASONS
     (the pin must be on GitHub, reachable from redpandaj main, or pass --git-dir PATH)"
    fi
    echo "crypto-registry: NOTICE — pin content NOT verified: no source delivered $UPSTREAM_PATH at pin $PIN:$PIN_REASONS" >&2
    echo "        Integrity against UPSTREAM.lock passed; CI verifies the pin content (--require-pin-source)." >&2
    exit 0
  fi
  if ! cmp -s "$VENDORED" "$STAGE/$FILE"; then
    diff -u "$VENDORED" "$STAGE/$FILE" >&2 || true
    die "the vendored $FILE differs from the file at the pinned commit $PIN ($SOURCE_DESC):
     the vendored file and UPSTREAM.lock were changed together, or the pin is wrong.
     Fix: re-sync (tool/sync_crypto_registry.sh --git-dir PATH --ref <commit> from a local redpandaj, or --ref <commit> alone from GitHub), run the mirror test, commit."
  fi
  echo "crypto-registry: pin content OK ($FILE equals $UPSTREAM_PATH at $PIN, read from $SOURCE_DESC)"
  exit 0
fi

resolve_source || die "no registry source found (tried --source/\$REDPANDAJ_DIR/../redpandaj/GitHub main; see --help for --git-dir and --ref)"
# The lock pins the commit the file was read from; without one, or with a
# working-tree file that is not that commit's, the pin would be wrong.
[ -n "$UPSTREAM_COMMIT" ] || die "$SOURCE_DESC has no commit to pin.
     Use a real redpandaj clone, --git-dir PATH --ref REF, or --ref REF to fetch from GitHub."
[ "$SOURCE_DIRTY" -eq 0 ] || die "$UPSTREAM_PATH in $SOURCE_DESC is not the committed file — commit it there first."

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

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
# Usage:
#   tool/sync_crypto_registry.sh                        # sync from a local redpandaj checkout
#   tool/sync_crypto_registry.sh --source DIR           # ... from an explicit checkout
#   tool/sync_crypto_registry.sh --ref REF              # ... from GitHub at tag/branch/commit REF
#   tool/sync_crypto_registry.sh --git-dir PATH --ref REF
#                                                       # ... from a local git dir (bare repo or
#                                                       #     .git) at REF, no working tree needed
#   tool/sync_crypto_registry.sh --check                # verify only, write nothing
#   tool/sync_crypto_registry.sh --check --no-upstream  # only the offline integrity check
#   tool/sync_crypto_registry.sh --check --ref main     # freshness vs. GitHub; fails (no skip) if unreachable
#   tool/sync_crypto_registry.sh --check --git-dir PATH --ref REF
#
# Source resolution order:
#   --git-dir PATH (at --ref, default main)  >  --ref REF (GitHub)  >
#   --source DIR  >  $REDPANDAJ_DIR  >  <repo>/../redpandaj  >  GitHub (main)
#
# Two independent checks, both run by --check:
#   (A) integrity — the vendored file still hashes to
#       crypto-registry/UPSTREAM.lock. Offline, always runs. Catches a
#       hand-edit of either file and an interrupted sync.
#   (B) freshness — the vendored file still equals the upstream source.
#       Needs a source; skipped with a notice if none is reachable (a local
#       checkout that does not carry the file yet counts as not reachable).
#       `--no-upstream` skips it explicitly; it is valid only together with
#       --check and without a source option (--ref, --git-dir, --source).
#       With --ref or --git-dir an unreachable source fails instead of
#       skipping.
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
SOURCE_DIR=""
GIT_DIR_SOURCE=""
REF=""

die() { echo "sync_crypto_registry: $*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --check)       CHECK_ONLY=1 ;;
    --no-upstream) SKIP_UPSTREAM=1 ;;
    --source)      shift; [ $# -gt 0 ] || die "--source needs a directory"; SOURCE_DIR="$1" ;;
    --git-dir)     shift; [ $# -gt 0 ] || die "--git-dir needs a path"; GIT_DIR_SOURCE="$1" ;;
    --ref)         shift; [ $# -gt 0 ] || die "--ref needs a git ref"; REF="$1" ;;
    -h|--help)     sed -n '2,/^set -euo/p' "$0" | sed 's/^# \{0,1\}//; /^set -euo/d'; exit 0 ;;
    *)             die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done
[ -z "$GIT_DIR_SOURCE" ] || [ -z "$SOURCE_DIR" ] || die "--git-dir and --source exclude each other"
if [ "$SKIP_UPSTREAM" -eq 1 ]; then
  [ "$CHECK_ONLY" -eq 1 ] || die "--no-upstream is only valid with --check (without --check this would be a sync, which needs an upstream)"
  [ -z "$REF$GIT_DIR_SOURCE$SOURCE_DIR" ] || die "--no-upstream excludes --ref, --git-dir and --source (it would ignore the named source)"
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
  if sha="$(git -C "$dir" rev-parse HEAD 2>/dev/null)"; then
    # A detached HEAD has no branch name; "HEAD" would say nothing.
    UPSTREAM_REF="$(git -C "$dir" symbolic-ref --quiet --short HEAD 2>/dev/null || echo '(detached)')"
    # Differs from HEAD (edited or untracked): HEAD would be a wrong pin.
    git -C "$dir" diff --quiet HEAD -- "$UPSTREAM_PATH" 2>/dev/null \
      && git -C "$dir" cat-file -e "HEAD:$UPSTREAM_PATH" 2>/dev/null || SOURCE_DIRTY=1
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
  sha="$(git --git-dir="$git_dir" rev-parse --verify --quiet "$ref^{commit}" 2>/dev/null)" || return 1
  STAGE="$(mktemp -d)"
  git --git-dir="$git_dir" show "$sha:$UPSTREAM_PATH" > "$STAGE/$FILE" 2>/dev/null || return 1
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
    # Pending follow-up, written until the pin is a commit of redpandaj main.
    [ "$UPSTREAM_REF" = main ] || echo "# TD???(registry-freshness): after redpandaj main carries crypto-registry.json: re-sync with \`--ref main\`, then switch CI to \`--check --ref main\` with GH_TOKEN, as the proto step does"
    (cd "$VENDOR_DIR" && sha256_of "$FILE")
  } > "$LOCK"
}

if [ "$CHECK_ONLY" -eq 1 ]; then
  check_integrity
  if [ "$SKIP_UPSTREAM" -eq 1 ]; then
    echo "crypto-registry: upstream comparison skipped (--no-upstream)"
    exit 0
  fi
  if ! resolve_source; then
    echo "crypto-registry: upstream comparison SKIPPED — no redpandaj checkout with $UPSTREAM_PATH and no network/gh." >&2
    echo "        Integrity against UPSTREAM.lock passed; freshness unverified." >&2
    exit 0
  fi
  if ! diff -u "$VENDORED" "$STAGE/$FILE" >&2; then
    die "the vendored $FILE differs from $SOURCE_DESC.
     Fix: tool/sync_crypto_registry.sh (same source options), run the mirror test, commit."
  fi
  echo "crypto-registry: in sync with $SOURCE_DESC"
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

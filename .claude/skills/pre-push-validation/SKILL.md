---
name: Pre-Push Validation
description: >
  Mirrors the Flutter CI pipeline except for the E2E suites (CI runs a short
  selection on a PR, all of them nightly). Run this before every push to catch formatting, analysis,
  and unit-test failures locally — avoiding red CI runs.
  No push is allowed without a successful run.
---

# Pre-Push Validation

## Purpose

This skill reproduces the steps of `.github/workflows/flutter_ci.yml`
so failures are caught **before** pushing to GitHub. The node-backed E2E suites
are the exception: CI runs a short selection of them on every PR into `main`,
which must be green **before the merge**, and all of them nightly and on a manual
run (`gh workflow run flutter_ci.yml --ref <branch>`); locally they are optional
(`--with-e2e`).

> **Rule:** Always run this validation **before** pushing or committing
> changes. Do not skip any step except 1e (E2E).

## When to Run

Run this skill **before every `report_progress`** (which commits and pushes).
If any step fails, fix the issue before pushing.

---

## Pipeline Steps

Execute these steps **in order**. On any failure, stop immediately,
fix the problem, and restart the validation from the beginning.

### 0. Environment Setup

Flutter must be on `PATH`. Locally the toolchain lives in `~/tools/flutter`
(`export PATH=~/tools/flutter/bin:$PATH`).

**The local Flutter must match the CI pin exactly.** CI pins one exact version
via `flutter-version:` in `.github/workflows/flutter_ci.yml`; that pin is the
source of truth for this repo (see `CLAUDE.md` → *Flutter / Dart Versions*).
`tool/pre_push_validation.sh` enforces this in step 0: it reads the pin out of
the workflow, prints both versions and aborts with
`PRE_PUSH_VALIDATION_FAILED: local Flutter <x> != CI pin <y>` (exit 2) on a
mismatch. To check by hand, read the version out of the workflow rather than
from memory:

```bash
grep -m1 "flutter-version:" .github/workflows/flutter_ci.yml
flutter --version | head -1   # must report the same version
```

If they differ, this validation is worthless — `dart format` output changes
between Dart releases, so a mismatched toolchain either reformats unrelated
files locally or lets CI reformat them for you. Do **not** `flutter upgrade` to
fix a mismatch: that moves the local side away from the pin. Install the pinned
version, or bump the pin deliberately in its own PR (workflow + `CLAUDE.md` +
this file, plus any repo-wide reformat).

The E2E suites additionally need Java 21 (`~/tools/jdk`, CI: Temurin 21) and a
backend JAR (see `--with-e2e` below).

### 0b. Vendored protobuf schemas (T107)

The wire schemas are owned by `redPanda-project/redpandaj`
(`src/main/proto/*.proto`). `packages/redpanda_light_client/protos/*.proto` are
**vendored copies**, and `lib/src/generated/*.pb*.dart` is generated from them —
never hand-edit either. `tool/pre_push_validation.sh` runs:

```bash
tool/sync_protos.sh --check
```

which fails when (a) the vendored `.proto` set no longer matches
`protos/UPSTREAM.lock` (someone edited or added a copy) or (b) it no longer
equals upstream — (b) is skipped with a notice when neither a redpandaj
checkout nor the GitHub API is reachable. CI's `repo-checks` job runs
`tool/sync_protos.sh --check --ref main`, which never skips (TD097): a proto
change merged on redpandaj main turns mobile CI red until it is synced.
`test/unit/vendored_protos_test.dart` runs offline and also guards CI:
it checks (a) plus the generated Dart against
`lib/src/generated/CODEGEN.lock`.

To adopt an upstream schema change:

```bash
tool/sync_protos.sh          # local ../redpandaj, or --ref <tag/branch/sha>
tool/generate_protos.sh      # protoc + the pinned protoc_plugin
```

and commit protos, `UPSTREAM.lock` and the regenerated Dart together.

### 0b2. Vendored crypto registry (T189)

The crypto registry (algorithms, suites, signature sets) is owned by
`redPanda-project/redpandaj`, which generates
`src/main/resources/crypto-registry.json`.
`packages/redpanda_light_client/crypto-registry/crypto-registry.json` is a
**vendored copy** — never hand-edit it. `tool/pre_push_validation.sh` runs:

```bash
tool/sync_crypto_registry.sh --check
```

followed by the script's offline tests (`tool/test_sync_crypto_registry.sh`;
they need `git`, `curl` and `jq` or `python3`, and fail at once with a
message if neither `jq` nor `python3` is installed).
`--check` verifies four things: **integrity** always (the vendored file still
hashes to `crypto-registry/UPSTREAM.lock`), and **pin content**: the vendored
file equals, byte for byte, `src/main/resources/crypto-registry.json` at the
redpandaj commit pinned in the lock (`upstream-commit`) — never a branch tip,
never a work tree. The pin is read from a local git dir that contains it
(`--git-dir <path>`, `$REDPANDAJ_GIT_DIR`, `../redpandaj/.git`; any branch may
be checked out there) or, without a token, from
`raw.githubusercontent.com/redPanda-project/redpandaj/<pin>/…`. If no source
delivers the pin, the pre-push prints a NOTICE and passes on integrity alone;
CI's `repo-checks` job runs the strict mode
(`--check --require-pin-source`), which fails instead. And **provenance**: the
pin is a commit (not a tag or tree id) on the redpandaj branch the lock names
(`upstream-branch`, always `main`; the sync's former `--branch` option is
gone):
`git merge-base --is-ancestor` in a local git dir that has
`refs/heads/<branch>` or `refs/remotes/origin/<branch>`, else GitHub's compare
API (`compare/<branch>...<pin>` must say `behind` or `identical` with
`merge_base_commit.sha` equal to the pin; `ahead`, `diverged` or another merge
base always fails). The branch name in the lock is not trusted: only the
names on `ALLOWED_BRANCHES` in `tool/sync_crypto_registry.sh` pass (only
`main`), and never a name that looks like an object id, `HEAD`,
or contains `..`, `~`, `^`, `:`; changing the allowlist is a reviewed change of
the script. CI passes the workflow's own `github.token` as
`GITHUB_TOKEN` against the API rate limit (no extra secret). So the pinned
commit must be on GitHub before CI can be green, and it must stay on redpandaj
`main` after the redpandaj change is merged (merge commit, no squash). And
**freshness**: the vendored file equals the registry at the tip of redpandaj
`main`, and the pin is the commit that last changed it there (local git dir
with `main` containing the pin, else `raw.githubusercontent.com/…/main/…` and
the commits API). Same policy as the vendored protos (`sync_protos.sh --check
--ref main` in CI): a registry change merged on redpandaj `main` turns this
step and CI red until it is re-synced here — intended: Java first, then
`tool/sync_crypto_registry.sh --ref main` (it pins the commit that last
changed the file). A tip known to differ fails locally too; a tip that cannot
be read is a NOTICE locally and a failure in CI. GitHub API answers are read
with `jq`, else `python3`.

That the Dart rows in
`lib/src/crypto/suite/standard_suites.dart` equal the vendored file is enforced
by `test/crypto_core/registry_mirror_test.dart` (step 1d).

To adopt an upstream registry change:

```bash
tool/sync_crypto_registry.sh --ref main   # or a local ../redpandaj, or --git-dir <path> --ref main; only main is allowed
(cd packages/redpanda_light_client && flutter test test/crypto_core/registry_mirror_test.dart)
```

then adapt the Dart rows to what the mirror test reports and commit the JSON,
`UPSTREAM.lock` and the rows together.

### 1 · Light Client Package (`packages/redpanda_light_client`)

```bash
# 1a) Install dependencies
cd packages/redpanda_light_client
flutter pub get

# 1b) Check formatting
dart format --output=none --set-exit-if-changed .

# 1c) Static analysis
flutter analyze

# 1d) Unit tests (everything except the node-backed E2E suites and the
#     opt-in conversation lab, tag `lab`)
flutter test --exclude-tags 'e2e || lab'

# 1e) E2E suites, serially. All of them: nightly and manual CI runs; a PR runs
#     a short selection. Optional locally via --with-e2e
flutter test test/e2e --tags e2e --concurrency=1
```

> **Important:** Formatting checks ALL files in the directory, not just changed files.
> If any file has formatting issues (including pre-existing ones from main),
> this step fails — and it must be allowed to: never wrap it in a pipe or
> `|| true` (see Quick-Run Script).

> **Important:** `flutter analyze` treats `info` level issues as errors
> (exit code 1). Common issues:
> - `unnecessary_string_interpolations` — use `'ab' * 20` not `'${'ab' * 20}'`
> - `non_abstract_class_inherits_abstract_member` — protobuf classes need `clone()` and `copyWith()`
> - `use_super_parameters` — use `super.v` instead of positional → `super(v, n)`

### 2 · Main App (Project Root)

```bash
# 2a) Install dependencies
cd ../../  # Back to project root
flutter pub get

# 2b) Check formatting
dart format --output=none --set-exit-if-changed .

# 2c) Code generation (Drift, Freezed, etc.)
dart run build_runner build --delete-conflicting-outputs

# 2d) Static analysis
flutter analyze

# 2e) Run tests
flutter test
```

> This regenerates `database.g.dart` and other generated files. If the generated
> output differs from what's committed, the next analyze step may fail.

> **build_runner retry:** when step 2c fails, `tool/pre_push_validation.sh`
> removes `.dart_tool/build/asset_graph.json` (only that file), prints one line
> saying so and runs the build once more; a second failure fails the step.
> This recovers from the stale incremental state that a file deleted from the
> path dependency leaves behind (`InvalidOutputException … Tried to delete
> from package not in the build`, repeated on every re-run). By hand: delete
> that file and build again.

---

## Quick-Run Script

**Use the checked-in script — do not hand-roll a shell chain:**

```bash
export PATH=~/tools/flutter/bin:$PATH   # must match the CI pin (see step 0)
tool/pre_push_validation.sh             # full run (E2E suites opt-in: --with-e2e)
```

The script runs the steps above in CI order with `set -euo pipefail`, stops at
the first failure and prints exactly one verdict as its last line:
`PRE_PUSH_VALIDATION_OK` or `PRE_PUSH_VALIDATION_FAILED: <step>` (usage and
toolchain errors also print a `FAILED:` line and exit 2). A pass is **exit 0
AND the `OK` line** — check both.

> **Why a script (TD048, 2026-08-18):** an ad-hoc chain like
> `dart format --set-exit-if-changed . | tail -3 && echo OK` reports OK even
> when `dart format` fails, because a pipeline returns the status of its LAST
> command (`tail`). Same for `cmd 2>&1 | grep …` — and the same trap applies
> to the script itself: `tool/pre_push_validation.sh | tail -1; echo $?`
> prints `tail`'s status. If you need the output in a file, use
>
> ```bash
> tool/pre_push_validation.sh 2>&1 | tee validation.log; rc=${PIPESTATUS[0]}
> ```
>
> and judge by `$rc` plus the last line of `validation.log`.

Flags: `--with-e2e` also runs the node-backed E2E suites (`--tags e2e
--concurrency=1`, like the full CI run). Locally they are opt-in because they
take ~20 min, so a default run ends with a `WARNING: E2E suites NOT run` line
before the `OK`. That is enough for a push. **Before merging a PR, Flutter CI,
which runs a short E2E selection on a PR, must be green on its head commit**;
GitHub does not enforce it. Pass `--with-e2e` (or run
`gh workflow run flutter_ci.yml --ref <branch>`) for changes the selection does
not cover, e.g. while working on `test/e2e`, and always before a push that no PR
run covers. It needs Java 21
and a non-empty backend JAR at `references/redPandaj/target/redpanda.jar` or
`redpandaj/target/redpanda.jar` (the script fails fast if either is missing,
because the suites would otherwise *skip*, not fail); CI always downloads the
latest redpandaj release — keep the local JAR current with
`gh release download latest --repo redPanda-project/redpandaj --pattern redpanda.jar --dir references/redPandaj/target`.
`--skip-tests` is a quick format/analyze/build_runner loop while iterating
and is **not** sufficient before a push.

A newer local Flutter may rewrite `analysis_options.yaml` / `pubspec.lock`
during `pub get`/`analyze` (TD050); the script lists such newly dirtied files at
the end — do not commit them by accident, and never `git checkout --` them
together with real changes.

---

## Common Failure Patterns

| Symptom | Fix |
|---------|-----|
| `dart format` shows changed files | Run `dart format .` in the affected directory |
| `unnecessary_string_interpolations` | Replace `'${expr}'` with `expr` when expr is already a String |
| `non_abstract_class_inherits_abstract_member` | Add `clone()` and `copyWith()` to protobuf `GeneratedMessage` subclasses |
| `use_super_parameters` | Use `super.paramName` instead of positional forwarding |
| `build_runner` output differs | Commit the regenerated `.g.dart` files |
| `build_runner` crashes with `InvalidOutputException … not in the build` | Stale incremental state: `rm .dart_tool/build/asset_graph.json`, build again (the script does this once by itself) |
| Step 0b2 fails (crypto registry) | JSON and `UPSTREAM.lock` disagree (one was edited by hand or a sync was interrupted), or the copy differs from the file at the pinned commit (both changed together, or a wrong pin), or the pin is not on the lock's `upstream-branch`, or that branch is not `main` (the only name on the script's allowlist), or redpandaj `main` changed the registry after the pin ("not the latest registry on redpandaj main" / "not the commit that last changed"): re-sync with `tool/sync_crypto_registry.sh --ref main` (or `--git-dir <path> --ref main`; the message names the commit), run the mirror test, adapt the Dart rows. "neither jq nor python3": install one. A NOTICE "… NOT verified" is not a failure locally; CI fails on it. |
| Analysis errors / warnings | Fix source code, re-run `flutter analyze` |
| Tests fail | Fix tests or adjust code, re-run `flutter test` |

## Checklist

Use this checklist to track progress:

- [ ] Light Client: `flutter pub get`
- [ ] Light Client: `dart format --output=none --set-exit-if-changed .`
- [ ] Light Client: `flutter analyze`
- [ ] Light Client: `flutter test --exclude-tags 'e2e || lab'`
- [ ] App: `flutter pub get`
- [ ] App: `dart format --output=none --set-exit-if-changed .`
- [ ] App: `dart run build_runner build --delete-conflicting-outputs`
- [ ] App: `flutter analyze`
- [ ] App: `flutter test`

**Only when all items are ✅ may you push.**

Before the merge:

- [ ] Flutter CI, including its E2E selection, is green on the PR's head commit

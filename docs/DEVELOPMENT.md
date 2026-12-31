# Development and review workflow

Base public changes on the published history and review source exports for publication.

## Issue to PR

1. Inspect existing work and related Issues/PRs; preserve valuable uncommitted work.
2. Use a descriptive Issue with expected behavior, acceptance criteria, labels
   and an approved milestone. Split large features into useful native sub-issues
   and record dependencies. Avoid duplicates and unapproved future scope.
3. Create a descriptive feature or fix branch and make focused commits.
4. Review source, configuration, tests, tools and documentation for publication.
   Preserve public history and keep private commits out of the review branch.
5. Run `tool/ci_guard.py --staged` and `--history` in the clean checkout; review
   the diff, push the named development branch and open a linked PR. These checks
   are bounded and do not replace a manual audit. Private reports/Steam inventories,
   personal screenshots, credentials, vaults and binaries are not exported.
6. Resolve CI/review failures. Use Refs rather than closing references while
   acceptance remains pending. Candidate work stays draft and unmerged until
   approved. Do not manufacture retrospective feature branches/commit history.
7. Report the commit, PR, check results and any remaining acceptance work.

## Testing before owner acceptance

- Resolve dependencies against pubspec.lock; run `flutter analyze --no-pub` and
  the complete `flutter test --no-pub` suite, plus focused regressions.
- `scripts/test_native.ps1` locates the installed Visual Studio C++ toolchain
  and runs both C++17 inactivity suites with assertions, in isolated output.
- Add/update meaningful tests for important behavior and root-cause fixes.
- For app changes, use an isolated Windows build and disposable test vault.
  Verify startup/shutdown, persistence, failure handling and responsive layouts
  where practical. Existing build/startup evidence can be reused if app source
  and artifacts are unchanged. Never replace the stable runtime during testing.
- Hardware/gameplay, moved real Steam games, exact Steam UI agreement, a second
  PC and external-service availability are not guaranteed by CI. Live HLTB tests
  are opt-in and must not be enabled as flaky public-PR gates. Never inject user
  credentials into public PR workflows. Keep mocked/live/manual evidence distinct.
- CI has Privacy guard and Windows validation checks. Actions are SHA pinned;
  the token is read-only. CI resolves dependencies, analyzes/tests, runs native
  suites and builds Release on a disposable Windows runner. It uploads no runtime,
  user data or release assets and has no release/deployment action or tag trigger.
- Workflow-only changes require guard/script/template validation and real PR CI;
  do not rebuild or relaunch personal/candidate apps unnecessarily.

## Roadmap and repository protection

Use the milestone for the approved scope when available. Follow the repository's
required checks and obtain maintainer approval before changing protection or
publication settings.

## Stable installations and release

Follow the [release checklist](RELEASE_CHECKLIST.md) for approved releases.
Test candidates in separate directories with disposable vaults and keep build
outputs and debug symbols out of version control.

Use `tool/package_release.py <version> --build-dir <isolated> --output-dir <new>`
to verify and package the complete runtime. Exclude PDBs and vault data.
Run the privacy guard on the ZIP and verify `SHA256SUMS.txt`.

## Verification tooling

`tool/ci_guard.py` checks tracked/staged file names and content without printing
matching values. `scan_history` also examines reachable clean publishing blobs,
so deleting a leaked value from the latest tree cannot hide it. `scan_zip` checks
runtime members and required core files; release packaging additionally verifies
all runtime bytes and checksums. The guard covers known credential signatures,
private Windows user paths, personal-data locations and unwanted artifacts; it
cannot detect every arbitrary secret or prove third-party licensing. Manual
review of the complete proposed publication is still required. It intentionally
fails on a private development repository containing historical private reports;
run publication/history scans in the clean export checkout.

`test/ci_guard_test.py` uses temporary synthetic Git history to test filename,
credential and deleted-secret detection without emitting the secret fixture.
`scripts/test_native.ps1` discovers Visual Studio with vswhere and compiles/runs
both input tests without NDEBUG. Local runs use new private output; CI uses its
disposable temp directory. The workflow never writes to a personal vault.

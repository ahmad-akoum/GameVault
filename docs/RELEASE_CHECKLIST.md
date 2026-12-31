# Release checklist

Use this checklist only after explicit maintainer approval for the named
release. A passing build, candidate review or merged PR is not release approval.

## Confirm and prepare

- [ ] Record the exact approved version, clean source commit/PR and candidate.
- [ ] Owner acceptance is recorded; significant open failures, privacy/security,
      licensing or Git-history concerns are resolved for the approved scope.
- [ ] Relevant analysis, full Flutter tests, focused regressions, both native
      suites and practical live/application checks passed. Clearly state limits.
- [ ] Verify version/build metadata, CHANGELOG and professional Added/Changed/
      Fixed/Known Limitations notes; link relevant PRs/issues without exaggeration.
- [ ] Reuse a verified matching Release when possible; otherwise verify data
      backups first and build in an isolated directory. No flutter clean.
- [ ] Package the complete EXE, DLLs and data runtime. Verify ZIP members against
      source runtime, run privacy/credential checks, and generate/recheck SHA256.
      Exclude personal vaults, sessions, artwork, settings, reports, symbols,
      credentials and backups. Never overwrite older packages.
- [ ] Review clean publishing files and reachable history. Do not push original
      private history. Verify the intended tag does not exist; never move tags.
- [ ] Record repository visibility, main/tag/release identities and existing
      assets for post-operation comparison. No license/visibility changes.

## Verify installation and rollback

- [ ] Verify the approved ZIP and checksum, then extract it into staging.
- [ ] For compatibility tests, use an isolated vault. Before an approved local
      upgrade, close the app, verify an independent data backup and preserve the
      previous complete runtime for rollback.
- [ ] Replace the full runtime while preserving the existing vault. Verify
      startup, version, expected data and the rollback path.

## Publish and verify

- [ ] Complete the explicitly approved clean-history PR/release merge after
      required checks. Create the correct annotated version tag on that approved source.
- [ ] Publish the separate GitHub Release with accurate notes, Windows portable
      ZIP and SHA256SUMS.txt. Mark newest stable Latest. Preserve prior releases,
      tags/downloads and source history; keep visibility unchanged.
- [ ] Download published assets, verify access, filenames, ZIP/runtime contents
      and hashes, and confirm agreement with the installed approved version.
- [ ] Verify earlier releases/assets/tags are unchanged and no private data was
      uploaded. Confirm originals/backups remain safe and no app was left running
      by verification tests.
- [ ] Report installed version/path, public commit/PR/tag, release and download
      URLs, filenames/hashes, tests, limitations and preservation results.

## Failure and partial completion

Stop on failed checks or significant unexpected concerns. Do not bypass CI,
repair history through force-push, change integration scope or delete data to
finish a release. Preserve current/archived runtime and vault; use verified
backups for a safe runtime rollback when needed, without overwriting newer user
data. Report whether local installation, publication, both or neither succeeded.
If publication is incomplete, do not claim the installed version is officially
released. Obtain direction for substantial recovery or scope changes. No routine
release deletes earlier versions, releases, candidates, tags or personal data.

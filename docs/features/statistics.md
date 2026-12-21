# Statistics and completion dates

The Statistics tab replaces Activity. It opens on the last seven calendar
days. Its date picker updates recorded totals, charts, period rankings,
session durations, dated completions and session history. Lifetime totals,
today's quick figure, currently running games and the library snapshot have
their own scope. The calendar browses saved dates independently. Selecting a
day shows its sessions and filters the history to the intersection with the
current period. The year presets show a lightweight recap using the same
overview, monthly chart and period ranking.

## How time is counted

- `RecordedStatistics` in `lib/services/recorded_statistics.dart` indexes
  saved per-day allocations from `PlaySession`. It never receives Steam
  playtime. The Statistics page reuses the index until session data changes.
  The tracker and its inactivity rules are unchanged.
- Today and period presets use local calendar dates. Arithmetic on civil
  dates uses UTC to avoid 23-hour or 25-hour day steps. Saved date keys stay
  as recorded even if the Windows time zone changes. The custom range includes
  both dates. Weekly charts start on Monday.
- A positive observed-runtime session counts once per range, regardless of
  midnight or inactivity. Zero-duration and incomplete records may appear in
  history. A selected-day card shows the day's allocation and the complete
  session below it. Concurrent games each contribute their recorded runtime.
  Average and longest use closed nonzero sessions that started in the range.
- Unknown active allocations stay unknown. Incomplete older records do not
  invalidate an unrelated day's statistics. Previously unallocated time is
  never interpolated onto calendar dates.
- The lifetime estimate replaces each applicable game's measured active time
  with its usable accepted estimate, retaining the existing account checks and
  opt-outs. Provisional estimates are excluded. Historical Steam time may
  include inactive runtime.

## Completion dates and recovery

`VaultGame.withStatus` records the first transition to Completed and the
first transition to 100% Complete. Going directly to 100% Complete records
both if no dates exist. The profile's Completion dates dialog allows editing
or clearing either date. Dates are stored as local civil date strings without
a time or time zone. V2.6 statuses and undated completions load unchanged.

`LocalStore` reads schemas 1–3. Ordinary saves of a schema 2 vault keep it at
schema 2 until a completion date is persisted. The migration stores and
verifies an independent exact-byte copy in `vault.json.pre-v3-backup` before
replacing the primary. If a retry starts from different bytes, a dated
recovery copy preserves the new source without overwriting the first one.
The existing previous-good backup is retained as before. Once written as schema 3, the primary stays schema 3 even if dates
are cleared. V2.6.0 refuses a readable newer primary instead of falling back
to a previous backup. A downgrade should use an explicitly preserved
pre-upgrade copy. The Steam and rating sidecars are separate and unchanged.

## Main UI files and checks

- `lib/ui/statistics_page.dart` contains scope selection, charts, ranking and
  lazily rendered session history. `statistics_calendar.dart` supplies the
  themed heatmap and keyboard navigation. `activity_pages.dart` retains the
  shared dashboard summary and session card.
- Trends with one or two displayed periods use horizontal bars with visible
  durations. The peak-day label follows the active or total time setting.
- `test/recorded_statistics_test.dart` covers dates, allocations, overlaps,
  incomplete records, status transitions, migration and a multi-year fixture.
  `test/statistics_page_test.dart` covers calendar selection and responsive
  keyboard interaction. Existing presentation, playtime and layout tests
  exercise Home, profiles, narrow sizes and Steam estimate separation.
- The Stage 1 candidate is intended for manual review using a synthetic
  vault. The standalone HowLongToBeat search and Data Management are outside
  Stage 1.

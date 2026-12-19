# Game ratings

A privately configured Windows build can display PC Metascores and separate, game-wide
IGDB community ratings. Game details show both scores below the title and
metadata, above the launch and location controls. My Library supports rating
availability filters, two directions of sorting for both sources, and a library
refresh. Unrated games appear after rated games in both sorting directions.
My Library also displays compact, cache-only badges at the bottom of artwork.
The profile ratings keep equal dimensions side by side, cap their combined width,
and stack when the available space or text scaling calls for it.

## Identity and sources

- `RatingTarget.fromGame` uses the Steam App ID. A narrow Epic identity mapping
  connects Rocket League to its legacy Steam ID. Local entries without a trusted
  provider ID and the Call of Duty launcher remain unrated.
- `RatingApi` in `lib/services/rating_providers.dart` checks IsThereAnyDeal's
  lookup and Game Info records for the expected Steam ID and an exact PC critic
  link. RAWG is the fallback and must supply an exact Steam store reference,
  PC platform ID 4 and an edition-matching PC Metacritic link. Missing,
  unscoped, conflicting and cross-edition scores are skipped.
- IGDB uses the exact Steam external record and the PC platform on its game
  record. Only `rating` and `rating_count` are displayed. The known Metro Exodus
  Enhanced exception checks a separate IGDB record and its parent, because the
  external record alone resolves to the base game.
- For PC critic scores, authorized ITAD searches for the Enhanced version
  returned expansion records, and the Steam App ID lookup returned the base
  game. RAWG's exact Enhanced record had no platform score and linked to the
  base Steam listing. The Enhanced PC score therefore remains unavailable
  through the two configured providers.
- `GameRating` holds source, type, precise score, provider game ID and retrieval
  time. Future rating kinds can be added without changing game or session schemas.

## Refresh and storage

`RatingsController` loads a separate, versioned `ratings_cache.json` in the
candidate vault, serializes requests and merges successful updates. Startup
checks and newly added games reuse fresh entries. Manual refresh bypasses the
freshness window. Failed requests retain the last valid scores and expose a
provider status. Scores become stale after one day, and the candidate's
`GAMEVAULT_RATING_CACHE_DAYS` controls how long to display cached scores
(default 30, range 1–90). HTTP rate-limit responses pause requests to that host.
An incompatible or unreadable cache is preserved and the app can work in memory.
Files are replaced by renaming a flushed staging file. Shutdown seals the
queue, cancels networking and waits for admitted cache work before exit.
The library refresh uses a snapshot of the full library, including games
hidden by filters. It counts visited entries for progress and distinguishes
successful game checks, changed ratings, unavailable provider values, errors
and skipped entries. Duplicate provider identities share work. The same
queue coordinates game and library refreshes, and per-game refresh shows a
completion message alongside any provider-specific errors.

### Public Windows setup

No key is needed for library management or tracking. To enable PC critic scores,
register your own application with [IsThereAnyDeal](https://docs.isthereanydeal.com/)
and follow its API terms. Run this in Windows PowerShell as your usual user.
Enter the key at the masked prompt only. Restart GameVault.

```powershell
$dir = Join-Path $env:LOCALAPPDATA 'GameVault\credentials'
New-Item -ItemType Directory -Force $dir | Out-Null
Read-Host 'IsThereAnyDeal API key' -AsSecureString |
  ConvertFrom-SecureString |
  Set-Content -Encoding ASCII (Join-Path $dir 'itad-key.dpapi')
```

Windows encrypts this file for the current account. Remove the key file and
restart to stop requests. A configured client sends supported game identifiers
to IsThereAnyDeal on refresh, including automatic checks on launch. Cached
results stay in the local vault. Do not redistribute the cache. GameVault is
independent of IsThereAnyDeal. The public build reads only this key and does
not provide live IGDB or RAWG. IGDB requires confidential Twitch credentials,
and RAWG requires page-level attribution and links. Neither is bundled.

Private builds use separately provisioned Windows credentials. Research candidates
require a vault override and explicit research opt-in. The Twitch token stays
in memory and is renewed once after rejection.

The first Release smoke test exposed a child-process environment difference:
Windows PowerShell inherited a module path that omitted its own built-in
commands. The credential bridge uses Windows PowerShell's system module
directory and encodes the fixed script so quotes and newlines survive process
argument handling. This was verified with the provisioned DPAPI files without
printing their contents.

## Verification

`test/ratings_test.dart` covers exact IDs, wrong editions and platforms, RAWG
fallback, IGDB field and token handling, rate limiting, offline cache recovery,
shutdown, filters, sorting and responsive rating cards. The Expanded profile
banner stays full-width and scales down on shorter windows so the cards stay
visible at the default viewport. The three profile sizes have placement tests.
Candidate 2 adds source-link, equal-card dimensions, badges, all four rating
sorts, the six rating filters, and refresh progress and outcome tests.

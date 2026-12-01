# Progression and persistence

## Raid gold and persistent Shinies

Banked gold ranks a raid and resets. Shinies persist. A goblin present for at least 60 seconds can get 8 for participation, 1 per banked gold up to 22, 15 for a win, and 3 for a non-winner banking from 1 through the field median. Deeds pay for stealing, escaping, snatching and up to three clean tricks. The total raid payout is capped at 50. The first open grants 60 once. `Config.PROGRESS` and `Economy.lua` hold the rules.

Shinies buy earnable boats, pets, outfits and cosmetic equipment. The two free boat classes stay available. Eight earnable boat classes cost 350–700 Shinies. Port games have six paid runs per game, up to three paying personal bests per game and a 40-Shiny total per UTC day. Expeditions have their own 30-Shiny daily cap. Quests and season rewards have separate eligibility. Challenge wins pay 4 Shinies, ties pay 2 to each player, and reward caps are five results per day and two against one opponent.

## Profile and recovery

`Progress.lua` opens the `LootGoblinsProfile_v1` DataStore using keys of the form `u<UserId>`. The active schema is version 5. `ProfileSchema.lua` migrates v1 or an unversioned profile, upgrades v2–4, repairs malformed known values, and retains unknown item IDs and top-level keys. A newer unsupported schema refuses writes. Version 5 includes the weekly raid list.

`ProfileStore.lua` uses `UpdateAsync` to take and refresh a per-profile session lock. A stale lock can be taken after 180 seconds. A server that loses its lock stops saving. Normal changes schedule a write, autosave runs every 60 seconds, and exit and shutdown attempt a final save that releases the lock. If real persistence is unavailable in Studio, the session uses an in-memory stand-in that resets when Play stops.

If a real profile is temporarily locked or unavailable, gameplay starts with a blank stand-in while open retries continue. When the real profile loads, the server merges earned Shinies, eligible stats and quest progress, better personal and seasonal bests, raid records and milestones. Achievements are checked after adoption. Shop purchases, quest claims and expedition actions wait for a ready profile. Stand-in challenge results can count toward stats and eligible quests but pay no challenge Shinies.

The merge subtracts excess same-day Port game payouts over the saved profile's remaining 40-Shiny cap. It keeps the better result for each record, including lower times for `regatta2:<class>` and fewer strokes for `golf2`. Run and personal-best counters combine without retroactively repricing the individual paid-run or best caps. Removed game records and owned Derby items survive. The [stand-in fixes report](../reports/2026-10-27-standin-merge-fixes.md) records the original repros and spec evidence.

## Robux and evidence

Robux sales are off and all product IDs are unset. Studio can show an unconfigured offer as a preview. The server checks eligibility and reconciles owned passes against the catalogue. Developer Product handling saves the grant and a receipt ID before acknowledging the purchase. The rolling receipt history retains up to 500 IDs. A fresh configured receipt that grants only already-owned items converts to 150 Shinies.

Read the [monetization configuration](../MONETIZATION.md) for the supported offer keys and test procedure. Local Studio stand-ins and mocked receipts cover code paths. Real persistence across rejoin, load contention between live servers, board rollover and actual purchases need an approved published test experience with the relevant services enabled.

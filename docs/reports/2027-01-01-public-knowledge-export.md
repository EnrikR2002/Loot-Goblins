# Contribution resolved on 2027-01-01

Factory [13bbad9](https://github.com/EnrikR2002/SYFER-Roblox-Factory/blob/13bbad9acb96b349af316c8e06d6cdaa80ddd077/starter/scripts/memory.py) contains both the export opt-out and the scoped Git long-path setting. This game already uses both and keeps the export setting off.

## Original submission (historical)

### Public notebook exports and Windows worktree paths

Pending Factory Core follow-up. The Loot Goblins [migration report](../../docs/reports/2026-11-30-factory-0.1.10-migration.md) records both repros. Existing game tooling handles them locally.

- Core 0.1.10 accepts a newer private Knowledge cache during export and rebaseline. A public game can then publish other games' private lessons. Loot Goblins uses an opt-out in its game manifest and tests that rebaseline keeps the reviewed snapshot while leaving the private cache available. Generalizing the option needs a reviewed Core update and migration.
- Git for Windows failed to read a long Knowledge lesson path from a deeply nested worktree. Passing `-c core.longpaths=true` to the revision's blob read fixed it. Consider the same scoped setting in the shared helper.

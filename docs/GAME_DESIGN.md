# Loot Goblins game design

Loot Goblins is a social extraction game by Ethan, Ninety and Enrik. Steal ridiculous treasure from dangerous islands and other players, escape by sea, and get it home. The rhythm is exploration, theft, pursuit, escape, banking and another choice about how much to risk. Running, grappling and sailing should feel good on their own. Danger comes from what the player chooses to engage with and what follows them home.

**Current implementation.** V14, The Visual Renaissance, is on `main` following [PR #31](https://github.com/EnrikR2002/Loot-Goblins/pull/31). It adds the storybook Harbour District, Hero Skiff and Pebble Isle coast over the previous art. The Curated Port and three minigames are on `main` from [PR #30](https://github.com/EnrikR2002/Loot-Goblins/pull/30). The subsequent [profile merge fixes](https://github.com/EnrikR2002/Loot-Goblins/pull/33) are part of this implementation.

## What players do

1. Arrive at the Goblin Port. Shop, visit the sanctuary, play a Port game, watch a live raid or sign up for the next one. Auto-join is optional.
2. Fly across the archipelago on the skyship. Aim a cannon and pick when to launch, or pick an island on the map and launch as it comes into range. Glide, dive or skip across the sea on arrival.
3. Steal one of 19 treasures. The theft raises Heat, activates an island-specific consequence and can put a guardian on the carrier's trail. Rival goblins can fight for the treasure. Running builds momentum and a grapple can swing, pull or board.
4. Take a boat toward Goblin Cove. Boost, drift, jump and use the boat class's ability. Cross the lantern buoys to shake the chase and take the treasure into the Hoard ring to bank it.
5. The raid's winner is the goblin with the most banked gold. Raid gold resets. Shinies, unlocks, equipment, records and progression live in the profile.

The [player controls](../README.md#controls) cover keyboard, controller and touch. Several menu and gameplay actions have touch paths. Dedicated touch dash, drift and keg actions are absent. Physical phones and controllers still need a playtest.

## Systems

| System | Where to read |
| --- | --- |
| Raid flow, treasure, movement, boats and hazards | [Raids and traversal](design/RAIDS_AND_TRAVERSAL.md) |
| Runtime island construction, sea routes and art | [World and presentation](design/WORLD_AND_PRESENTATION.md) |
| Lobby, Regatta, Gauntlet, Cannon Golf, quests and competition | [The Goblin Port](design/GOBLIN_PORT.md) |
| Shinies, purchases, profile recovery and saving | [Progression and persistence](design/PROGRESSION_AND_PERSISTENCE.md) |
| Art and interface direction | [Art direction](ART_DIRECTION.md) |
| Product configuration and test purchases | [Monetization](MONETIZATION.md) |

## Architecture

| Repository source | Runtime or workflow |
| --- | --- |
| `src/server/` | `ServerScriptService.LootGoblinsServer`. `Main.server.lua` builds the world, wires services and remotes, and owns the server tick and player lifecycle. |
| `src/client/` | `StarterPlayer.StarterPlayerScripts.LootGoblinsClient`. `Main.client.lua` wires input, movement and presentation. |
| `src/shared/` | `ReplicatedStorage.LootGoblins`. Shared rules, catalogue, sea and simulation modules. |
| `assets/` | `ReplicatedStorage.LootGoblinsAssets`. Reserved for source-controlled models and Factory Library installs. This game currently records zero Library installs. |
| `art/` | Original Blender scenes, exports, reference captures and manifest. Generated Luau mesh data maps through `src/client/Art14/`. |
| `tests/luau/` | `ServerStorage.LootGoblinsTests` in the test project. The play build excludes the test tree. |
| `.syfer/` | Current Factory Core metadata, shared-governance reader and pending Factory contributions. See [Factory origin](TEMPLATE_ORIGIN.md). |

The place is built from [default.project.json](../default.project.json) as `LootGoblinsTest001`. It builds the Port and raid world at runtime. Workspace streaming uses minimum radius 256 and target radius 2048. The server owns phases, treasure, scoring and rewards, unlocks, saving, and permission to invoke actions. Clients predict local motion and handle visuals and input. The driver simulates their boat under the existing network-ownership rules. The server still controls hull state and validates seat, action, range and cooldown where required. Read the relevant modules alongside [Config.lua](../src/shared/Config.lua) and [Archipelago.lua](../src/shared/Archipelago.lua) for exact live tuning.

## Scope and verification

Enrik kept the implemented progression, pets, gear and saved profiles and opened the product scope after V7. The current team's scope is recorded in [AGENTS.md](../AGENTS.md). Robux sales remain off. The [original proposal](history/ORIGINAL_VISION.md) is preserved as design history.

Earlier team multiplayer feedback informed V13.5. The current release still needs a representative three-player session covering extraction, spectating, late join and repeated rounds, plus 32-player performance, physical phone and controller input, V14 art and audio on target devices, and published-place data and purchases in an authorized test environment. Dated observations and historical limitations stay in the [reports](reports/). The [migration smoke test](reports/2026-11-30-factory-0.1.10-migration.md#evidence) also records the local startup warnings. The [pre-migration design](https://github.com/EnrikR2002/Loot-Goblins/blob/574ea053d628da660aaabd51c5b61bc2389d0276/docs/GAME_DESIGN.md) preserves earlier version-by-version descriptions.

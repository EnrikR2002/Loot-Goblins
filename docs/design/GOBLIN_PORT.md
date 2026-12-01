# The Goblin Port

The Port is the safe lobby south of the raid archipelago. It holds the Shipyard, menagerie, Goblin Wardrobe, Spyglass, quest and leaderboard areas, and the podium. The gangplank and the **JOIN NEXT RAID** button register players. The Spyglass and **WATCH** switch into a live raid spectator camera. The hall and menus can be used before opting in.

## Three Port games

| Game | Current rules |
| --- | --- |
| Tiny Boat Regatta | One lap of a ten-checkpoint course in the east water. The ramp crosses a reef, the Flume carries boats around a hairpin, and the Teeth offer a narrow shortcut. Reset returns to the last checkpoint. Pick the Racing Tub or borrow any of the ten class boats with its handling and course ability. The showroom's **TEST DRIVE IT** leads to the same selection. **FASTEST REGATTA** is Racing Tub only. Weekly personal and class times are separate, and class records do not pay prizes. |
| Cannon Golf | Six holes, par 16, scored in strokes. Aim low to skip across the water and high to lob. Hold and release to launch, steer in the air and use glide to stop skipping. Landing in the cup holes out on the stroke, landing elsewhere on the target adds a putt, and a splash costs a stroke and reloads the cannon. The board ranks fewest strokes. |
| Grapple Gauntlet | Run, jump, dash and swing through the platform course. Gold hooks show the next leg, a wide catch makes them easier to target, and reset returns players to their latest checkpoint. Route shortcuts can skip platforms. |

`Minigames.lua` handles registration, sessions and results with `PortGames.lua` and the game modules. Interact at a venue sign. **START NOW** skips the joining wait, **LEAVE** exits, and **AGAIN** starts another session. The Pet Derby, Treasure Toss, Target Ship Gallery and Crab Chaos were removed from play in V13.5. Existing records and previously earned Derby ownership remain in profiles. New quest rolls use the three current games. A removed daily quest is replaced when checked, after any earned claim is handled.

## Quests, boards and social play

The Captain's Quest Board has three daily and three weekly quests, with individual claims and **CLAIM ALL**. The Hall of Legends shows the week's Biggest Haul (best raid), the weekly Pirate Championship (best three raids), and the monthly Pirate Legends, plus previous winners. The Port games also publish eligible scores. Server board code writes ordered stores by period and uses durable history and once-only rewards. Studio uses temporary values if the corresponding APIs are unavailable.

Every goblin can use the lift to their own floating pet sanctuary, place decorations, visit other sanctuaries and send owned pets on expeditions. The menagerie has 42 pets. The wardrobe includes outfits, paint, trails, emotes, pet looks and starting gear. The player can challenge another person in the Port to a game. Invitations can be declined and the results allow a rematch. The server controls result and reward eligibility.

`Port.lua` builds the lobby, `PortHud.lua` and `PlayHud.lua` render its controls, and `Quests.lua`, `Leaderboards.lua`, `Sanctuary.lua` and `Challenges.lua` enforce progression. The old game's data and scoring keys are described in [progression and persistence](PROGRESSION_AND_PERSISTENCE.md).

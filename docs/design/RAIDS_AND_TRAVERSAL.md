# Raids and traversal

## From sign-up to results

The server's `Raid.lua`, `Port.lua` and shared `Lobby.lua` handle registration, the countdown, who participates and late entry. The countdown starts at 60 seconds when somebody signs up. When all signed-up players are aboard the Port's gangplank ship, the remaining wait can shorten to eight seconds. A player may spectate from the Port or join the current raid while at least two minutes remain on its clock. Leaving early returns the player to the Port, drops carried treasure and gives up that raid's gold and end-of-raid payout. Auto-join persists between rounds in the live session.

The skyship picks a route and gives 10 seconds to board, choose a cannon and aim while the cannons are locked. The opening launch window lasts 42 seconds including the moving pass. The raid's 360-second clock starts after the window. Cannon range is about 1,200 studs, so automatic deployment to a chosen island fires only as it comes within reach. Players can also aim the launcher directly or step off a wing. The flight system covers skyship cannons and island catapults. In launch flight, glide brakes and softens landing, dive speeds descent, and the sea can bounce a goblin up to three times. `Skyship.lua`, `Flight.lua`, `Dive.lua`, `SkyRoute.lua` and `Landing.lua` own the route, targeting and motion rules.

At time, the server ranks participants by banked gold, scores the win and sends raiders back to the Port. The winners go to the podium. `Progress.lua` and `Economy.lua` own the persistent side of the results.

## Treasure and pursuit

`Loot.lua` manages treasure at its spot, carried above a goblin, loose in the world, and banked. Hold **E** to prise treasure off its spot, or sweep a boat over loose treasure to collect it. The original values are 4–11 gold apart from the Golden Idol, worth 17. Untaken treasure can gain interest every 45 seconds, up to three increments. Bringing an item into the Hoard credits the carrier. A recently thrown item can also bank for the last holder within the server's credit window. Banked treasure can respawn on its island. The last 50 seconds multiply newly banked treasure by 1.25. Water coins convert at ten coins per gold with a six-gold raid cap.

Taking treasure raises shared Heat and triggers that treasure's `Troubles.lua` event. Higher Heat wakes or intensifies threats. Island creatures, guardians and pursuit forms have their own tell and counter. The Guardian can pursue the Golden Idol carrier in a speedboat. The Leviathan, Ghost Fleet and other sea pursuers extend the theft into an escape. At Goblin Cove's lantern buoys the sanctuary stops the chase. A guardian's damage can knock out a carrier, but the guardian never claims the item. A knockout drops it, holds the goblin down for five seconds, then gets them back up in place. Pursuers can stall in tight rocks, and the Temple Guardian is away from its island while at sea.

Every raid has one event type chosen from meteor showers, kraken, rogue waves, rogue armada, powder kegs, whirlpools, ghost portals and giant lightning. Episodes within the chosen event have different intensities. `WorldChaos.lua` applies hazards, `ChaosFx.lua` draws them, and `Impact.lua` centralizes hits and recovery. Ordinary storms, tornadoes, Navy patrols and sea creatures still exist alongside the raid event. Core warnings include water markers before impact and a screen-edge direction for active pursuers.

## Movement and boats

Running builds momentum without spending stamina. Sharp turns and stops lose it, while jumping and swinging can keep it. Stamina pays for the dash and one air jump per flight, and for a carrier's weaker sword swing. The grapple swings from high anchors, pulls toward some level or low targets, boards boats and can catch a carrier at short range. A successful catch drops the rival to the ground and opens a chance to take the treasure with **E**. Rivals can dash to evade. **Q** throws held treasure. Poltergoblin is disabled by `Config.POLTER_ENABLED`.

The ten player boat classes share one speed band and vary in hull, handling and ability. Each has a driver's bow gun. It mostly shoves rather than sinks rivals, and it is unavailable in the Port and home sanctuary. **R** uses the class ability on water and does a trick in the air. Clean landings can reward speed. A boosted hop is higher, a drift pays a burst when released, and driving over loose treasure picks it up. **B** calls the selected class to the shore beside the player. Players can change their selected boat in the Port or at the Hoard.

`BoatSim.lua` calculates motion for the server or current driver. `Boats.lua` owns seat and hull state, health, crashes, repair, sinking, respawn and handoff between driver and server. Use the server boat helpers to shove, move or damage boats. The Hero Skiff changes the look of the skiff while V10's hull, seats, gun and handling continue to run.

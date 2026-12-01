# World and presentation

## Runtime construction

[Archipelago.lua](../../src/shared/Archipelago.lua) holds island coordinates, rings and sea-region names for the build and map. The server builds `Workspace.LootGoblinsGenerated`, including the ground, structures, loot, threats, coins and effects. `World.lua`, `Islands.lua` and `IslandsFar.lua` own the island builds. `Landform.lua` and `Outlands.lua` shape terrain and points of interest, `WorldKit.lua` handles common building primitives, and `Seaways.lua` and `Searuns.lua` lay out reefs, currents, lanes, timed hoops, ramps and coin trails. Some persistent navigation landmarks and treasure cues remain readable through streaming. The map combines island difficulty and threats with dynamic markings, and the minimap helps navigate nearby.

`Sea.lua` shares the wave, current and shelter math between server and clients. `SeaNav.lua` samples finished terrain into a depth grid for routes and patrols. Skiffs and cutters can use shallower passages than a patrol ship. Green lamps mark useful gaps and current arrows show runs. Storms spawn moving cells and waterspouts. `Creatures.lua`, the bestiary modules, `Pursuit.lua` and `Navy.lua` own island creatures, chases and AI ship behavior. Geysers, ziplines, launch pads, levers, beacons and island catapults give alternate routes and counterplay. Keep exact settings in [Config.lua](../../src/shared/Config.lua).

## V14 art in the current place

The interface and world keep the sunlit, chunky storybook direction. The [art direction](../ART_DIRECTION.md) records visual standards and the [Blender pipeline](../../art/README.md) describes authoring and export. V14 adds three authored sets.

- **Harbour District.** Madame Ragwort's Wardrobe, the promenade, waterfront houses, boardwalk, jetty, rowboats, dock dressing and shore props.
- **Hero Skiff.** Planked hull, bellied sail and livery on a client visual skin. The original gameplay hull and the driver's controls remain in service.
- **Pebble Isle.** Rock shelves, pebble clusters, dune grass, wet sand and animated surf fitted to existing terrain.

`MeshKit.lua` builds editable meshes from versioned asset and layout data and can use a matching uploaded mesh ID when configured. `Renaissance.lua` loads zones by camera distance, releases mesh resources when leaving and hides the replaced art locally after successful builds. It keeps base art visible on fallback. The sets have vertex budgets in `Config.ART.BUDGET`. `K` toggles the comparison in Studio, and `Config.ART.V14` is the rollback switch. No uploaded V14 mesh IDs are configured in the manifest. In a published place, rendering the EditableMesh layer depends on Mesh/Image API permissions and the client budget. Test the fallback and the published setting on an authorized test place before treating the V14 layer as verified there.

Most feedback lives in `Hud.lua`, `Objective.lua`, `Danger.lua`, `Map.lua` and the local effects modules. The Wardrobe uses the game's own UI primitives in `Ui.lua`. Preserve the local look and use the Factory's UI workflow when making player-facing changes. Device controls, art performance, ocean and landmark readability, and sound by ear still need human observations on the current build.

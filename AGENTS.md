# SYFER game instructions

At the start of each Claude Code or Codex session in this game, run the following from the game root and read its entire output before answering or editing. A delegated worker uses the Factory revision and brief supplied by its lead.

```powershell
& ./.syfer/read-governance.ps1
```

If the session only permits read access, resolve `main` in `EnrikR2002/SYFER-Roblox-Factory` with the connected GitHub reader and read `FACTORY.md` and `factory/GAME_WORKFLOW.md` at that exact commit. Offline, read both from the last fetched `refs/remotes/origin/main` in `%USERPROFILE%\.syfer\governance.git` with `git show`. Disclose stale guidance and its revision. If neither source is available, report the access error before making changes that depend on Factory rules.

Apply the shared workflow alongside the game-specific instructions below.

## Loot Goblins team instructions

Ethan, Ninety and Enrik share the [Loot Goblins repository](https://github.com/EnrikR2002/Loot-Goblins). The shared Factory workflow governs preflight, approvals, migrations and finish. Keep the game's existing V14 systems and the team's approved open product scope. Loot Goblins is past its original prototype gate. The team's scope decision is recorded in [the game design](docs/GAME_DESIGN.md). Review major framework, dependency, folder, networking or data changes under the shared workflow.

### Game and asset layout

- The release project builds `build/LootGoblinsTest001.rbxlx`. The server creates the Port and raid world at runtime. Rojo serves the test project on `127.0.0.1:34872` for editing. Keep this game's project identity, streaming configuration and port.
- Save permanent Studio models under `assets/` or record an accessible asset reference and permissions. Rojo maps `assets/` to `ReplicatedStorage.LootGoblinsAssets`. V14 art uses original sources in `art/`, generated client data in `src/client/Art14/`, and the existing [art pipeline](art/README.md). Preserve the V10 fallback and edit generated mesh data through its source pipeline.
- [Game design](docs/GAME_DESIGN.md) and its system chapters describe current behavior. Keep dated changes and test evidence in [reports](docs/reports/). [Factory origin](docs/TEMPLATE_ORIGIN.md) records this game's legacy adoption. [Shared memory](docs/SHARED_MEMORY.md) explains local Knowledge retrieval and the snapshot used for public exports.

### Checks in this game

- Start with `./scripts/check.ps1` and `./scripts/spec.ps1`. The Studio Edit-mode entry is `print(require(game.ServerStorage.LootGoblinsTests.Runner).run().summary)`. The test mapping lives only in `test.project.json`. Four boat and pet model cases use `t.studioTest` in the shared runner because they require Roblox part properties or model bounds. The headless run lists them as Studio-only cases; in Studio, `Runner.run({ studioOnly = true })` runs just them (and any spec marked `-- spec: studio-only`), which is all Studio adds to `./scripts/spec.ps1 -Full`.
- Before opening Studio, check the Studio MCP list and running processes. Reuse this game's window if it is open. Start a visible copy with `./scripts/dev.ps1 -OpenStudio` for AI editing. Check that Rojo is either disconnected or connected to Loot Goblins before Play. Stop Play after verification.
- No AI playthroughs (Ninety's V13.3 brief, 2026-10-22): the team judged them too expensive for what they found. Validate with code review, StyLua/Selene, Rojo builds and the Luau specs in Studio Edit mode, use at most one Play start to read the console, and hand the team a short human playtest checklist. Ask before doing more. Never call an unplayed feature playtested.
- Verify a new save or purchases only in an explicitly approved test experience. Studio without API access uses temporary saves and preview items. Real purchases require products created by the experience owner. Keep the human three-player and device checks explicit.

### Team review and play

- Handle all Git work for Ethan and Ninety. The game checks pull requests to any base so stacked PRs get CI. If handling a stack, merge the approved parent, retarget the child before deleting the parent branch, then verify the child's checks. Never force-push a shared branch. Wait for explicit approval from the requesting teammate before merging.
- Teammates double-click **Play Loot Goblins** (`Play Loot Goblins.bat`), then press the blue **Play** button in Studio and press **H** for help. If their copy of Loot Goblins is open and needs rebuilding, ask them to close that window. Leave other games open. When showing a PR, prepare its branch and launch the game for them when possible.
- First-time setup and the three-player checklist are in [team setup](docs/TEAM_SETUP_PROMPT.md) and [workstation](docs/WORKSTATION.md). For feedback, ask what happened and for a screenshot of any red error.

# Your game guide and Factory Knowledge

Each game has **GAME_GUIDE.md**, a description of the game as it is now that you can read or give to any AI: its mechanics, controls, current decisions and limits, the team's quality checks, and a list of the dated change/test reports. **QUALITY_RUBRIC.md** in this public repository uses the reviewed, committed snapshot of shared checks and lessons.

Factory Knowledge is the reusable learning subsystem of the SYFER Roblox Factory. Its repository is `EnrikR2002/SYFER-Roblox-Knowledge`. Humans should not need to think of it as a separate system; the agent retrieves and contributes reusable lessons automatically as part of normal game work.

## Ethan and Ninety: everyday use

1. Open this game's folder in Codex or Claude Code.
2. Say what you want, or what felt confusing, unfair, slow, or fun.
3. Follow the AI's playtest steps and tell it what happened.

The AI checks Factory Knowledge, updates this game's documents, and shares useful lessons. It handles GitHub and files. You don't need to run commands or maintain another repo. First-time access can require accepting the Knowledge repository invitation or signing in; the AI will explain those clicks.

To use a different AI, say **"Open the latest game guide so I can give it to another AI."** Attach GAME_GUIDE.md to that AI and ask for ideas or critique. One attachment is enough for ideas and critique; add QUALITY_RUBRIC.md when you want the reviewed lessons too. Detailed source/runtime bug confirmation still requires code and tests. The guide is kept short enough to read: it lists each dated report by title instead of copying it in, and the reports stay in docs/reports/.

To fix misleading advice, say **"Audit our shared lessons about [topic] against the original evidence and fix them."** The AI preserves history and distinguishes an observed result from a guess or game preference.

## For the AI maintaining this game

`docs/GAME_DESIGN.md` and its `docs/design/` chapters is the editable game description; dated reports hold task evidence, and the separate prototype decision (where present) remains the human approval record. `manifest.json` records included chapters, appendices, the described gameplay revision, and source fingerprints. Fingerprints establish a snapshot, not that every source was audited or gameplay passed. Inspect changed systems, update their descriptions/evidence, then run `./scripts/memory.ps1 rebaseline`, which records the current fingerprints and exports. Dated reports are listed in the guide by title, newest first; they never override the current game description. The export refuses a description file or a guide over its size limit (AGENTS.md "Game documents"). Historical file paths can refer to files that have since been consolidated.

The Factory session preflight verifies or refreshes the local cache and returns relevant lessons. Use `./scripts/memory.ps1 read` to refresh it directly and the Factory's `scripts/find-lessons.ps1` for focused searches. This retrieves data from private [Factory Knowledge](https://github.com/EnrikR2002/SYFER-Roblox-Knowledge), without executing code downloaded from it. If retrieval fails, preserve the last snapshot, state it may be old, and continue independent work. Do not silently claim freshness.

After work, update affected sections in docs/GAME_DESIGN.md and dated evidence; run `./scripts/memory.ps1 export`. The normal project check includes offline guide freshness and memory regression checks. Never hand-edit generated GAME_GUIDE.md or QUALITY_RUBRIC.md. `docs/team-memory-snapshot.json` makes committed guides reproducible offline and in CI. The manifest sets `export_knowledge_from_cache` to `false` because Loot Goblins is public and the latest cache can contain private project information. The full refreshed snapshot lives in the ignored `.local/team-memory/` cache. Update the tracked snapshot only with content explicitly approved for public release.

For a genuinely reusable observation, add an attributed JSON record under `docs/learning/` using the Knowledge repository's examples. Link the source report at an exact pushed commit, name its test/observation method, and include applicability and limits. Run `./scripts/memory.ps1 submit` after the evidence is pushed. The helper verifies source access and creates or retries an idempotent lesson PR. Attach each created PR to the current work summary. Check whether it actually merged before saying the lesson is shared; otherwise report it as pending. Submitted local records stay durable in the game and are recognized on retry.

Routine new observations/hypotheses may publish automatically under the shared policy. Existing records, baseline standards, software, and team rules require normal human review. Game changes retain this game's merge/playtest rules. Nobody must run the full rubric after an unrelated edit or add excluded systems to satisfy it. No process runs after the AI session closes.

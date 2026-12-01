import copy
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("memory", Path(__file__).resolve().parents[1] / "scripts/memory.py")
memory = importlib.util.module_from_spec(spec)
spec.loader.exec_module(memory)


def note():
    return {"schema_version": 1, "id": "test-route-lesson", "title": "Test normal routes", "status": "observation", "game": "Example/Game", "date": "2026-10-12", "topics": ["testing"], "rubric_checks": ["CL-08"], "observation": "A blocked route was observed.", "recommendation": "Walk the intended route.", "applies_when": ["An objective has an approach route"], "limits": ["One route on one build"], "evidence": [{"kind": "human-feedback", "url": "https://github.com/Example/Game/blob/" + "a" * 40 + "/docs/report.md", "detail": "One tester encountered a blocked route."}]}


class MemoryTests(unittest.TestCase):
    def setUp(self):
        self.quiet = patch("builtins.print")
        self.quiet.start()
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.snapshot = {"schema_version": 1, "repository": "Example/Notebook", "revision": "b" * 40, "baseline": "# Quality\nCL-08\n", "notes": [note()]}

    def tearDown(self):
        self.quiet.stop()
        self.temp.cleanup()

    def game(self):
        memory.write(self.root / "src/server/Main.lua", "return {}\n")
        memory.write(self.root / "docs/GAME_DESIGN.md", "# Current game\nA playable route game.\n")
        memory.write(self.root / "docs/PROTOTYPE_TEST.md", "# Current state\nHuman fun is not tested.\n")
        config = {"schema_version": 1, "game_name": "Test Game", "repository": "Example/Game", "knowledge_repository": "Example/Notebook", "reviewed_gameplay_ref": "a" * 40, "chapters": ["docs/GAME_DESIGN.md"], "appendices": ["docs/PROTOTYPE_TEST.md"], "source_baseline": memory.source_hashes(self.root)}
        memory.write(self.root / "docs/game-guide/manifest.json", memory.json_text(config))
        memory.write(self.root / "docs/team-memory-snapshot.json", memory.json_text(self.snapshot))

    def library(self):
        memory.write(self.root / "library.json", memory.json_text({"schema_version": 1, "repository": "Example/Notebook", "automatic_authors": ["teammate"]}))
        memory.write(self.root / "rubric/BASE.md", self.snapshot["baseline"])
        memory.write(self.root / "lessons/test-route-lesson.json", memory.json_text(note()))
        memory.library_outputs(self.root)

    def test_valid_attributed_note(self):
        memory.validate_note(note())

    def test_unknown_format_is_preserved_and_rejected(self):
        record = note(); record["schema_version"] = 99
        with self.assertRaises(ValueError): memory.validate_note(record)

    def test_no_automatic_universal_claim(self):
        record = note(); record["status"] = "proven-for-every-game"
        with self.assertRaises(ValueError): memory.validate_note(record)

    def test_exact_commit_required(self):
        record = note(); record["evidence"][0]["url"] = "https://github.com/Example/Game/blob/main/docs/report.md"
        with self.assertRaises(ValueError): memory.validate_note(record)

    def test_evidence_method_required(self):
        record = note(); record["evidence"][0]["kind"] = "assumed"
        with self.assertRaises(ValueError): memory.validate_note(record)

    def test_limits_required(self):
        record = note(); record["limits"] = []
        with self.assertRaises(ValueError): memory.validate_note(record)

    def test_filename_escape_rejected(self):
        record = note(); record["id"] = "../../unsafe"
        with self.assertRaises(ValueError): memory.validate_note(record)

    def test_duplicate_id_rejected(self):
        with self.assertRaises(ValueError): memory.validate_library({"schema_version": 1, "repository": "Example/Notebook"}, "CL-08", [note(), note()])

    def test_unknown_check_rejected(self):
        with self.assertRaises(ValueError): memory.validate_library({"schema_version": 1, "repository": "Example/Notebook"}, "CL-01", [note()])

    def test_library_regeneration_is_deterministic(self):
        self.library()
        before = (self.root / "QUALITY_RUBRIC.md").read_bytes()
        memory.library_outputs(self.root)
        self.assertEqual(before, (self.root / "QUALITY_RUBRIC.md").read_bytes())

    def test_stale_generated_rubric_fails(self):
        self.library()
        memory.write(self.root / "QUALITY_RUBRIC.md", "outdated")
        with self.assertRaises(ValueError): memory.library_outputs(self.root, check=True)

    def test_game_guide_holds_the_description_and_checks_and_lists_reports(self):
        self.game()
        memory.write(self.root / "docs/reports/2026-10-12-test.md", "# Historical evidence\n" + "Important detail.\n" * 100)
        memory.export(self.root)
        guide = (self.root / "GAME_GUIDE.md").read_text(encoding="utf-8")
        self.assertIn("A playable route game.", guide)
        self.assertIn("Human fun is not tested", guide)
        self.assertIn("CL-08", guide)
        self.assertIn("- 2026-10-12: [Historical evidence](docs/reports/2026-10-12-test.md)", guide)
        self.assertNotIn("Important detail.", guide, "a report is listed, not copied in")
        self.assertNotIn("Test normal routes", guide, "lessons stay in the rubric")
        self.assertIn("Test normal routes", (self.root / "QUALITY_RUBRIC.md").read_text(encoding="utf-8"))
        self.assertIn("- [Current game](#current-game)", guide)
        memory.export(self.root, check=True)

    def test_split_description_is_included_in_order(self):
        self.game()
        memory.write(self.root / "docs/design/flight.md", "# Flight\nSkips across water.\n")
        memory.write(self.root / "docs/design/economy.md", "# Economy\nCoins buy cannons.\n")
        memory.export(self.root)
        guide = (self.root / "GAME_GUIDE.md").read_text(encoding="utf-8")
        positions = [guide.index(text) for text in ("A playable route game.", "Coins buy cannons.", "Skips across water.", "Human fun is not tested")]
        self.assertEqual(positions, sorted(positions), "overview, then docs/design/ by file name, then appendices")

    def test_export_rebases_chapter_links_to_the_guide_location(self):
        self.game()
        memory.write(
            self.root / "docs/design/flight.md",
            "# Flight\n[Code](../../src/server/Main.lua#L1) [Design](../GAME_DESIGN.md) "
            "[Flight](#flight) [Roblox](https://create.roblox.com/docs)\n",
        )

        memory.export(self.root)

        guide = (self.root / "GAME_GUIDE.md").read_text(encoding="utf-8")
        self.assertIn("[Code](src/server/Main.lua#L1) [Design](docs/GAME_DESIGN.md)", guide)
        self.assertIn("[Flight](#flight) [Roblox](https://create.roblox.com/docs)", guide)
        memory.export(self.root, check=True)

    def test_a_description_file_over_its_limit_is_refused_by_name(self):
        self.game()
        memory.write(self.root / "docs/design/siege.md", "# Siege\n" + "Phase notes pile up.\n" * 3000)
        with self.assertRaisesRegex(ValueError, r"docs/design/siege\.md is 62 KB \(limit 48\)"): memory.export(self.root)
        self.assertFalse((self.root / "GAME_GUIDE.md").exists())
        # The overview has a smaller limit once the description is split.
        memory.write(self.root / "docs/design/siege.md", "# Siege\nShort.\n")
        memory.write(self.root / "docs/GAME_DESIGN.md", "# Current game\n" + "Everything in one file.\n" * 1000)
        with self.assertRaisesRegex(ValueError, r"docs/GAME_DESIGN\.md is 23 KB \(limit 20\)"): memory.export(self.root)
        # A game can set its own limits in the manifest, where a reviewer sees the change.
        path = self.root / "docs/game-guide/manifest.json"
        config = memory.read_json(path); config["limits"] = {"overview_kb": 30, "guide_kb": 10}
        memory.write(path, memory.json_text(config))
        with self.assertRaisesRegex(ValueError, r"GAME_GUIDE\.md would be \d+ KB \(limit 10\)"): memory.export(self.root)
        config["limits"] = {"overview_kb": 30}
        memory.write(path, memory.json_text(config))
        memory.export(self.root)
        memory.export(self.root, check=True)

    def test_edited_source_requires_review(self):
        self.game(); memory.export(self.root)
        memory.write(self.root / "src/server/Main.lua", "return {changed = true}\n")
        with self.assertRaisesRegex(ValueError, "source changed"): memory.export(self.root)

    def test_rebaseline_accepts_reviewed_source(self):
        self.game(); memory.export(self.root)
        memory.write(self.root / "src/server/Main.lua", "return {changed = true}\n")
        memory.write(self.root / "src/server/New.lua", "return {}\n")
        memory.rebaseline(self.root)
        memory.export(self.root, check=True)

    def test_new_source_requires_review(self):
        self.game()
        memory.write(self.root / "src/server/New.lua", "return {}\n")
        with self.assertRaises(ValueError): memory.export(self.root)

    def test_deleted_source_requires_review(self):
        self.game(); (self.root / "src/server/Main.lua").unlink()
        with self.assertRaises(ValueError): memory.export(self.root)

    def test_updated_report_requires_export(self):
        self.game(); memory.export(self.root)
        memory.write(self.root / "docs/reports/2026-10-12-new.md", "# New observation\n")
        with self.assertRaisesRegex(ValueError, "stale"): memory.export(self.root, check=True)

    def test_snapshot_changes_reach_another_game(self):
        self.game(); memory.export(self.root)
        updated = copy.deepcopy(self.snapshot)
        updated["revision"] = "c" * 40
        second = note(); second["id"] = "new-other-game-lesson"; second["title"] = "Another game learned this"; second["game"] = "Example/OtherGame"
        updated["notes"].append(second)
        memory.write(self.root / ".local/team-memory/snapshot.json", memory.json_text(updated))
        memory.export(self.root)
        self.assertIn("Another game learned this", (self.root / "QUALITY_RUBRIC.md").read_text())
        memory.export(self.root, check=True)

    def cache_history(self):
        # A real notebook cache with two Knowledge commits, the older one first; returns both revisions.
        cache = self.root / ".local/team-memory/repository"; cache.mkdir(parents=True)
        git = ["git", "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"]
        memory.run(git + ["init", "-q"], cache)
        revisions = []
        for message in ("older", "newer"):
            memory.run(git + ["commit", "-q", "--allow-empty", "-m", message], cache)
            revisions.append(memory.run(["git", "rev-parse", "HEAD"], cache).strip())
        return revisions

    def at(self, revision, later=False):
        snapshot = copy.deepcopy(self.snapshot); snapshot["revision"] = revision
        if later:
            lesson = note(); lesson["id"] = "merged-later-lesson"; lesson["title"] = "A lesson merged later"; lesson["game"] = "Example/OtherGame"
            snapshot["notes"].append(lesson)
        return snapshot

    def assert_export_keeps_committed(self, committed, cached):
        # Factory issue #41: a cache behind the committed snapshot must not roll merged lessons back.
        memory.write(self.root / "docs/team-memory-snapshot.json", memory.json_text(committed))
        memory.write(self.root / ".local/team-memory/snapshot.json", memory.json_text(cached))
        before = (self.root / "docs/team-memory-snapshot.json").read_bytes()
        memory.export(self.root)
        self.assertEqual(before, (self.root / "docs/team-memory-snapshot.json").read_bytes())
        self.assertIn("A lesson merged later", (self.root / "QUALITY_RUBRIC.md").read_text())
        self.assertEqual(committed["revision"], memory.read_json(self.root / "docs/game-guide/freshness.json")["knowledge_revision"])
        memory.export(self.root, check=True)

    def test_export_keeps_a_newer_committed_snapshot_over_a_stale_cache(self):
        self.game(); older, newer = self.cache_history()
        self.assert_export_keeps_committed(self.at(newer, later=True), self.at(older))

    def test_export_keeps_a_committed_revision_the_cache_never_fetched(self):
        self.game(); older, _ = self.cache_history()
        self.assert_export_keeps_committed(self.at("d" * 40, later=True), self.at(older))

    def test_export_takes_a_cache_newer_than_the_committed_snapshot(self):
        self.game(); older, newer = self.cache_history()
        memory.write(self.root / "docs/team-memory-snapshot.json", memory.json_text(self.at(older)))
        memory.write(self.root / ".local/team-memory/snapshot.json", memory.json_text(self.at(newer, later=True)))
        memory.export(self.root)
        self.assertEqual(newer, memory.read_json(self.root / "docs/team-memory-snapshot.json")["revision"])
        self.assertIn("A lesson merged later", (self.root / "QUALITY_RUBRIC.md").read_text())
        memory.export(self.root, check=True)

    def test_public_export_keeps_reviewed_snapshot_when_private_cache_is_newer(self):
        self.game()
        manifest = self.root / "docs/game-guide/manifest.json"
        config = memory.read_json(manifest)
        config["export_knowledge_from_cache"] = False
        memory.write(manifest, memory.json_text(config))
        older, newer = self.cache_history()
        committed = self.root / "docs/team-memory-snapshot.json"
        memory.write(committed, memory.json_text(self.at(older)))
        before = committed.read_bytes()
        cache = self.root / ".local/team-memory/snapshot.json"
        memory.write(cache, memory.json_text(self.at(newer, later=True)))
        cached = cache.read_bytes()

        memory.rebaseline(self.root)

        self.assertEqual(before, committed.read_bytes())
        self.assertEqual(cached, cache.read_bytes())
        self.assertNotIn("A lesson merged later", (self.root / "QUALITY_RUBRIC.md").read_text())
        memory.export(self.root, check=True)

    def test_check_is_offline_and_does_not_refresh(self):
        self.game(); memory.export(self.root)
        with patch.object(memory, "api", side_effect=AssertionError("unexpected network")), patch.object(memory, "refresh", side_effect=AssertionError("unexpected refresh")):
            memory.export(self.root, check=True)

    def test_windows_newlines_do_not_make_ci_stale(self):
        self.game(); memory.export(self.root)
        source = self.root / "src/server/Main.lua"
        source.write_bytes(b"return {}\r\n")
        memory.export(self.root, check=True)

    def test_document_windows_newlines_do_not_make_ci_stale(self):
        self.game(); memory.export(self.root)
        chapter = self.root / "docs/GAME_DESIGN.md"
        chapter.write_bytes(chapter.read_bytes().replace(b"\n", b"\r\n"))
        memory.export(self.root, check=True)

    def test_relative_path_cannot_escape_game(self):
        with self.assertRaises(ValueError): memory.safe_path(self.root, "../outside.md")

    def test_initialization_cannot_overwrite_established_game(self):
        self.game()
        before = (self.root / "docs/game-guide/manifest.json").read_bytes()
        with self.assertRaises(ValueError): memory.initialize_guide(self.root)
        self.assertEqual(before, (self.root / "docs/game-guide/manifest.json").read_bytes())

    def test_new_scaffold_exports_without_claiming_source_review(self):
        self.game()
        path = self.root / "docs/game-guide/manifest.json"
        config = memory.read_json(path)
        config["source_baseline"] = {}
        config["reviewed_gameplay_ref"] = "Template-generated starter; game-specific mechanics not audited"
        memory.write(path, memory.json_text(config))
        memory.write(self.root / "docs/TEMPLATE_ORIGIN.md", "# Generated from known template\n")
        memory.initialize_guide(self.root)
        memory.export(self.root, check=True)
        self.assertIn("game-specific mechanics not audited", (self.root / "GAME_GUIDE.md").read_text())

    def test_network_failure_preserves_previous_snapshot(self):
        self.game()
        cache = self.root / ".local/team-memory/repository"; cache.mkdir(parents=True)
        saved = self.root / ".local/team-memory/snapshot.json"; memory.write(saved, memory.json_text(self.snapshot))
        before = saved.read_bytes()
        def failing_run(args, *unused, **kwargs):
            if "get-url" in args: return "https://github.com/Example/Notebook.git\n"
            raise ValueError("offline")
        with patch.object(memory, "run", side_effect=failing_run):
            with self.assertRaises(ValueError): memory.refresh(self.root)
        self.assertEqual(before, saved.read_bytes())

    def knowledge_cache(self, origin):
        # A real local Git cache for a game whose manifest already names the renamed Knowledge repository.
        self.root = Path(tempfile.mkdtemp(dir=self.temp.name))
        self.game()
        path = self.root / "docs/game-guide/manifest.json"
        config = memory.read_json(path); config["knowledge_repository"] = memory.KNOWLEDGE
        memory.write(path, memory.json_text(config))
        cache = self.root / ".local/team-memory/repository"; cache.mkdir(parents=True)
        memory.run(["git", "init", "-q"], cache)
        memory.run(["git", "remote", "add", "origin", origin], cache)
        kept = memory.run(["git", "hash-object", "-w", "--stdin"], cache, stdin="cached lesson data\n").strip()
        return cache, kept

    def refresh_offline(self):
        # Real Git for the cache checks; the network fetch is the first step after them.
        real_run = memory.run
        def run(args, *rest, **kwargs):
            if "fetch" in args: raise ValueError("offline")
            return real_run(args, *rest, **kwargs)
        with patch.object(memory, "run", side_effect=run):
            with self.assertRaisesRegex(ValueError, "offline"): memory.refresh(self.root)

    def assert_cache(self, cache, kept, origin):
        self.assertEqual(memory.run(["git", "remote", "get-url", "origin"], cache).strip(), origin)
        memory.run(["git", "cat-file", "-e", kept], cache)

    def test_former_knowledge_cache_is_repointed_and_kept(self):
        current = f"https://github.com/{memory.KNOWLEDGE}.git"
        for origin in ("https://github.com/EnrikR2002/Roblox-Team-Knowledge.git", "https://github.com/EnrikR2002/Roblox-Team-Knowledge", "git@github.com:EnrikR2002/Roblox-Team-Knowledge.git", "ssh://git@github.com/enrikr2002/roblox-team-knowledge.git"):
            with self.subTest(origin=origin):
                cache, kept = self.knowledge_cache(origin)
                self.refresh_offline()
                self.assert_cache(cache, kept, current)

    def test_current_knowledge_cache_is_unchanged(self):
        current = f"https://github.com/{memory.KNOWLEDGE}.git"
        cache, kept = self.knowledge_cache(current)
        self.refresh_offline()
        self.assert_cache(cache, kept, current)

    def test_unrelated_cache_is_rejected_and_kept(self):
        for origin in ("https://github.com/Stranger/Roblox-Team-Knowledge.git", "https://github.com/EnrikR2002/Roblox-Team-Knowledge-Fork.git", "https://example.com/EnrikR2002/Roblox-Team-Knowledge.git", "https://github.com/EnrikR2002/Other.git"):
            with self.subTest(origin=origin):
                cache, kept = self.knowledge_cache(origin)
                with self.assertRaisesRegex(ValueError, "different repository"): memory.refresh(self.root)
                self.assert_cache(cache, kept, origin)

    def test_former_cache_is_not_repointed_for_another_knowledge_repository(self):
        origin = "https://github.com/EnrikR2002/Roblox-Team-Knowledge.git"
        cache, kept = self.knowledge_cache(origin)
        path = self.root / "docs/game-guide/manifest.json"
        config = memory.read_json(path); config["knowledge_repository"] = "Example/Notebook"
        memory.write(path, memory.json_text(config))
        with self.assertRaisesRegex(ValueError, "different repository"): memory.refresh(self.root)
        self.assert_cache(cache, kept, origin)

    @unittest.skipUnless(shutil.which("powershell"), "Windows PowerShell 5.1 is not installed")
    def test_windows_powershell_wrapper_shows_stderr_and_keeps_exit_code(self):
        # A stand-in memory.py beside the real wrapper: prints to both streams, exits with the requested code.
        scripts = self.root / "scripts"; scripts.mkdir()
        shutil.copy(Path(__file__).resolve().parents[1] / "scripts/memory.ps1", scripts / "memory.ps1")
        memory.write(scripts / "memory.py", "import os, sys\nprint('normal output')\nprint('progress on stderr', file=sys.stderr)\nsys.exit(int(os.environ['MEMORY_STUB_EXIT']))\n")
        # The failure needs a caller that captures the wrapper's error stream (2>&1), as AI tools and scripts do.
        wrapper = str(scripts / "memory.ps1").replace("'", "''")
        command = f"try {{ & '{wrapper}' check 2>&1 | ForEach-Object {{ [string]$_ }}; exit 0 }} catch {{ [string]$_; exit 1 }}"
        for code in (0, 3):
            with self.subTest(exit_code=code):
                result = subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", command], capture_output=True, text=True, env={**os.environ, "MEMORY_STUB_EXIT": str(code)})
                output = result.stdout + result.stderr
                self.assertIn("normal output", output)
                self.assertIn("progress on stderr", output)
                self.assertEqual(result.returncode != 0, code != 0, output)
                self.assertEqual("needs attention" in output, code != 0, output)

    def test_protected_software_change_cannot_auto_merge(self):
        self.library()
        pr = {"state": "open", "base": {"ref": "main"}, "head": {"repo": {"full_name": "Example/Notebook"}, "sha": "c" * 40}, "user": {"login": "teammate"}, "changed_files": 1}
        with patch.object(memory, "api", side_effect=[pr, [{"filename": "scripts/memory.py", "status": "modified"}]]) as calls:
            with self.assertRaisesRegex(ValueError, "protected"): memory.auto_publish(self.root, 1)
            self.assertEqual(calls.call_count, 2)

    def test_existing_lesson_cannot_auto_be_overwritten(self):
        self.library()
        pr = {"state": "open", "base": {"ref": "main"}, "head": {"repo": {"full_name": "Example/Notebook"}}, "user": {"login": "teammate"}, "changed_files": 1}
        with patch.object(memory, "api", side_effect=[pr, [{"filename": "lessons/test-route-lesson.json", "status": "modified"}]]):
            with self.assertRaisesRegex(ValueError, "protected"): memory.auto_publish(self.root, 1)

    def test_fork_cannot_auto_publish(self):
        self.library()
        pr = {"state": "open", "base": {"ref": "main"}, "head": {"repo": {"full_name": "Stranger/Notebook"}}, "user": {"login": "teammate"}}
        with patch.object(memory, "api", return_value=pr) as calls:
            with self.assertRaises(ValueError): memory.auto_publish(self.root, 1)
            self.assertEqual(calls.call_count, 1)


if __name__ == "__main__":
    unittest.main()

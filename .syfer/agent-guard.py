"""SYFER agent guard (Factory Core): session checks for Claude Code and Codex.

The game's tracked `.claude/settings.json` and `.codex/config.toml` run this script on every
prompt and after every tool call:

    python .syfer/agent-guard.py claude     (Claude Code hook; JSON on stdin)
    python .syfer/agent-guard.py codex      (Codex hook; JSON on stdin)

Most of the time it prints nothing. It adds a short note to the agent's context when:

* a session starts while `.local/handoff/` holds a recent handoff: it names the newest file;
* a session starts while this computer still keeps personal memory or instruction files (Claude
  auto-memory for this repository, Codex memories, CLAUDE.local.md, AGENTS.override.md): team
  knowledge lives in Git, so the agent asks the human to move what is useful and delete them;
* the session's context has grown past 350k tokens in Claude or 200k in Codex (then every further
  100k): every call re-reads the whole context, so the agent should hand off to a fresh session.
  Claude Code 2.1.345 and later tell tool and Stop hooks the model's context window; when that
  window is smaller than 400k, the first line moves to 7/8 of it (175k for a 200k model), so it
  still comes before the session compacts;
* an edit to the game's Luau is what a team lesson is about (Core 0.1.25). The Factory's
  scripts/lesson-nudge.py decides that, for workers too; without that script nothing is said.

It never blocks a tool and never fails a turn: on any error it prints nothing and exits 0.
State (one small JSON file per session) lives in the ignored `.local/agent-guard/`.
It does not read plan usage: SYFER Overnight does that (Core 0.1.24).
Python standard library only. See factory/delegation/HANDOFF.md in the SYFER Factory.
"""
import glob
import hashlib
import importlib.util
import json
import os
import re
import sys
import time
from pathlib import Path

CONTEXT_FIRST = {'claude': 350_000, 'codex': 200_000}  # first context warning (games compact Codex at 300k)
CONTEXT_STEP = 100_000       # then one per this many more tokens
CONTEXT_SHARE = 7 / 8        # a smaller reported window: first warning at this share of it (350k of 400k)
TAIL_BYTES = 512 * 1024      # how much of the transcript to scan for the latest usage
HANDOFF_MAX_AGE = 14 * 86400 # handoff files older than this are not mentioned
HANDOFF_STEPS = ('save a handoff: write .local/handoff/<date>-<task>.md with what is done, the exact next step, '
                 'branch and worktree, uncommitted files, running tests or Studio state and pending approvals '
                 '(push the task branch only if the task already allows it)')


def now():
    return time.time()


# ---------------------------------------------------------------- leftover personal memory

PERSONAL_FILES = ('CLAUDE.local.md', 'AGENTS.override.md')


def leftover_memory(project_root):
    """Personal memory and instruction files that would make this computer's agent differ from the team's.

    * Claude Code auto-memory for this repository and its worktrees (~/.claude/projects/<slug>*/memory/*.md);
    * Codex memories, which are global to the computer (~/.codex/memories/ and memories_v2/, every *.md);
    * personal instruction files in the repository (CLAUDE.local.md, AGENTS.override.md).
    """
    found = []
    if project_root:
        projects = Path(os.environ.get('CLAUDE_CONFIG_DIR') or Path.home() / '.claude') / 'projects'
        slug = re.sub(r'[^A-Za-z0-9]', '-', str(project_root)).lower()
        try:
            for folder in projects.iterdir():
                name = folder.name.lower()
                if name == slug or name.startswith(slug + '--'):
                    found.extend(sorted((folder / 'memory').glob('*.md')))
        except OSError:
            pass
        for name in PERSONAL_FILES:
            if (Path(project_root) / name).is_file():
                found.append(Path(project_root) / name)
    codex = Path(os.environ.get('CODEX_HOME') or Path.home() / '.codex')
    for folder in ('memories', 'memories_v2'):
        try:
            found.extend(sorted((codex / folder).rglob('*.md')))
        except OSError:
            pass
    return found


def memory_message(files):
    places = set()
    for p in files:
        folders = [] if p.name in PERSONAL_FILES else [i for i, part in enumerate(p.parts) if part in ('memory', 'memories')]
        places.add(str(Path(*p.parts[:folders[-1] + 1])) if folders else str(p))
    places = sorted(places)
    return (f"SYFER memory check: this computer still keeps {len(files)} personal memory or instruction file(s) "
            f"outside Git ({'; '.join(places)}). The team keeps all knowledge in Git so every teammate's AI works from "
            f"the same files, and these copies drift and cost tokens. Before other work, tell the human. With their OK: "
            f"move anything useful that the repositories lack into the right repository file in this task's PR "
            f"(FACTORY.md, Every session) and open to-dos into GitHub issues, then delete those files. Codex memories "
            f"are shared by every project on this computer, so keep the human's non-SYFER notes unless they say otherwise.")


# ---------------------------------------------------------------- context size

CONTEXT_KEYS = ('input_tokens', 'cache_creation_input_tokens', 'cache_read_input_tokens')


def claude_input_tokens(usage):
    """Input tokens of one Claude API response. With an advisor call the response holds several model calls in
    usage.iterations, and the top-level counts are the sum of its 'message' calls, so the context is the largest
    single 'message' call (an 'advisor_message' is the advisor reading the transcript, not this session's context)."""
    iterations = usage.get('iterations')
    if isinstance(iterations, list):
        calls = [sum(item.get(k) or 0 for k in CONTEXT_KEYS) for item in iterations
                 if isinstance(item, dict) and item.get('type') == 'message']
        if calls:
            return max(calls)
    return sum(usage.get(k) or 0 for k in CONTEXT_KEYS)


def context_tokens(transcript_path):
    """Context size: the smallest input of the last three model calls in the session log (ignores one-off spikes)."""
    if not transcript_path:
        return None
    try:
        with open(transcript_path, 'rb') as handle:
            handle.seek(0, os.SEEK_END)
            size = handle.tell()
            handle.seek(max(0, size - TAIL_BYTES))
            lines = handle.read().decode('utf-8', errors='replace').splitlines()
    except OSError:
        return None
    totals = []
    for line in reversed(lines):
        if len(totals) == 3:
            break
        if '"usage"' not in line and 'token_count' not in line:
            continue
        try:
            entry = json.loads(line)
        except ValueError:
            continue
        if not isinstance(entry, dict):
            continue
        message = entry.get('message')
        if entry.get('type') == 'assistant' and isinstance(message, dict) and isinstance(message.get('usage'), dict):
            try:
                total = claude_input_tokens(message['usage'])
            except (TypeError, ValueError):
                continue
            if total:
                totals.append(int(total))
            continue
        payload = entry.get('payload')
        if isinstance(payload, dict) and payload.get('type') == 'token_count' and isinstance(payload.get('info'), dict):
            last = payload['info'].get('last_token_usage') or {}
            if last.get('input_tokens'):
                totals.append(int(last['input_tokens']))
    return min(totals) if totals else None


# ---------------------------------------------------------------- messages

def context_window(event):
    """The model's context window in tokens, as Claude Code 2.1.345+ passes it to tool, permission and Stop hooks
    (`context_window.context_window_size`), or None when the hook input does not carry a usable one."""
    window = event.get('context_window')
    size = window.get('context_window_size') if isinstance(window, dict) else None
    if isinstance(size, bool) or not isinstance(size, (int, float)) or size < 10_000:
        return None
    return int(size)


def context_first(provider, window):
    """The first context warning: the provider's fixed line, or 7/8 of a smaller known window."""
    first = CONTEXT_FIRST[provider]
    if window:
        first = min(first, int(window * CONTEXT_SHARE) // 1000 * 1000)
    return first


def context_message(tokens):
    return (f"SYFER context check: this session's context is about {tokens // 1000}k tokens, and every call re-reads "
            f"all of it. At the next safe point, {HANDOFF_STEPS}, and continue in a fresh session started from that "
            f"file instead of growing or compacting this one.")


# ---------------------------------------------------------------- team lessons

LESSON_CALLS = re.compile(r'\.luau?\b|find-lessons|session-preflight', re.I)


def lesson_note(event, game, state):
    """What the Factory's lesson-nudge.py says about the code this tool call wrote, or None."""
    if event.get('hook_event_name') != 'PostToolUse' or not LESSON_CALLS.search(json.dumps(event.get('tool_input'), default=str)):
        return None
    home = Path(os.environ.get('SYFER_HOME') or Path.home())
    for factory in (os.environ.get('SYFER_FACTORY'), home / '.syfer' / 'roblox-factory'):
        script = Path(factory) / 'scripts' / 'lesson-nudge.py' if factory else None
        if script and script.is_file():
            try:
                spec = importlib.util.spec_from_file_location('lesson_nudge', script)
                module = importlib.util.module_from_spec(spec)
                spec.loader.exec_module(module)
                return module.note(event, game, state)
            except Exception:  # a broken Factory checkout must not cost the other notes
                return None
    return None


# ---------------------------------------------------------------- state

def state_path(state_dir, provider, session_id):
    digest = hashlib.sha256(f'{provider}:{session_id}'.encode('utf-8')).hexdigest()[:20]
    return Path(state_dir) / f'{provider}-{digest}.json'


def load_state(path):
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_state(path, state):
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix('.tmp')
        tmp.write_text(json.dumps(state, separators=(',', ':')), encoding='utf-8')
        os.replace(tmp, path)
    except OSError:
        pass


# ---------------------------------------------------------------- main logic

def decide(provider, event, state, context=None, handoff=None, memory=None):
    """Update `state` for one hook event and return the note to add (or None)."""
    notes = []
    is_prompt = event.get('hook_event_name') == 'UserPromptSubmit'

    # 1. The first prompt of a session learns about the newest unfinished handoff.
    if is_prompt and handoff and not state.get('handoff_told'):
        state['handoff_told'] = True
        notes.append(f"SYFER handoff: unfinished work was saved in {handoff}. If the human asks to continue or resume, "
                     f"start from that file. Delete it once its task is finished or abandoned.")

    # 2. Leftover personal memory files: ask once per session to clear them.
    if is_prompt and memory and not state.get('memory_told'):
        state['memory_told'] = True
        notes.append(memory_message(memory))

    # 3. Context size: warn at the provider's first line, then every 100k more. Prompt hooks carry no window size,
    # so the last one a tool or Stop hook reported is kept in the state.
    window = context_window(event)
    if window:
        state['context_window'] = window
    if context:
        warned = state.get('context_warned', 0)
        first = context_first(provider, state.get('context_window'))
        threshold = first if not warned else warned + CONTEXT_STEP
        if context >= threshold:
            state['context_warned'] = context - (context - first) % CONTEXT_STEP
            notes.append(context_message(context))
    return ' '.join(notes) if notes else None


def answer(event, *notes):
    text = '\n'.join(n for n in notes if n)
    if text:
        name = event.get('hook_event_name') or 'PostToolUse'
        sys.stdout.write(json.dumps({'hookSpecificOutput': {'hookEventName': name, 'additionalContext': text}}))
    return 0


def main(argv):
    provider = argv[1] if len(argv) > 1 and argv[1] in ('claude', 'codex') else None
    if not provider:
        return 0
    state_dir = None
    if '--state' in argv:
        i = argv.index('--state')
        state_dir = argv[i + 1] if i + 1 < len(argv) else None
    if not state_dir:
        state_dir = Path(__file__).resolve().parents[1] / '.local' / 'agent-guard'
    try:
        event = json.loads(sys.stdin.read().lstrip('﻿') or '{}')
    except ValueError:
        return 0
    if not isinstance(event, dict):
        return 0
    session = str(event.get('session_id') or 'unknown')
    # Lessons keep a file of their own, because workers write it too and share the lead's session id.
    lessons = state_path(state_dir, f'{provider}-lessons', session)
    known = load_state(lessons)
    before = json.dumps(known)
    lesson = lesson_note(event, Path(__file__).resolve().parents[1], known)
    if json.dumps(known) != before:
        save_state(lessons, known)
    if event.get('agent_id') or event.get('agent_type'):
        return answer(event, lesson)  # a Claude subagent: its lead owns the session
    path = state_path(state_dir, provider, session)
    state = load_state(path)
    at = now()
    transcript = event.get('transcript_path') or state.get('transcript')
    if not transcript and provider == 'codex' and session != 'unknown':
        # Codex may not pass the log path; its rollout file name ends with the session id.
        home = os.environ.get('CODEX_HOME') or os.path.join(str(Path.home()), '.codex')
        matches = glob.glob(os.path.join(home, 'sessions', '*', '*', '*', f'rollout-*{session}.jsonl'))
        transcript = max(matches, key=os.path.getmtime) if matches else None
    if transcript:
        state['transcript'] = transcript
    handoff = None
    folder = Path(__file__).resolve().parents[1] / '.local' / 'handoff'
    try:
        recent = [p for p in folder.glob('*.md') if at - p.stat().st_mtime < HANDOFF_MAX_AGE]
        if recent:
            handoff = '.local/handoff/' + max(recent, key=lambda p: p.stat().st_mtime).name
    except OSError:
        pass
    note = decide(
        provider, event, state,
        context=context_tokens(transcript),
        handoff=handoff,
        memory=leftover_memory(os.environ.get('CLAUDE_PROJECT_DIR') or event.get('cwd') or Path(__file__).resolve().parents[1])
        if event.get('hook_event_name') == 'UserPromptSubmit' else None,
    )
    save_state(path, state)
    return answer(event, note, lesson)


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv))
    except Exception:  # never break the agent's turn
        sys.exit(0)

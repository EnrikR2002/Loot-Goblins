"""SYFER agent guard (Factory Core): usage and context checks for Claude Code and Codex.

The game's tracked `.claude/settings.json` and `.codex/config.toml` run this script on every
prompt and after every tool call:

    python .syfer/agent-guard.py claude     (Claude Code hook; JSON on stdin)
    python .syfer/agent-guard.py codex      (Codex hook; JSON on stdin)

Most of the time it prints nothing. It adds a short note to the agent's context when:

* a fresh subscription reading is at or above the handoff line (85% of the five-hour
  window or 95% of the weekly window): stop new work, save a handoff, end the turn;
* no fresh reading exists. Claude Desktop cannot hand its usage to a hook, so the guard
  asks the agent to call the desktop app's usage tool and reads the result. Codex usage
  is read here directly from the local Codex app-server, with no model call;
* a session starts while `.local/handoff/` holds a recent handoff: it names the newest file;
* a session starts while this computer still keeps personal memory or instruction files (Claude
  auto-memory for this repository, Codex memories, CLAUDE.local.md, AGENTS.override.md): team
  knowledge lives in Git, so the agent asks the human to move what is useful and delete them;
* the session's context has grown past 350k tokens in Claude or 200k in Codex (then every further
  100k): every call re-reads the whole context, so the agent should hand off to a fresh session.

It never blocks a tool and never fails a turn: on any error it prints nothing and exits 0.
State (one small JSON file per session) lives in the ignored `.local/agent-guard/`.
Python standard library only. See factory/delegation/USAGE.md in the SYFER Factory.
"""
import datetime as dt
import glob
import hashlib
import json
import os
import queue
import re
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

HANDOFF_PERCENT = {'five_hour': 85.0, 'weekly': 95.0}
WINDOW_NAMES = {'five_hour': 'five-hour', 'weekly': 'weekly'}
READING_TTL = 10 * 60        # a reading counts as fresh for this long
NUDGE_EVERY = 10 * 60        # ask for a new reading at most this often
NUDGE_EVERY_NEAR = 4 * 60    # ... or this often once usage is within 10 points of a line
CODEX_READ_EVERY = 5 * 60    # Codex: read the app-server at most this often
CONTEXT_FIRST = {'claude': 350_000, 'codex': 200_000}  # first context warning (games compact Codex at 300k)
CONTEXT_STEP = 100_000       # then one per this many more tokens
REMIND_EVERY_CALLS = 5       # above the line: a one-line reminder every N tool calls
TAIL_BYTES = 512 * 1024      # how much of the transcript to scan for the latest usage
HANDOFF_MAX_AGE = 14 * 86400 # handoff files older than this are not mentioned
USAGE_TOOL = 'mcp__ccd_session_mgmt__get_usage'
HANDOFF_STEPS = ('save a handoff: write .local/handoff/<date>-<task>.md with what is done, the exact next step, '
                 'branch and worktree, uncommitted files, running tests or Studio state and pending approvals '
                 '(push the task branch only if the task already allows it)')


def now():
    return time.time()


def parse_time(value):
    """ISO-8601 string or Unix seconds -> Unix seconds (None when unusable)."""
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return float(value) / 1000 if value > 1e11 else float(value)
    if isinstance(value, str) and value:
        try:
            return dt.datetime.fromisoformat(value.replace('Z', '+00:00')).timestamp()
        except ValueError:
            return None
    return None


def percent(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return float(value) if 0 <= value <= 1000 else None


# ---------------------------------------------------------------- readings

def reading_from_get_usage(response):
    """Parse the Claude desktop app's get_usage result, in whatever wrapping the hook delivers it."""
    found = []

    def walk(node, depth=0):
        if depth > 8:
            return
        if isinstance(node, str):
            text = node.strip()
            if text.startswith('{') and 'windows' in text:
                try:
                    walk(json.loads(text), depth + 1)
                except ValueError:
                    pass
        elif isinstance(node, dict):
            plan = node.get('plan')
            if isinstance(plan, dict) and isinstance(plan.get('windows'), list):
                found.append(plan)
            for value in node.values():
                walk(value, depth + 1)
        elif isinstance(node, list):
            for value in node:
                walk(value, depth + 1)

    walk(response)
    for plan in found:
        windows = {}
        for item in plan['windows']:
            if not isinstance(item, dict):
                continue
            label = str(item.get('label', '')).lower()
            used = percent(item.get('percentUsed'))
            if used is None:
                continue
            key = 'five_hour' if ('5-hour' in label or 'five' in label or 'session' in label) else ('weekly' if 'week' in label else None)
            if key is None:
                continue
            reset = parse_time(item.get('resetsAt'))
            previous = windows.get(key)
            if previous is None or used > previous['used']:
                windows[key] = {'used': used, 'resets_at': reset, 'label': item.get('label') or WINDOW_NAMES[key]}
        if windows:
            return {'observed_at': now(), 'source': 'get_usage', 'windows': windows}
    return None


def reading_from_statusline_cache(session_id):
    """Claude terminal sessions: the optional statusline capture written by usage-limits.py --capture."""
    if not session_id:
        return None
    root = Path(os.environ.get('LOCALAPPDATA') or os.environ.get('XDG_CACHE_HOME') or Path.home() / '.cache')
    path = root / 'syfer-factory' / 'usage-limits' / (hashlib.sha256(session_id.encode('utf-8')).hexdigest() + '.json')
    try:
        data = json.loads(path.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict) or data.get('session_id') != session_id:
        return None
    observed = parse_time(data.get('observed_at'))
    rate = data.get('rate_limits') if isinstance(data.get('rate_limits'), dict) else {}
    windows = {}
    for raw, key in (('five_hour', 'five_hour'), ('seven_day', 'weekly')):
        item = rate.get(raw)
        if isinstance(item, dict) and percent(item.get('used_percentage')) is not None:
            windows[key] = {'used': percent(item['used_percentage']), 'resets_at': parse_time(item.get('resets_at')), 'label': WINDOW_NAMES[key]}
    if observed is None or not windows:
        return None
    return {'observed_at': observed, 'source': 'statusline', 'windows': windows}


def codex_executable():
    found = shutil.which('codex')
    if found:
        return found
    # The Codex desktop app keeps its CLI outside PATH: %LOCALAPPDATA%\OpenAI\Codex\bin\<build>\codex.exe
    base = os.environ.get('LOCALAPPDATA')
    if base:
        candidates = glob.glob(os.path.join(base, 'OpenAI', 'Codex', 'bin', '*', 'codex.exe'))
        if candidates:
            return max(candidates, key=os.path.getmtime)
    return None


def codex_rate_limits(timeout=8.0):
    """Ask the local Codex app-server for the account's rate limits (no model call)."""
    exe = codex_executable()
    if not exe:
        raise RuntimeError('codex executable not found')
    flags = getattr(subprocess, 'CREATE_NO_WINDOW', 0)
    proc = subprocess.Popen([exe, 'app-server', '--listen', 'stdio://'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, encoding='utf-8', creationflags=flags)
    messages = queue.Queue()

    def reader():
        for line in proc.stdout:
            try:
                messages.put(json.loads(line))
            except ValueError:
                continue
        messages.put(None)

    threading.Thread(target=reader, daemon=True).start()
    deadline = time.monotonic() + timeout

    def send(obj):
        proc.stdin.write(json.dumps(obj) + '\n')
        proc.stdin.flush()

    def receive(ident):
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                raise TimeoutError('codex app-server timed out')
            try:
                msg = messages.get(timeout=left)
            except queue.Empty:
                raise TimeoutError('codex app-server timed out') from None
            if msg is None:
                raise RuntimeError('codex app-server closed')
            if isinstance(msg, dict) and msg.get('id') == ident:
                if 'error' in msg:
                    raise RuntimeError('codex app-server rejected the request')
                return msg.get('result') or {}

    try:
        send({'id': 1, 'method': 'initialize', 'params': {'clientInfo': {'name': 'syfer_agent_guard', 'version': '1.0'}}})
        receive(1)
        send({'method': 'initialized'})
        send({'id': 2, 'method': 'account/rateLimits/read'})
        return receive(2)
    finally:
        if proc.poll() is None:
            proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()


def reading_from_codex(data):
    buckets = data.get('rateLimitsByLimitId') if isinstance(data, dict) else None
    bucket = buckets.get('codex') if isinstance(buckets, dict) and isinstance(buckets.get('codex'), dict) else (data or {}).get('rateLimits')
    if not isinstance(bucket, dict) or bucket.get('limitId') not in (None, 'codex'):
        return None
    windows = {}
    for item in (bucket.get('primary'), bucket.get('secondary')):
        if not isinstance(item, dict):
            continue
        key = {300: 'five_hour', 10080: 'weekly'}.get(item.get('windowDurationMins'))
        used = percent(item.get('usedPercent'))
        if key and used is not None:
            windows[key] = {'used': used, 'resets_at': parse_time(item.get('resetsAt')), 'label': WINDOW_NAMES[key]}
    return {'observed_at': now(), 'source': 'codex app-server', 'windows': windows} if windows else None


def fresh(reading, at):
    if not isinstance(reading, dict):
        return False
    observed = reading.get('observed_at')
    if not isinstance(observed, (int, float)) or not 0 <= at - observed <= READING_TTL:
        return False
    return any(w.get('resets_at') is None or w['resets_at'] > at for w in reading.get('windows', {}).values())


def over_line(reading):
    """[(key, used)] for windows at or above their handoff line."""
    hits = []
    for key, window in (reading or {}).get('windows', {}).items():
        if key in HANDOFF_PERCENT and window.get('used') is not None and window['used'] >= HANDOFF_PERCENT[key]:
            hits.append((key, window['used']))
    return hits


def near_line(reading):
    return any(w.get('used') is not None and key in HANDOFF_PERCENT and w['used'] >= HANDOFF_PERCENT[key] - 10
               for key, w in (reading or {}).get('windows', {}).items())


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

def stop_message(hits, reading):
    parts = ', '.join(f"{WINDOW_NAMES[k]} usage is {used:.0f}% (line {HANDOFF_PERCENT[k]:.0f}%)" for k, used in hits)
    return (f"SYFER usage guard: {parts} [{reading.get('source')}]. Stop starting new work or workers. Finish only the "
            f"smallest safe unit, {HANDOFF_STEPS}, then tell the human it is saved and how to resume after the reset, "
            f"and end the turn. Continue past the line only if the human has said so in this session.")


def nudge_message(provider, error=None):
    if provider == 'claude':
        return (f"SYFER usage guard: no usage reading in the last {READING_TTL // 60} minutes. Call {USAGE_TOOL} now "
                f"(if it is not loaded: ToolSearch `select:{USAGE_TOOL}`); the guard reads its result. At 85% five-hour "
                f"or 95% weekly you must wrap up and hand off.")
    return (f"SYFER usage guard: Codex usage could not be read ({error or 'no reading'}). Check the usage display at "
            f"each milestone; at 85% five-hour or 95% weekly wrap up and hand off.")


def context_message(tokens):
    return (f"SYFER context check: this session's context is about {tokens // 1000}k tokens, and every call re-reads "
            f"all of it. At the next safe point, {HANDOFF_STEPS}, and continue in a fresh session started from that "
            f"file instead of growing or compacting this one.")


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

def decide(provider, event, state, at, desktop=True, codex_reader=None, statusline_reader=None, context=None, handoff=None,
           memory=None):
    """Update `state` for one hook event and return the note to add (or None).

    `event` is the hook input. Readers are injected for tests.
    """
    notes = []
    name = event.get('hook_event_name') or ''
    tool = event.get('tool_name') or ''
    is_prompt = name == 'UserPromptSubmit'
    if name == 'PostToolUse':
        state['calls'] = state.get('calls', 0) + 1

    # 1. Take in any new reading.
    reading = state.get('reading')
    if provider == 'claude':
        if tool == USAGE_TOOL or tool.endswith('__get_usage'):
            parsed = reading_from_get_usage(event.get('tool_response'))
            if parsed:
                parsed['observed_at'] = at
                reading = parsed
        if statusline_reader:
            cached = statusline_reader(event.get('session_id'))
            if cached and (not reading or cached['observed_at'] > reading.get('observed_at', 0)):
                reading = cached
    elif codex_reader:
        since = at - state.get('codex_read_at', 0)
        if since >= CODEX_READ_EVERY or (is_prompt and since >= 60):
            state['codex_read_at'] = at
            try:
                parsed = reading_from_codex(codex_reader())
                if parsed:
                    parsed['observed_at'] = at
                    reading = parsed
                    state.pop('codex_error', None)
            except Exception as exc:  # the guard must never break a turn
                state['codex_error'] = str(exc)[:120]
    state['reading'] = reading

    # 2. Over the line: stop. Full note on the first trigger and every prompt, a short reminder now and then.
    hits = over_line(reading) if fresh(reading, at) else []
    if hits:
        first = not state.get('triggered_at')
        state.setdefault('triggered_at', at)
        if first or is_prompt or tool.endswith('get_usage'):
            notes.append(stop_message(hits, reading))
        elif state.get('calls', 0) % REMIND_EVERY_CALLS == 0:
            notes.append('SYFER usage guard: still above the handoff line; finish the safe unit, save the handoff and end the turn.')
    else:
        state.pop('triggered_at', None)
        # 3. No fresh reading: ask for one (Claude Desktop), or report the Codex failure once.
        if not fresh(reading, at):
            interval = NUDGE_EVERY_NEAR if near_line(reading) else NUDGE_EVERY
            if provider == 'claude' and desktop and at - state.get('nudged_at', 0) >= interval:
                state['nudged_at'] = at
                notes.append(nudge_message('claude'))
            elif provider == 'codex' and state.get('codex_error') and not state.get('codex_error_reported'):
                state['codex_error_reported'] = True
                notes.append(nudge_message('codex', state['codex_error']))
            elif provider == 'claude' and not desktop and not state.get('terminal_reported'):
                state['terminal_reported'] = True
                if os.environ.get('CLAUDE_CODE_REMOTE') == 'true':
                    notes.append('SYFER usage guard: cloud session, where no usage reading is available. Keep to the one '
                                 'task you were given, and push your branch with a handoff in the PR at each milestone '
                                 '(factory/CLOUD.md).')
                else:
                    notes.append('SYFER usage guard: no usage reading in this terminal session (set up the statusline capture '
                                 'in factory/delegation/USAGE.md, or ask the human to watch /usage). At 85% five-hour or '
                                 '95% weekly wrap up and hand off.')

    # 4. The first prompt of a session learns about the newest unfinished handoff.
    if is_prompt and handoff and not state.get('handoff_told'):
        state['handoff_told'] = True
        notes.append(f"SYFER handoff: unfinished work was saved in {handoff}. If the human asks to continue or resume, "
                     f"start from that file. Delete it once its task is finished or abandoned.")

    # 5. Leftover personal memory files: ask once per session to clear them.
    if is_prompt and memory and not state.get('memory_told'):
        state['memory_told'] = True
        notes.append(memory_message(memory))

    # 6. Context size: warn at the provider's first line, then every 100k more.
    if context:
        warned = state.get('context_warned', 0)
        first = CONTEXT_FIRST[provider]
        threshold = first if not warned else warned + CONTEXT_STEP
        if context >= threshold:
            state['context_warned'] = context - (context - first) % CONTEXT_STEP
            notes.append(context_message(context))
    return ' '.join(notes) if notes else None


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
    if event.get('agent_id') or event.get('agent_type'):
        return 0  # a Claude subagent: its lead owns usage decisions
    session = str(event.get('session_id') or 'unknown')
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
        provider, event, state, at,
        desktop=os.environ.get('CLAUDE_CODE_ENTRYPOINT', '').startswith('claude-desktop'),
        codex_reader=codex_rate_limits if provider == 'codex' else None,
        statusline_reader=reading_from_statusline_cache if provider == 'claude' else None,
        context=context_tokens(transcript),
        handoff=handoff,
        memory=leftover_memory(os.environ.get('CLAUDE_PROJECT_DIR') or event.get('cwd') or Path(__file__).resolve().parents[1])
        if event.get('hook_event_name') == 'UserPromptSubmit' else None,
    )
    save_state(path, state)
    if note:
        name = event.get('hook_event_name') or 'PostToolUse'
        sys.stdout.write(json.dumps({'hookSpecificOutput': {'hookEventName': name, 'additionalContext': note}}))
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv))
    except Exception:  # never break the agent's turn
        sys.exit(0)

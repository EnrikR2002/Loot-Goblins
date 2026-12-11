#!/usr/bin/env bash
# SYFER Factory Core: prepares a cloud agent session in this game (factory/CLOUD.md in the Factory).
# Claude Code on the web runs it at session start (.claude/settings.json, SessionStart); Codex cloud runs it from the
# environment's install script (factory/cloud/setup.sh). On a local computer it does nothing.
#   1. installs the Roblox tools pinned in rokit.toml (.syfer/cloud/tools.py);
#   2. refreshes the Factory governance cache, the Factory tooling checkout and the Knowledge cache from GitHub, so the
#      session reader and preflight work even where the agent itself has no GitHub access (Codex: only setup does).
#      SYFER_GITHUB_TOKEN, when set, is sent to github.com for these reads only and is never written to disk;
#   3. prints one status line the agent reads (Claude adds a SessionStart hook's output to its context).
# Tools and caches go under $SYFER_HOME when it is set (Codex: its home and /opt are read-only), else under $HOME.
# It never fails the session: a step that cannot finish is named in the status line with what to do.
set -uo pipefail
if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ] && [ "${SYFER_CLOUD:-}" != "1" ]; then exit 0; fi
cd "$(dirname "$0")/../.." || exit 0
expected_setup=2 # factory/cloud/setup.sh's SYFER_CLOUD_SETUP that this Core expects
notes=()

home="${SYFER_HOME:-$HOME}"
if ! mkdir -p "$home/.syfer" 2>/dev/null || [ ! -w "$home/.syfer" ]; then
    notes+=("$home is read-only: set the environment variable SYFER_HOME to a writable folder the environment keeps (Codex: /workspace/.syfer-home, factory/CLOUD.md)")
fi
prefix=/opt/syfer
[ -f "$prefix/setup-version" ] || prefix="$home/opt"
path_hint=""
case ":$PATH:" in *":$home/bin:"*) ;; *) [ -d "$home/bin" ] && path_hint=yes ;; esac
export PATH="$home/bin:$home/.rokit/bin:$PATH"

machine=$(cat "$prefix/setup-version" 2>/dev/null || echo none)
if [ "$machine" = none ]; then
    notes+=("the environment's SYFER setup has not run: pwsh and Blender are missing (factory/cloud/setup.sh, factory/CLOUD.md)")
elif [ "$machine" -lt "$expected_setup" ] 2>/dev/null; then
    notes+=("the environment's setup script is version $machine; this game expects $expected_setup (run the current factory/cloud/setup.sh)")
fi

if [ -n "${SYFER_GITHUB_TOKEN:-}" ]; then
    # Only for the git commands below (Git reads config from the environment); nothing is stored.
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="http.https://github.com/.extraheader"
    GIT_CONFIG_VALUE_0="AUTHORIZATION: basic $(printf 'x-access-token:%s' "$SYFER_GITHUB_TOKEN" | base64 -w0)"
    export GIT_CONFIG_VALUE_0
fi
export GIT_TERMINAL_PROMPT=0

tools=$(python3 .syfer/cloud/tools.py rokit.toml 2>&1) || notes+=("Roblox tools did not all install: ${tools##*: }")

factory="$home/.syfer/roblox-factory"
# Codex, and a Claude session that holds several repositories, clone the Factory beside the game (at its main branch).
# Where GitHub itself is out of reach, the governance cache and the tooling checkout come from that clone.
sibling="$(cd .. && pwd)/SYFER-Roblox-Factory"
if [ -d "$sibling/.git" ] && [ -w "$home/.syfer" ]; then
    cache="$home/.syfer/governance.git"
    if [ ! -d "$cache" ]; then
        git init --quiet --bare "$cache" &&
            git --git-dir="$cache" config remote.origin.url https://github.com/EnrikR2002/SYFER-Roblox-Factory.git
    fi
    git --git-dir="$cache" fetch --quiet --no-tags "$sibling" "+HEAD:refs/remotes/origin/main" 2>/dev/null
    [ -e "$factory" ] || ln -s "$sibling" "$factory"
fi

governance="not refreshed"
if command -v pwsh >/dev/null 2>&1; then
    reader=$(pwsh -NoProfile -NonInteractive -File .syfer/read-governance.ps1 2>&1)
    if header=$(echo "$reader" | grep -m1 '^Factory governance'); then
        governance=$(echo "$header" | sed -E 's/^Factory governance \| main ([0-9a-f]{7})[0-9a-f]* .*/Factory main \1/')
        if echo "$reader" | grep -q 'STALE'; then governance="$governance (cached: GitHub fetch failed)"; fi
    else
        notes+=("the Factory governance read failed (GitHub access to EnrikR2002/SYFER-Roblox-Factory, factory/CLOUD.md)")
    fi
fi

if [ -d "$factory/.git" ]; then
    git -C "$factory" -c credential.interactive=false fetch --quiet origin main 2>/dev/null &&
        { [ -n "$(git -C "$factory" status --porcelain 2>/dev/null)" ] || git -C "$factory" merge --quiet --ff-only origin/main 2>/dev/null; }
elif [ -w "$home/.syfer" ]; then
    git -c credential.interactive=false clone --quiet --filter=blob:none https://github.com/EnrikR2002/SYFER-Roblox-Factory.git "$factory" 2>/dev/null ||
        notes+=("no Factory tooling checkout at $factory (preflight and Library installs need it)")
fi

if command -v pwsh >/dev/null 2>&1 && [ -f scripts/memory.ps1 ]; then
    pwsh -NoProfile -NonInteractive -File scripts/memory.ps1 read >/dev/null 2>&1 || notes+=("the Knowledge cache was not refreshed")
fi

if [ -n "${CLAUDE_ENV_FILE:-}" ]; then echo "export PATH=\"$home/bin:$home/.rokit/bin:\$PATH\"" >>"$CLAUDE_ENV_FILE"; fi
if [ -n "$path_hint" ] && [ -z "${CLAUDE_ENV_FILE:-}" ]; then
    notes+=("pwsh, blender and the Roblox tools are in $home/bin and $home/.rokit/bin: start each shell command with export PATH=\"$home/bin:$home/.rokit/bin:\$PATH\"")
fi

blender=$( [ -x "$prefix/blender/blender" ] && cat "$prefix/blender/.syfer-version" 2>/dev/null || echo missing)
pwsh_version=$(pwsh -NoProfile -Command '$PSVersionTable.PSVersion.ToString()' 2>/dev/null || echo missing)
echo "SYFER cloud session (Linux): read factory/CLOUD.md from the Factory for what runs here and what goes back to the PC." \
    "pwsh $pwsh_version, Blender $blender, ${tools#Roblox tools: }, $governance."
for note in "${notes[@]}"; do echo "SYFER cloud: $note."; done
exit 0

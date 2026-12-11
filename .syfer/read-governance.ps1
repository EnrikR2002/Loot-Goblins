# Reads approved Markdown from Factory main. No game or Factory working tree is changed.
$ErrorActionPreference = 'Stop'
$url = 'https://github.com/EnrikR2002/SYFER-Roblox-Factory.git'
# %USERPROFILE% on Windows; on Linux (cloud sessions, factory/CLOUD.md) $SYFER_HOME where the environment sets it (a
# read-only home), else $HOME.
$directory = Join-Path $(if ($env:USERPROFILE) { $env:USERPROFILE } elseif ($env:SYFER_HOME) { $env:SYFER_HOME } else { $HOME }) '.syfer'
$cache = Join-Path $directory 'governance.git'
$ref = 'refs/remotes/origin/main'
$documents = 'FACTORY.md', 'factory/GAME_WORKFLOW.md'
[IO.Directory]::CreateDirectory($directory) | Out-Null

# Two clients can start in different games at once, including on the first use.
$lockPath = Join-Path $directory 'governance.lock'
$deadline = [DateTime]::UtcNow.AddSeconds(60)
do {
    try {
        $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
        break
    } catch [IO.IOException] {
        if ([DateTime]::UtcNow -ge $deadline) { throw "Factory governance cache is busy: $cache. Retry the reader." }
        Start-Sleep -Milliseconds 200
    }
} while ($true)

$previousEncoding = [Console]::OutputEncoding
$previousPrompt = $env:GIT_TERMINAL_PROMPT
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $env:GIT_TERMINAL_PROMPT = '0'
    if (!(Test-Path -LiteralPath $cache)) {
        & git init --quiet --bare $cache
        if ($LASTEXITCODE -ne 0) { throw "Could not initialize Factory governance cache at $cache." }
        & git "--git-dir=$cache" config remote.origin.url $url
        if ($LASTEXITCODE -ne 0) { throw "Could not identify the Factory cache at $cache." }
    }
    $bare = & git "--git-dir=$cache" rev-parse --is-bare-repository
    $origin = & git "--git-dir=$cache" config --local --get remote.origin.url
    if ($LASTEXITCODE -ne 0 -or $bare -ne 'true' -or $origin -cne $url) {
        throw "Unexpected Factory cache at $cache. Preserve it and check its origin."
    }
    # A game needs two documents, even when the Factory Library contains large binary assets.
    # The + updates only the disposable remote-tracking ref (depth 1 has no ancestry to compare).
    # Git records the named remote as a promisor and materializes only the requested blobs.
    & git "--git-dir=$cache" -c credential.interactive=false fetch --quiet --no-tags --no-recurse-submodules --no-write-fetch-head --depth=1 --filter=blob:none origin "+refs/heads/main:$ref"
    $fresh = $LASTEXITCODE -eq 0
    $revision = & git "--git-dir=$cache" rev-parse --verify "${ref}^{commit}"
    if ($LASTEXITCODE -ne 0) { throw "No approved Factory revision is available. Check network access and GitHub sign-in for $url." }
    if (!$fresh) { Write-Warning "STALE: Factory refresh failed. Using last fetched main at $revision." }
    # Resolve once so every file, including later task-specific reads, is from the same revision.
    $sections = foreach ($document in $documents) {
        $body = & git "--git-dir=$cache" -c credential.interactive=false show "${revision}:$document"
        if ($LASTEXITCODE -ne 0 -or !$body) { throw "Factory main at $revision could not supply $document. Check access and the Factory rollout." }
        $body
    }
    Write-Output "Factory governance | main $revision | Git directory: $cache"
    Write-Output $sections
} finally {
    $env:GIT_TERMINAL_PROMPT = $previousPrompt
    [Console]::OutputEncoding = $previousEncoding
    $lock.Dispose()
}

# Runs the Luau specs outside Studio: rebuilds the tests place from test.project.json, then runs tests/luau/Runner.lua
# in Lune (scripts/spec.luau). Prints one summary line plus each failure and exits 1 when a spec fails.
#   ./scripts/spec.ps1                 every spec, quick tier (tests/luau/Runner.lua: sweeps thinned for iteration)
#   ./scripts/spec.ps1 -Filter Voyage  only specs whose file name contains "Voyage" ("Lip,Sea": either)
#   ./scripts/spec.ps1 -Changed        only the specs that load a file changed since origin/main (committed or not; -Base
#                                      for another ref): what each spec loaded is recorded on every run, and a spec with no
#                                      record yet runs. A change to the runner, a project file or a non-script asset runs all.
#   ./scripts/spec.ps1 -Full           the full tier: every sweep at every value, before merging
#   -Jobs N                            worker processes (default: one per physical core, at most 6; -Jobs 1 runs in one).
#                                      Specs go to the next free worker, longest first by their last recorded time.
# stderr ends with the slowest tests. One spec run at a time on this computer, stopped after -TimeoutMinutes (default 20,
# 75 for every spec in the full tier; common.ps1, Invoke-BoundedLune).
param(
    [string]$Filter,
    [double]$TimeoutMinutes = 0,
    [switch]$Full,
    [int]$Jobs = 0,
    [switch]$Changed,
    [string]$Base = 'origin/main'
)
. (Join-Path $PSScriptRoot 'common.ps1')
$testsPlace = $PlaceFile -replace '\.rbxlx$', 'Tests.rbxlx'

# The specs a change since $Base can reach, or $null for all of them (with the reason on stderr).
function Get-ChangedSpecs {
    param([string]$RecordDir)
    $depsFile = Join-Path $RecordDir 'spec-deps.json'
    if (!(Test-Path -LiteralPath $depsFile)) {
        [Console]::Error.WriteLine('-Changed: no spec has a record of what it loads yet, so every spec runs (this run records them).')
        return $null
    }
    $deps = Get-Content -LiteralPath $depsFile -Raw | ConvertFrom-Json
    $mergeBase = (git merge-base HEAD $Base 2>$null)
    if ($LASTEXITCODE -ne 0 -or !$mergeBase) { throw "-Changed: no common ancestor with $Base. Fetch it, or pass -Base <ref>." }
    $files = @(git diff --name-only $mergeBase) + @(git ls-files --others --exclude-standard) |
        ForEach-Object { $_.Replace('\', '/') } | Where-Object { $_ } | Sort-Object -Unique
    if ($files.Count -eq 0) { return , @() }
    foreach ($file in $files) {
        if ($file -match '^(scripts/(spec\.luau|spec\.ps1|common\.ps1)|tests/luau/Runner\.lua|rokit\.toml)$' -or $file -match '\.project\.json$') {
            [Console]::Error.WriteLine("-Changed: $file changed, so every spec runs.")
            return $null
        }
        if ($file -match '^assets/' -and $file -notmatch '\.(lua|luau|md)$') {
            [Console]::Error.WriteLine("-Changed: the asset $file changed and specs can read assets directly, so every spec runs.")
            return $null
        }
    }
    # Which instance each file builds, from Rojo's own map of the tests place.
    $map = & (Get-Tool 'rojo') sourcemap test.project.json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'rojo sourcemap failed.' }
    $instances = @{}
    $walk = {
        param($node, [string]$path)
        foreach ($filePath in @($node.filePaths)) {
            if ($filePath) { $instances[$filePath.Replace('\', '/')] = $path }
        }
        foreach ($child in @($node.children)) {
            if ($child) { & $walk $child $(if ($path) { "$path.$($child.name)" } else { $child.name }) }
        }
    }
    & $walk $map ''
    $specFiles = @(Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'tests/luau/Specs') -Filter '*.lua')
    # Specs that read script text (.Source) rather than require it: any script change runs them (they are quick).
    $readers = @($specFiles | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match '\.Source\b' } | ForEach-Object { $_.BaseName })
    $selected = New-Object 'System.Collections.Generic.HashSet[string]'
    $known = @{}
    foreach ($property in $deps.PSObject.Properties) { $known[$property.Name] = @($property.Value) }
    foreach ($spec in $specFiles) {
        if (!$known.ContainsKey($spec.BaseName)) { [void]$selected.Add($spec.BaseName) } # never recorded: run it
    }
    foreach ($file in $files) {
        if ($file -notmatch '\.(lua|luau)$') { continue }
        $instance = $instances[$file]
        if (!$instance) {
            if ($file -match '^(src|tests|assets)/') {
                [Console]::Error.WriteLine("-Changed: $file is not in the tests place (removed or renamed?), so every spec runs.")
                return $null
            }
            continue # tooling outside the place (scripts/*.luau)
        }
        foreach ($name in $known.Keys) {
            if ($known[$name] -contains $instance) { [void]$selected.Add($name) }
        }
        if ($file -match '^tests/luau/Specs/(.+)\.lua$') { [void]$selected.Add($Matches[1]) }
        foreach ($reader in $readers) { [void]$selected.Add($reader) }
    }
    $names = @($selected | Where-Object { Test-Path -LiteralPath (Join-Path $ProjectRoot "tests/luau/Specs/$_.lua") } | Sort-Object)
    $short = (git rev-parse --short $mergeBase)
    [Console]::Error.WriteLine(("-Changed: {0} of {1} specs reach the {2} file(s) changed since {3}: {4}" -f $names.Count, $specFiles.Count, $files.Count, $short, ($names -join ' ')))
    return , $names
}

Push-Location $ProjectRoot
try {
    New-Item -ItemType Directory -Path (Split-Path -Parent $testsPlace) -Force | Out-Null
    # Spec times and what each spec loads are kept in the repository's shared Git directory, so every worktree has them.
    $recordDir = $null
    $gitCommon = (git rev-parse --git-common-dir 2>$null)
    if ($LASTEXITCODE -eq 0 -and $gitCommon) { $recordDir = Join-Path (Resolve-Path -LiteralPath $gitCommon).Path 'syfer-specs' }
    $only = $null
    if ($Changed) {
        if (!$recordDir) { throw '-Changed needs a Git repository.' }
        $only = Get-ChangedSpecs -RecordDir $recordDir
    }
    if ($null -ne $only -and $only.Count -eq 0) {
        Write-Output 'No spec reaches the changed files.'
        $code = 0
    } else {
        if ($Jobs -le 0) { $Jobs = [math]::Max(1, [math]::Min(6, [int]([Environment]::ProcessorCount / 2))) }
        # Always rebuild: a spec run against a stale place reports on code that no longer exists.
        $build = { Invoke-Checked (Get-Tool 'rojo') @('build', 'test.project.json', '--output', $testsPlace) | Out-Null }
        $script = Join-Path $PSScriptRoot 'spec.luau'
        $arguments = @('run', $script, $testsPlace, "--jobs=$Jobs", "--script=$script", ('--lune=' + (Get-Tool 'lune')))
        if ($recordDir) { $arguments += "--record=$recordDir" }
        if ($Filter) { $arguments += $Filter }
        if ($null -ne $only) { $arguments += ('--only=' + ($only -join ',')) }
        if ($Full) { $arguments += '--full' }
        if ($TimeoutMinutes -le 0) { $TimeoutMinutes = if ($Full -and !$Filter -and $null -eq $only) { 75 } else { 20 } }
        # A failing spec is a normal result (exit 1), not a script error. 'Continue' keeps Windows PowerShell 5.1 from
        # turning what specs print to stderr into a terminating error when the caller captures it (2>&1).
        $ErrorActionPreference = 'Continue'
        Invoke-BoundedLune -Arguments $arguments -TimeoutMinutes $TimeoutMinutes -Prepare $build
        $code = $LASTEXITCODE
    }
} finally { $ErrorActionPreference = 'Stop'; Pop-Location }
exit $code

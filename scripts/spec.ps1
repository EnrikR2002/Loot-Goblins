# Runs the Luau specs outside Studio: rebuilds the tests place from test.project.json, then runs tests/luau/Runner.lua
# in Lune (scripts/spec.luau). Prints one summary line plus each failure and exits 1 when a spec fails.
#   ./scripts/spec.ps1                 every spec
#   ./scripts/spec.ps1 -Filter Voyage  only specs whose file name contains "Voyage"
# One Lune run at a time, stopped after -TimeoutMinutes (default 20; common.ps1, Invoke-BoundedLune).
param([string]$Filter, [double]$TimeoutMinutes = 20)
. (Join-Path $PSScriptRoot 'common.ps1')
$testsPlace = $PlaceFile -replace '\.rbxlx$', 'Tests.rbxlx'
Push-Location $ProjectRoot
try {
    New-Item -ItemType Directory -Path (Split-Path -Parent $testsPlace) -Force | Out-Null
    # Always rebuild: a spec run against a stale place reports on code that no longer exists.
    $build = { Invoke-Checked (Join-Path $RokitBin 'rojo.exe') @('build', 'test.project.json', '--output', $testsPlace) | Out-Null }
    $arguments = @('run', (Join-Path $PSScriptRoot 'spec.luau'), $testsPlace)
    if ($Filter) { $arguments += $Filter }
    # A failing spec is a normal result (exit 1), not a script error. 'Continue' keeps Windows PowerShell 5.1 from
    # turning what specs print to stderr into a terminating error when the caller captures it (2>&1).
    $ErrorActionPreference = 'Continue'
    Invoke-BoundedLune -Arguments $arguments -TimeoutMinutes $TimeoutMinutes -Prepare $build
    $code = $LASTEXITCODE
} finally { $ErrorActionPreference = 'Stop'; Pop-Location }
exit $code

# Runs one measurement module of tests/luau outside Studio (scripts/trial.luau): rebuilds the tests place, calls
# <Module>.run(<Argument>) in Lune and prints the text it returns. Measurements only: nothing passes or fails.
#   ./scripts/trial.ps1 LaunchTrials          tests/luau/LaunchTrials.lua, a module returning { run = function(argument) }
#   ./scripts/trial.ps1 LaunchTrials quick    the same, with the argument "quick" (a smaller sample, say)
# One Lune run at a time, stopped after -TimeoutMinutes (default 20; common.ps1, Invoke-BoundedLune).
param([Parameter(Mandatory)][string]$Module, [string]$Argument, [double]$TimeoutMinutes = 20)
. (Join-Path $PSScriptRoot 'common.ps1')
$testsPlace = $PlaceFile -replace '\.rbxlx$', 'Tests.rbxlx'
Push-Location $ProjectRoot
try {
    New-Item -ItemType Directory -Path (Split-Path -Parent $testsPlace) -Force | Out-Null
    # Always rebuild: a measurement of a stale place reports on code that no longer exists.
    $build = { Invoke-Checked (Join-Path $RokitBin 'rojo.exe') @('build', 'test.project.json', '--output', $testsPlace) | Out-Null }
    $arguments = @('run', (Join-Path $PSScriptRoot 'trial.luau'), $testsPlace, $Module)
    if ($Argument) { $arguments += $Argument }
    $ErrorActionPreference = 'Continue'
    Invoke-BoundedLune -Arguments $arguments -TimeoutMinutes $TimeoutMinutes -Prepare $build
    $code = $LASTEXITCODE
} finally { $ErrorActionPreference = 'Stop'; Pop-Location }
exit $code

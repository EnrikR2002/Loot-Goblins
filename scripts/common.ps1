$ErrorActionPreference = 'Stop'
$ProjectRoot = Split-Path -Parent $PSScriptRoot
$RokitBin = Join-Path $env:USERPROFILE '.rokit\bin'
# The built, disposable place file. Everything that opens or builds it uses this one path.
$PlaceFile = Join-Path $ProjectRoot 'build\LootGoblinsTest001.rbxlx'
# Each game gets its own Rojo port so two games can be edited at once. In Studio, type
# localhost:<this port> into the Rojo plugin (it only auto-detects the default 34872).
$RojoPort = 34872

# Include newly installed user tools even in a terminal opened before bootstrap.
foreach ($directory in @($RokitBin) + ([Environment]::GetEnvironmentVariable('Path', 'User') -split ';')) {
    if ($directory -and $directory -notin ($env:Path -split ';')) {
        $env:Path = $directory + ';' + $env:Path
    }
}
# The Rokit shims must win over unrelated global Roblox tool versions.
$env:Path = $RokitBin + ';' + $env:Path

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments)
    # Tools print normal progress and warnings to stderr. Under 'Stop', Windows PowerShell 5.1 turns that into a
    # terminating error when the caller captures the stream (2>&1), so stderr is only shown and the exit code decides.
    $global:LASTEXITCODE = $null
    $previousErrorAction = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Command @Arguments
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorAction
    }
    if ($exitCode -ne 0) { throw "$Command failed (exit $exitCode)." }
}

# True when a Studio window already has THIS game's place file open. Studio shows the full
# file path in its window title. A Studio open on another of our games does not count, so
# two games can be open side by side. Fallback: a lock file next to the place while any
# Studio runs (the title can be empty while Studio is still loading).
function Test-PlaceOpen {
    param([string]$Place = $PlaceFile)
    $studios = @(Get-Process -Name RobloxStudioBeta -ErrorAction SilentlyContinue)
    if ($studios.Count -eq 0) { return $false }
    if (@($studios | Where-Object { $_.MainWindowTitle -like "*$Place*" }).Count -gt 0) { return $true }
    return (Test-Path -LiteralPath ($Place + '.lock'))
}

# Two Studio copies lock the same place file ("This file is currently in use by another
# Studio instance"), so never start a second one for the same place. The window is always visible.
function Start-StudioOnce {
    param([string]$StudioPath, [string]$Place)
    if (Test-PlaceOpen $Place) {
        Write-Warning ("Roblox Studio already has this game open, so I did not open a second copy. " +
            "Use that window, or close it (File > Exit) and run this again.")
        return $false
    }
    Start-Process -FilePath $StudioPath -ArgumentList ('"' + $Place + '"')
    return $true
}

# Rebuilds the place from the repository. Studio saves into this same file, so a copy that
# someone saved since the last build is kept next to it instead of being overwritten.
function Build-Place {
    $stamp = $PlaceFile + '.built'
    if (Test-Path -LiteralPath $PlaceFile) {
        $built = if (Test-Path -LiteralPath $stamp) { [IO.File]::ReadAllText($stamp).Trim() } else { '' }
        if ("$((Get-Item -LiteralPath $PlaceFile).LastWriteTimeUtc.Ticks)" -ne $built) {
            $saved = $PlaceFile -replace '\.rbxlx$', ('.saved-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.rbxlx')
            Copy-Item -LiteralPath $PlaceFile -Destination $saved
            Write-Warning "Studio changes saved into the game file were kept in $saved. Ask your AI helper to move anything you built there into the game."
        }
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $PlaceFile) -Force | Out-Null
    Invoke-Checked (Join-Path $RokitBin 'rojo.exe') @('build', (Join-Path $ProjectRoot 'default.project.json'), '--output', $PlaceFile)
    [IO.File]::WriteAllText($stamp, "$((Get-Item -LiteralPath $PlaceFile).LastWriteTimeUtc.Ticks)")
}

function Get-StudioExe {
    Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA 'Roblox\Versions') -Filter RobloxStudioBeta.exe -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
}

function Assert-ProjectTools {
    foreach ($line in Get-Content -LiteralPath (Join-Path $ProjectRoot 'rokit.toml')) {
        if ($line -match '^\s*(\w+)\s*=\s*"[^"@]+@([^"]+)"') {
            $name, $expected = $Matches[1], $Matches[2]
            $shim = Join-Path $RokitBin ($name + '.exe')
            if (!(Test-Path -LiteralPath $shim)) { throw "Missing $name. Run ./scripts/bootstrap.ps1." }
            $actual = (& $shim --version | Out-String).Trim()
            if ($LASTEXITCODE -ne 0 -or $actual -notmatch ('(?<![\d.])' + [regex]::Escape($expected) + '(?![\d.])')) {
                throw "$name must be $expected; got '$actual'. Run ./scripts/bootstrap.ps1."
            }
            Write-Host $actual
        }
    }
}

# Runs Lune (the headless specs and measurements) with three guards, because simulations are CPU-heavy and an
# unbounded fan-out once kept dozens of Lune processes busy on a teammate's computer for hours:
#   - one at a time: a run refuses to start while another run holds the lock (any SYFER game on this computer) or
#     while any other lune.exe is running (a stray started by hand), and says which;
#   - a time limit: past -TimeoutMinutes the run is stopped, with every process it started;
#   - its cost is reported: one line with the time it took.
# What it says goes to stderr, so stdout stays Lune's own output (the specs' one-line summary).
# Never start Lune any other way (Start-Process loops, background shells): a measurement that needs many runs runs
# them one after another through this, inside one process where it can (a module's own seeds and slices).
# Like a native command: Lune's stdout comes out of it (when the run ends) and $LASTEXITCODE is Lune's exit code,
# 124 when stopped by the time limit, 125 when refused because another run is going.
function Invoke-BoundedLune {
    param([string[]]$Arguments, [double]$TimeoutMinutes = 20, [scriptblock]$Prepare)
    $lock = New-Object System.Threading.Mutex($false, 'Local\SyferLune')
    $held = $false
    try {
        try { $held = $lock.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $held = $true }
        $strays = @(Get-Process -Name lune -ErrorAction SilentlyContinue)
        if (!$held -or $strays.Count -gt 0) {
            $ids = ($strays | ForEach-Object { $_.Id }) -join ', '
            $which = if ($ids) { "lune.exe: $ids" } else { 'another run holds the lock' }
            [Console]::Error.WriteLine("Another Lune run is going ($which). Wait for it to finish; only one runs at a time.")
            $global:LASTEXITCODE = 125
            return
        }
        if ($Prepare) { $null = & $Prepare } # under the lock, so two runs never rebuild the tests place at once
        $started = Get-Date
        $quoted = $Arguments | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
        # Stdout goes through a file: a process started this way writes to the console, past a caller's capture.
        $stdout = [IO.Path]::GetTempFileName()
        # rokit's lune.exe is a shim that starts the real Lune, so the time limit stops the whole process tree.
        $process = Start-Process -FilePath (Join-Path $RokitBin 'lune.exe') -ArgumentList $quoted -NoNewWindow -PassThru -RedirectStandardOutput $stdout
        $null = $process.Handle # Windows PowerShell 5.1 only keeps the exit code of a process whose handle was read
        if (!$process.WaitForExit([int]($TimeoutMinutes * 60000))) {
            & taskkill.exe /PID $process.Id /T /F 2>&1 | Out-Null
            [Console]::Error.WriteLine("Stopped: this Lune run passed its time limit of $TimeoutMinutes minutes.")
            $code = 124
        } else {
            $process.WaitForExit()
            $code = $process.ExitCode
        }
        $took = (Get-Date) - $started
        Get-Content -LiteralPath $stdout -Encoding UTF8
        Remove-Item -LiteralPath $stdout -ErrorAction SilentlyContinue
        [Console]::Error.WriteLine(('[lune] took {0}m {1:00}s, exit {2}' -f [int][math]::Floor($took.TotalMinutes), $took.Seconds, $code))
        $global:LASTEXITCODE = $code
    } finally {
        if ($held) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}

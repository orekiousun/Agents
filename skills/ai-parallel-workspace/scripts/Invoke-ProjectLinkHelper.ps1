#Requires -Version 7.0
<#
.SYNOPSIS
    Wraps the project's BatchFiles\ue_setup_helper.py, elevating via UAC only when needed.

.DESCRIPTION
    The helper creates the shared UE dependency links (junction for whole directories,
    hard link for same-volume files, symbolic link for cross-volume files). Creating
    symbolic links needs SeCreateSymbolicLinkPrivilege, so on a machine without Developer
    Mode and with cross-volume dependencies, the helper must run elevated. When the
    workspace and DepsRoot share the same volume (or Developer Mode is active), no
    elevation is needed and the helper runs inline.

    This wrapper:
      * locates ue_setup_helper.py (the workspace copy, or -HelperPath)
      * picks a python interpreter (py -3 -> python -> the UE bundled one)
      * runs it FROM the BatchFiles directory, as the helper's documentation assumes
        ("--root .." is relative to BatchFiles)
      * forwards -dest as the shared dependency ROOT - the helper appends the engine
        version itself, so callers must never compute a version segment
      * supports -Op create_and_link to centralise dependencies and link them back in
        a single pass (because ue_setup_helper.py --op create moves files out without
        linking them back)
      * elevates through Invoke-Elevated.ps1 when cross-volume symlinks require UAC

    A denied UAC prompt is reported as ExitCode 1223 / Cancelled, not as a failure.

.PARAMETER Root
    The UnrealEngine directory of the workspace (the helper's --root).

.PARAMETER DepsRoot
    Shared dependency root, e.g. X:\ue_deps (any drive; no version segment).

.PARAMETER Op
    ue_setup_helper.py --op value, or "create_and_link" to run create followed by link.

.PARAMETER MoveOp
    Adds --move-op (only meaningful with -Op create / create_and_link): move the already
    downloaded files instead of copying them.

.EXAMPLE
    .\Invoke-ProjectLinkHelper.ps1 -Root X:\ai-parallel-ws\MyProject-01\UnrealEngine -DepsRoot Y:\ue_deps

.EXAMPLE
    .\Invoke-ProjectLinkHelper.ps1 -Root X:\p4\MyProject\UnrealEngine -DepsRoot X:\ue_deps -Op create_and_link -MoveOp
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$DepsRoot,
    [ValidateSet('link', 'create', 'create_and_link', 'clear', 'clear_link', 'auto_link', 'hard_link', 'copy', 'verify')][string]$Op = 'link',
    [switch]$MoveOp,
    [switch]$NoElevate,
    [switch]$Approved,
    [string]$HelperPath,
    [string]$LogDir,
    [int]$TimeoutSeconds = 3600,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

$rootAbs = Get-NormalizedPath $Root
$depsAbs = Get-NormalizedPath $DepsRoot

if (-not (Test-Path -LiteralPath $rootAbs)) { throw "workspace UnrealEngine dir not found: $rootAbs" }
# The helper appends the engine version to -dest, so passing the versioned folder produces
# "...\<version>\<version>". A folder that itself contains .uedependencies is always the version dir.
if (Test-Path -LiteralPath (Join-Path $depsAbs '.uedependencies')) {
    throw "-DepsRoot looks like the versioned dependency folder ($depsAbs). Pass its parent instead (the helper appends the engine version itself)."
}
if (-not (Test-Path -LiteralPath $depsAbs)) {
    # The deps root is created by the helper with --op create; only warn for other ops.
    if ($Op -notin @('create', 'create_and_link')) { Write-WarnLine "shared dependency root does not exist yet: $depsAbs" }
}

# ------------------------------------------------------------------ helper ---
if (-not $HelperPath) { $HelperPath = Join-Path $rootAbs 'BatchFiles\ue_setup_helper.py' }
if (-not (Test-Path -LiteralPath $HelperPath)) { throw "ue_setup_helper.py not found: $HelperPath" }
$helperAbs = Get-NormalizedPath $HelperPath
$batchDir = Split-Path -Parent $helperAbs

# ------------------------------------------------------------------ python ---
$pyInvoke = $null
if (Get-Command py -ErrorAction SilentlyContinue) {
    $pyInvoke = "& py -3"
} elseif (Get-Command python -ErrorAction SilentlyContinue) {
    $pyInvoke = "& python"
} else {
    $bundled = Join-Path $rootAbs 'Engine\Binaries\ThirdParty\Python3\Win64\python.exe'
    if (Test-Path -LiteralPath $bundled) { $pyInvoke = "& '$bundled'" }
}
if (-not $pyInvoke) { throw 'no python interpreter found (py -3 / python / UE bundled python)' }

# ----------------------------------------------------------------- command ---
$moveArg = if ($MoveOp) { ' --move-op' } else { '' }
$qRoot = $rootAbs -replace "'", "''"
$qDeps = $depsAbs -replace "'", "''"
$qHelper = $helperAbs -replace "'", "''"
$qBatch = $batchDir -replace "'", "''"

if ($Op -eq 'create_and_link') {
    $cmd = "Set-Location -LiteralPath '$qBatch'; $pyInvoke '$qHelper' --root '$qRoot' --dest '$qDeps' --op create$moveArg; if (`$LASTEXITCODE -eq 0) { $pyInvoke '$qHelper' --root '$qRoot' --dest '$qDeps' --op link }"
} else {
    $cmd = "Set-Location -LiteralPath '$qBatch'; $pyInvoke '$qHelper' --root '$qRoot' --dest '$qDeps' --op $Op$moveArg"
}

if (-not $LogDir) {
    $logDirCandidate = Join-Path (Split-Path -Parent $rootAbs) '_meta'
    $LogDir = if (Test-Path -LiteralPath (Split-Path -Parent $rootAbs)) { $logDirCandidate } else { [System.IO.Path]::GetTempPath() }
}
if (-not (Test-Path -LiteralPath $LogDir)) { [void][System.IO.Directory]::CreateDirectory($LogDir) }
$logPath = Join-Path $LogDir ("linkhelper-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

$sameVolume = ([System.IO.Path]::GetPathRoot($rootAbs) -ieq [System.IO.Path]::GetPathRoot($depsAbs))
$canSymlink = if ($sameVolume) { $true } else { Test-SymlinkCapable -ProbeDirectory (Join-Path $LogDir '.symlink-probe') }
$runInline = $NoElevate -or (Test-IsElevated) -or $sameVolume -or $canSymlink

Write-Section 'ue_setup_helper'
Write-Info "helper     : $helperAbs"
Write-Info "cwd        : $batchDir"
Write-Info "deps       : $depsAbs   (the helper appends the engine version itself)"
Write-Info "op         : $Op$moveArg"
Write-Info "log        : $logPath"
Write-Info ("same volume: {0}  elevated: {1}  inline: {2}" -f $sameVolume, (Test-IsElevated), $runInline)

$result = $null
if ($runInline) {
    Write-Info 'running inline (no UAC needed)'
    $prevLoc = Get-Location
    $prevErr = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & ([scriptblock]::Create($cmd)) 2>&1
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = if ($?) { 0 } else { 1 } }
    } finally {
        $ErrorActionPreference = $prevErr
        Set-Location -LiteralPath $prevLoc.Path
    }
    $text = ($out | Out-String)
    [System.IO.File]::WriteAllText($logPath, $text, [System.Text.UTF8Encoding]::new($false))
    $text.TrimEnd() -split "`r?`n" | Select-Object -Last 20 | ForEach-Object { Write-Info $_ }
    $result = [pscustomobject]@{ ExitCode = [int]$code; Cancelled = $false; LogPath = $logPath; Op = $Op; DepsRoot = $depsAbs }
} else {
    $result = & (Join-Path $PSScriptRoot 'Invoke-Elevated.ps1') -Command $cmd -LogPath $logPath -TimeoutSeconds $TimeoutSeconds -Approved:$Approved -PassThru
    if ($result.ExitCode -eq 1224) {
        Write-WarnLine 'elevation not approved - ask the user first, then re-run with -Approved'
    }
    $result = [pscustomobject]@{
        ExitCode  = $result.ExitCode
        Cancelled = $result.Cancelled
        LogPath   = $result.LogPath
        Op        = $Op
        DepsRoot  = $depsAbs
    }
}

if ($result.Cancelled) {
    Write-WarnLine 'UAC was cancelled - nothing was changed'
} elseif ($result.ExitCode -eq 0) {
    Write-Ok "ue_setup_helper ($Op) finished"
} elseif ($result.ExitCode -ne 1224) {
    Write-Fail "ue_setup_helper ($Op) exited with $($result.ExitCode)"
    Write-Info "log: $($result.LogPath)"
}

if ($PassThru) { return $result }
exit ([int]$result.ExitCode)

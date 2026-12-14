#Requires -Version 7.0
<#
.SYNOPSIS
    Reports whether the UE Setup dependencies of a workspace actually resolve.

.DESCRIPTION
    .uedependencies lists every Setup file (about 103k entries for a recent UE 5.x workspace). A workspace is
    "dependency ready" only if those paths resolve to real bytes, either directly or through a
    link/hardlink whose target exists. This script samples them and classifies each one:

      Real      - a standalone normal file (the workspace holds its own unshared copy)
      Linked    - a link/junction/hardlink whose shared target exists -> shared and healthy
      Dangling  - a link/junction whose target is gone                -> shared dependency root is missing
      Missing   - the path does not exist at all                      -> dependencies were never installed

    This is deliberately version agnostic: it never computes an engine version and never
    assumes the layout of the dependency root - it only asks whether the files are there.

.PARAMETER Workspace
    Workspace root (the folder containing UnrealEngine) or the UnrealEngine folder itself.

.PARAMETER Sample
    Number of entries to check (default 500). Fast.

.PARAMETER Full
    Check all entries instead of sampling (about 103k lookups, 1-2 minutes).

.PARAMETER MaxDetail
    How many problematic paths to print.

.EXAMPLE
    .\Test-CowDeps.ps1 -Workspace X:\ai-parallel-ws\MyProject-01

.EXAMPLE
    .\Test-CowDeps.ps1 -Workspace X:\p4\MyProject -Full
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Workspace,
    [int]$Sample = 500,
    [switch]$Full,
    [int]$MaxDetail = 10,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

function Resolve-UnrealEngineDir {
    param([string]$Path)
    $p = Get-NormalizedPath $Path
    if (Test-Path -LiteralPath (Join-Path $p '.uedependencies')) { return $p }
    $sub = Join-Path $p 'UnrealEngine'
    if (Test-Path -LiteralPath (Join-Path $sub '.uedependencies')) { return $sub }
    if (Test-Path -LiteralPath (Join-Path $p 'Engine\Build\Build.version')) { return $p }
    if (Test-Path -LiteralPath (Join-Path $sub 'Engine\Build\Build.version')) { return $sub }
    return $null
}

$ue = Resolve-UnrealEngineDir $Workspace
if (-not $ue) { throw "no UnrealEngine directory or .uedependencies found under: $Workspace" }
$manifest = Join-Path $ue '.uedependencies'

Write-Host ''
Write-Host 'ai-parallel-workspace :: dependency check' -ForegroundColor White
Write-Info "workspace : $ue"

if (-not (Test-Path -LiteralPath $manifest)) {
    Write-Section 'Result'
    Write-Info 'manifest  : .uedependencies not found (Setup.bat has not been run or create_deps was not followed by link)'
    Write-Host ''
    Write-Host 'DEPENDENCIES NOT INSTALLED' -ForegroundColor Red
    $notInstalledResult = [pscustomobject]@{
        Workspace  = $ue
        Total      = 0
        Checked    = 0
        Real       = 0
        Linked     = 0
        Dangling   = 0
        Missing    = 1
        LocalRatio = 0
        Roots      = @()
        State      = 'NotInstalled'
    }
    if ($PassThru) { return $notInstalledResult }
    exit 1
}

$text = [System.IO.File]::ReadAllText($manifest)
$names = [System.Collections.Generic.List[string]]::new()
foreach ($m in [regex]::Matches($text, '<File\s+Name="([^"]+)"')) { $names.Add($m.Groups[1].Value) }
$total = $names.Count
if ($total -eq 0) { throw "no <File Name=...> entries in $manifest" }

# Load .link_dependencies if written by ue_setup_helper.py so same-volume hard links can also
# be resolved back to their shared dependency root.
$linkDepsMap = @{}
$linkDepsFile = Join-Path $ue '.link_dependencies'
if (Test-Path -LiteralPath $linkDepsFile) {
    try {
        $rawMap = Get-Content -LiteralPath $linkDepsFile -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
        if ($rawMap) {
            foreach ($k in $rawMap.Keys) {
                $normKey = ($k -replace '/', '\').TrimStart('\').ToLowerInvariant()
                $linkDepsMap[$normKey] = Strip-NtPathPrefix ([string]$rawMap[$k])
            }
        }
    } catch { }
}

if ($Full) {
    $picked = $names
    Write-Info ("entries   : {0:N0} (full scan)" -f $total)
} else {
    $n = [Math]::Min($Sample, $total)
    $picked = @($names | Get-Random -Count $n)
    Write-Info ("entries   : {0:N0} (sampling {1:N0})" -f $total, $n)
}

$real = 0; $linked = 0; $dangling = 0; $missing = 0
$problems = [System.Collections.Generic.List[string]]::new()
$roots = @{}
$ancestorCache = @{}

# A dependency file can be shared in three ways:
#   1) it is itself a reparse point (symbolic link), or lives inside a junction/symlink directory
#   2) it is a same-volume hard link (LinkType = HardLink)
#   3) it is recorded in .link_dependencies and points to an existing shared file of matching size
$stopAt = (Get-NormalizedPath $ue).Length
function Get-ShareState {
    param([string]$Path, [string]$RelPath)
    $cur = $Path
    while ($cur -and $cur.Length -gt $stopAt) {
        if ($ancestorCache.ContainsKey($cur)) { return $ancestorCache[$cur] }
        $it = Get-Item -LiteralPath $cur -Force -ErrorAction SilentlyContinue
        if ($it -and (($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
            $t = if ($it.Target) { Strip-NtPathPrefix ($it.Target -join ';') } else { $null }
            $state = if ($t -and (Test-Path -LiteralPath $t)) {
                [pscustomobject]@{ Kind = 'Shared'; Target = $t }
            } else {
                [pscustomobject]@{ Kind = 'Dangling'; Target = $t }
            }
            $ancestorCache[$cur] = $state
            return $state
        }
        $cur = Split-Path -Parent $cur
    }

    # Not a reparse point: check for same-volume HardLink or .link_dependencies mapping
    $leafItem = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    $relKey = ($RelPath -replace '/', '\').TrimStart('\').ToLowerInvariant()
    $mappedTarget = if ($linkDepsMap.ContainsKey($relKey)) { $linkDepsMap[$relKey] } else { $null }

    if ($leafItem -and $leafItem.LinkType -eq 'HardLink') {
        $t = if ($mappedTarget) { $mappedTarget }
             elseif ($leafItem.Target) { Strip-NtPathPrefix ($leafItem.Target | Select-Object -First 1) }
             else { $Path }
        return ([pscustomobject]@{ Kind = 'Shared'; Target = $t })
    }

    if ($mappedTarget -and $leafItem) {
        # On ReFS, LinkType may not report 'HardLink' even when linked via ue_setup_helper.py
        # on the same volume; verify the shared target exists and matches length.
        $sameDrive = ([System.IO.Path]::GetPathRoot($Path) -ieq [System.IO.Path]::GetPathRoot($mappedTarget))
        if ($sameDrive) {
            $targetItem = Get-Item -LiteralPath $mappedTarget -Force -ErrorAction SilentlyContinue
            if ($targetItem -and ($targetItem.Length -eq $leafItem.Length)) {
                return ([pscustomobject]@{ Kind = 'Shared'; Target = $mappedTarget })
            }
        }
    }

    return ([pscustomobject]@{ Kind = 'Local'; Target = $null })
}

foreach ($name in $picked) {
    $rel = $name -replace '/', '\'
    $path = Join-Path $ue $rel
    if (-not (Test-Path -LiteralPath $path)) {
        $missing++
        if ($problems.Count -lt $MaxDetail) { $problems.Add("missing  : $rel") }
        continue
    }
    $share = Get-ShareState -Path $path -RelPath $rel
    switch ($share.Kind) {
        'Shared' {
            $linked++
            $rootGuess = ($share.Target -replace '/', '\') -replace '\\[^\\]+$', ''
            # reduce to drive + two path segments, e.g. X:\ue_deps\<version>\Engine\... -> X:\ue_deps\<version>
            $parts = $rootGuess -split '\\'
            if ($parts.Count -ge 3) { $rootGuess = ($parts[0..2] -join '\') }
            if (-not $roots.ContainsKey($rootGuess)) { $roots[$rootGuess] = 0 }
            $roots[$rootGuess]++
        }
        'Dangling' {
            $dangling++
            if ($problems.Count -lt $MaxDetail) { $problems.Add("dangling : $rel -> $($share.Target)") }
        }
        default { $real++ }
    }
}

$checked = $picked.Count
Write-Section 'Result'
Write-Info ("checked   : {0:N0}" -f $checked)
Write-Info ("real      : {0:N0}   (workspace holds its own copy, nothing shared)" -f $real)
Write-Info ("linked    : {0:N0}   (shared, target reachable)" -f $linked)
Write-Info ("dangling  : {0:N0}   (shared root is missing/broken)" -f $dangling)
Write-Info ("missing   : {0:N0}   (dependencies not installed)" -f $missing)
if ($roots.Count -gt 0) {
    Write-Info 'dependency roots in use:'
    foreach ($k in $roots.Keys) { Write-Info ("  {0}  ({1} hits)" -f $k, $roots[$k]) }
}
if ($problems.Count -gt 0) {
    Write-Info 'examples:'
    $problems | ForEach-Object { Write-Info "  $_" }
}

$localRatio = if ($checked -gt 0) { $real / $checked } else { 0 }
$state = if ($dangling -gt 0) { 'Dangling' }
         elseif ($missing -gt 0 -and $real -eq 0 -and $linked -eq 0) { 'NotInstalled' }
         elseif ($missing -gt 0) { 'Partial' }
         elseif ($localRatio -le 0.05) { 'Ready' }
         elseif ($localRatio -ge 0.90) { 'LocalOnly' }
         else { 'PartialShared' }

Write-Host ''
switch ($state) {
    'Ready'         { Write-Host 'DEPENDENCIES READY (shared and reachable)' -ForegroundColor Green }
    'LocalOnly'     { Write-Host 'DEPENDENCIES ARE ALL LOCAL COPIES (nothing shared yet)' -ForegroundColor Yellow }
    'PartialShared' { Write-Host 'DEPENDENCIES MOSTLY SHARED, some files were materialised as copies' -ForegroundColor Yellow }
    'Dangling'      { Write-Host 'DEPENDENCIES BROKEN (links point at a missing shared root)' -ForegroundColor Red }
    'NotInstalled'  { Write-Host 'DEPENDENCIES NOT INSTALLED' -ForegroundColor Red }
    'Partial'       { Write-Host 'DEPENDENCIES PARTIALLY PRESENT' -ForegroundColor Red }
}

$result = [pscustomobject]@{
    Workspace  = $ue
    Total      = $total
    Checked    = $checked
    Real       = $real
    Linked     = $linked
    Dangling   = $dangling
    Missing    = $missing
    LocalRatio = [math]::Round($localRatio, 3)
    Roots      = @($roots.Keys)
    State      = $state
}

if ($PassThru) { return $result }
switch ($state) {
    'Ready'         { exit 0 }
    'LocalOnly'     { exit 2 }
    'PartialShared' { exit 3 }
    default         { exit 1 }
}

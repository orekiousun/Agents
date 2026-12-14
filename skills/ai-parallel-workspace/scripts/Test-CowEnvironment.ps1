#Requires -Version 7.0
<#
.SYNOPSIS
    Read-only pre-flight check for a copy-on-write workspace clone.

.DESCRIPTION
    Verifies that the source workspace and the destination volume can support a
    block-cloned p4 workspace, and reports everything the clone step needs:
    ReFS / cluster size / free space / same volume, P4CONFIG + p4 client state,
    reparse point inventory and whether symbolic links can be created without elevation.

    This script never modifies the source workspace. It only creates and removes
    a throw-away probe file on the destination volume.

.PARAMETER Source
    Existing workspace root, for example X:\p4\MyProject

.PARAMETER Destination
    Intended clone root, for example X:\ai-parallel-ws\MyProject-01

.EXAMPLE
    .\Test-CowEnvironment.ps1 -Source X:\p4\MyProject -Destination X:\ai-parallel-ws\MyProject-01
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [string]$Destination,
    [string]$Branch,
    [int]$Index = 0,
    [string[]]$ExcludeDirs
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

$problems = [System.Collections.Generic.List[string]]::new()
$warnings = [System.Collections.Generic.List[string]]::new()

Write-Host ''
Write-Host 'ai-parallel-workspace :: environment check' -ForegroundColor White

# ------------------------------------------------------------------ source ---
Write-Section 'Source'
$srcFull = Get-NormalizedPath $Source
if (-not (Test-Path -LiteralPath $srcFull -PathType Container)) {
    Write-Fail "source not found: $srcFull"
    throw "source not found: $srcFull"
}
Write-Ok "source: $srcFull"

# -Destination is optional: fall back to the same convention New-WorkspaceClone uses.
$dstFull = Resolve-CloneDestination -Source $srcFull -Destination $Destination -Branch $Branch -Index $Index -NoCreate
if (-not $Destination) { Write-Info "destination : $dstFull  (derived; not created)" }
$dstParent = Split-Path -Parent $dstFull
if (Test-PathUnderRoot -Child $dstFull -Root $srcFull) {
    Write-Fail 'destination must not be inside the source workspace'
    $problems.Add('destination inside source')
}
Write-Ok "destination: $dstFull"

$excludedRel = Resolve-CloneExcludedDirs -Destination $dstFull -ExcludeDirs $ExcludeDirs -ExplicitlyProvided:($PSBoundParameters.ContainsKey('ExcludeDirs'))
Write-Info "exclude dirs: $($excludedRel -join '; ')"

# ------------------------------------------------------------------ volume ---
Write-Section 'Destination volume'
$srcVol = Get-VolumeInfo $srcFull
$dstVol = Get-VolumeInfo $dstParent
Write-Info "source volume   : $($srcVol.DriveLetter): $($srcVol.FileSystem) cluster=$($srcVol.ClusterSize) free=$([math]::Round($srcVol.FreeBytes/1GB,1))GB"
Write-Info "destination vol : $($dstVol.DriveLetter): $($dstVol.FileSystem) cluster=$($dstVol.ClusterSize) free=$([math]::Round($dstVol.FreeBytes/1GB,1))GB"

if ($dstVol.FileSystem -ne 'ReFS') {
    Write-Fail "destination volume is $($dstVol.FileSystem); block cloning requires ReFS (run Initialize-CowPool.ps1 -DriveLetter $($dstVol.DriveLetter))"
    $problems.Add('destination volume is not ReFS')
} else {
    Write-Ok 'destination volume is ReFS'
}

if ($srcVol.DriveLetter -ne $dstVol.DriveLetter) {
    Write-Fail "source and destination are on different volumes ($($srcVol.DriveLetter): vs $($dstVol.DriveLetter):); block cloning only works inside one volume"
    $problems.Add('source and destination on different volumes')
} else {
    Write-Ok 'source and destination share one volume (block clone possible)'
}

if ($dstVol.ClusterSize -gt 65536) {
    Write-WarnLine "cluster size $($dstVol.ClusterSize) is large; copy-on-write writes will be amplified"
    $warnings.Add('large cluster size')
}

# Single-pass inventory of both tree stats and reparse entries (skipping excluded dirs)
$inv = Get-WorkspaceInventory -Root $srcFull -ExcludeDirs $excludedRel -IncludeReparseEntries
$needBytes = [int64]($inv.Bytes * 0.02) + 2GB
Write-Info ("source tree     : {0:N0} files / {1:N2} GB logical (after exclusions)" -f $inv.Files, ($inv.Bytes / 1GB))
Write-Info ("free space      : {0:N1} GB (estimated worst case without cloning {1:N1} GB)" -f ($dstVol.FreeBytes / 1GB), ($inv.Bytes / 1GB))
if ($dstVol.FreeBytes -lt $needBytes) {
    Write-Fail "not enough free space on $($dstVol.DriveLetter):"
    $problems.Add('not enough free space')
} else {
    Write-Ok 'free space is sufficient'
}

# ------------------------------------------------------------- reparse pts ---
Write-Section 'Reparse points (junctions / symbolic links)'
$reparse = $inv.ReparseEntries
$byKind = $reparse | Group-Object Kind | Sort-Object Count -Descending
$inside = 0; $outside = 0; $crossVolSymlinks = 0
$dstRootDrive = [System.IO.Path]::GetPathRoot($dstFull)
foreach ($r in $reparse) {
    if ($r.Target -and [System.IO.Path]::IsPathRooted($r.Target)) {
        if (Test-PathUnderRoot -Child $r.Target -Root $srcFull) {
            $inside++
        } else {
            $outside++
            if ($r.Kind -in @('SymlinkFile', 'SymlinkDir') -and ([System.IO.Path]::GetPathRoot($r.Target) -ine $dstRootDrive)) {
                $crossVolSymlinks++
            }
        }
    } else { $inside++ }
}
Write-Info "total: $($reparse.Count)   inside-workspace targets: $inside   external targets: $outside"
foreach ($g in $byKind) { Write-Info ("  {0,-12} {1,6}" -f $g.Name, $g.Count) }

$symlinks = @($reparse | Where-Object { $_.Kind -in @('SymlinkFile', 'SymlinkDir') })
if ($symlinks.Count -gt 0) {
    $probeBase = if (Test-Path -LiteralPath $dstParent) { $dstParent } else { $dstRootDrive }
    $probeDir = Join-Path $probeBase ('.ai-parallel-ws-probe-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $canSymlink = Test-SymlinkCapable -ProbeDirectory $probeDir
    if ($canSymlink) {
        Write-Ok "$($symlinks.Count) symbolic links can be recreated without elevation"
    } elseif ($crossVolSymlinks -eq 0) {
        Write-Ok "$($symlinks.Count) symbolic links are on the same volume and will use hard links / junctions without elevation"
    } else {
        Write-WarnLine "$crossVolSymlinks cross-volume symbolic links CANNOT be created without elevation"
        Write-Info '  -> pass -ElevateLinks -Approved (or -UseProjectLinkHelper -Approved) after user consent,'
        Write-Info '  -> or enable Developer Mode once:'
        Write-Info '     reg add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" /t REG_DWORD /f /v AllowDevelopmentWithoutDevLicense /d 1'
        Write-Info '  -> without it the clone falls back to copying those link targets (functional, costs ~6.5 GB)'
        $warnings.Add('symbolic links need elevation')
    }
} else {
    Write-Ok 'no symbolic links in this workspace (junctions only, no elevation needed)'
}

# ---------------------------------------------------------------------- p4 ---
Write-Section 'Perforce'
$p4 = Get-Command p4 -ErrorAction SilentlyContinue
if (-not $p4) {
    Write-WarnLine 'p4 not found in PATH; only -SkipP4 clones are possible'
    $warnings.Add('p4 missing')
} else {
    $p4cfgCheck = Test-P4ConfigEnabled
    if ($p4cfgCheck.Enabled) {
        Write-Ok "P4CONFIG is enabled ($($p4cfgCheck.Value) via $($p4cfgCheck.Source))"
    } else {
        Write-WarnLine 'P4CONFIG is not set in p4; without it p4 ignores .p4config in the clone and falls back to the source client!'
        Write-Info '  -> fix with: p4 set P4CONFIG=.p4config'
        $warnings.Add('P4CONFIG not set')
    }

    $cfgPath = Join-Path $srcFull '.p4config'
    if (Test-Path -LiteralPath $cfgPath) {
        Write-Ok '.p4config found'
        Get-Content -LiteralPath $cfgPath | ForEach-Object { if ($_ -match '^\s*P4\w+\s*=') { Write-Info $_ } }
    } else {
        Write-WarnLine '.p4config not found in the source root'
        $warnings.Add('no .p4config')
    }

    $p4Info = Resolve-P4WorkspaceInfo -WorkspaceRoot $srcFull
    $client = $p4Info.Client
    if (-not $client) {
        Write-Fail 'cannot resolve the p4 client in the source workspace'
        $problems.Add('p4 client unknown')
    } else {
        Write-Ok "source client: $client"
        $spec = & p4 -d $srcFull -c $client client -o 2>&1
        $root = $null; $stream = $null
        foreach ($line in $spec) {
            if ($line -match '^Root:\s*(.+)$') { $root = $Matches[1].Trim() }
            if ($line -match '^Stream:\s*(.+)$') { $stream = $Matches[1].Trim() }
        }
        Write-Info "root  : $root"
        Write-Info "stream: $stream"
        if ($root -and ((Get-NormalizedPath $root) -ne $srcFull)) {
            Write-WarnLine "client root ($root) differs from -Source ($srcFull)"
            $warnings.Add('client root mismatch')
        }
        $opened = @(& p4 -d $srcFull -c $client opened 2>&1 | Where-Object { $_ -match '^//' })
        Write-Info "opened files: $($opened.Count)"
        if ($opened.Count -gt 0) {
            Write-Info '  (clone will restore these to depot #have content unless -Pending Skip)'
        }
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $haveCount = @(& p4 -d $srcFull -c $client have 2>&1 | Where-Object { $_ -match '^//[^#]+#\d+ - ' }).Count
        $sw.Stop()
        Write-Info ("have entries: {0:N0} (enumerated in {1:N1}s)" -f $haveCount, $sw.Elapsed.TotalSeconds)
    }
}

# -------------------------------------------------------------------- verdict --
Write-Section 'Verdict'
if ($problems.Count -gt 0) {
    foreach ($p in $problems) { Write-Fail $p }
    Write-Host ''
    Write-Host 'ENVIRONMENT NOT READY' -ForegroundColor Red
    exit 1
}
if ($warnings.Count -gt 0) {
    foreach ($w in $warnings) { Write-WarnLine $w }
    Write-Host ''
    Write-Host 'READY (with warnings)' -ForegroundColor Yellow
    exit 0
}
Write-Host ''
Write-Host 'READY' -ForegroundColor Green
exit 0

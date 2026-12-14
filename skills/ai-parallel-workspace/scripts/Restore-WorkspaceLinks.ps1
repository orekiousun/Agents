#Requires -Version 7.0
<#
.SYNOPSIS
    Recreates every junction / symbolic link of a workspace inside its clone.

.DESCRIPTION
    Reads the reparse-point inventory (passed via -Entries, loaded from cached
    _meta/<name>.links.json, or enumerated from -Source) and recreates each link at
    the same relative path under -Destination.

    Target rewriting rule:
      target under -Source  -> rewritten to point inside -Destination
      target elsewhere      -> kept absolute (shared read-only dependencies)

    The script is idempotent: an existing entry at the destination path is removed
    (never followed) before the link is created, while links that already point to the
    exact target are kept as-is. Run it again after any incremental sync or with
    -Elevate -Approved to convert materialised copies into true symbolic links.

.PARAMETER Source
    Original workspace root.

.PARAMETER Destination
    Clone root.

.PARAMETER Entries
    Optional inventory produced by Get-ReparseEntries. When omitted, cached
    _meta/<name>.links.json is used if present (pass -Rescan to force re-enumerating -Source).

.PARAMETER ExcludeDirs
    Workspace-relative directories that were not copied; their links are skipped too.
    Defaults to the excludeDirs recorded in _meta/<name>.clone.json (or standard defaults).

.PARAMETER Rescan
    Ignore cached _meta/<name>.links.json and re-enumerate -Source.

.EXAMPLE
    .\Restore-WorkspaceLinks.ps1 -Source X:\p4\MyProject -Destination X:\ai-parallel-ws\MyProject-01

.EXAMPLE
    # Convert materialised copies into true symbolic links via UAC
    .\Restore-WorkspaceLinks.ps1 -Source X:\p4\MyProject -Destination X:\ai-parallel-ws\MyProject-01 -Elevate -Approved
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Destination,
    [object[]]$Entries,
    [string[]]$ExcludeDirs,
    [ValidateSet('Copy', 'Skip', 'Fail')][string]$SymlinkFallback = 'Copy',
    [switch]$Elevate,
    [switch]$Approved,
    [switch]$Rescan,
    [string]$ResultFile,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

$srcFull = Get-NormalizedPath $Source
$dstFull = Get-NormalizedPath $Destination
$loc = Get-CloneMetaLocations -Destination $dstFull
$metaDir = $loc.ActiveMetaDir
$metaBase = $loc.BaseName
if (-not (Test-Path -LiteralPath $metaDir)) { [void][System.IO.Directory]::CreateDirectory($metaDir) }

$excludedRel = Resolve-CloneExcludedDirs -Destination $dstFull -ExcludeDirs $ExcludeDirs -ExplicitlyProvided:($PSBoundParameters.ContainsKey('ExcludeDirs'))
$linksFile = Join-Path $metaDir "$metaBase.links.json"

# Persist caller-supplied entries before elevating so the elevated child can read them directly
# without walking 540k files in the source workspace a second time.
if ($Entries -and $Entries.Count -gt 0) {
    $inventory = @($Entries | Select-Object Rel, Kind, Target)
    Write-JsonFile -Path $linksFile -Object ([pscustomobject]@{
        schema      = $script:CowCloneSchema
        source      = $srcFull
        destination = $dstFull
        entries     = $inventory
    })
}

# Replacing a materialised copy with a real symbolic link needs SeCreateSymbolicLinkPrivilege.
# -Elevate re-launches this same script elevated (one UAC prompt) and reads the result back.
if ($Elevate -and -not (Test-IsElevated)) {
    Write-Info 'elevating to create symbolic links (UAC prompt)'
    if (-not $ResultFile) { $ResultFile = Join-Path $metaDir "$metaBase.links.result.json" }
    $q = { param($s) "'" + ($s -replace "'", "''") + "'" }
    $argParts = @(
        "-Source $(& $q $srcFull)",
        "-Destination $(& $q $dstFull)",
        "-SymlinkFallback $SymlinkFallback",
        "-PassThru",
        "-ResultFile $(& $q $ResultFile)"
    )
    if ($excludedRel -and $excludedRel.Count -gt 0) {
        $exList = ($excludedRel | ForEach-Object { & $q $_ }) -join ','
        $argParts += "-ExcludeDirs @($exList)"
    } else {
        $argParts += "-ExcludeDirs @()"
    }
    if ($Rescan) { $argParts += '-Rescan' }
    $elem = $argParts -join ' '
    $cmd = "& $(& $q (Join-Path $PSScriptRoot 'Restore-WorkspaceLinks.ps1')) $elem"
    $r = & (Join-Path $PSScriptRoot 'Invoke-Elevated.ps1') -Command $cmd -Approved:$Approved -PassThru
    if ($r.ExitCode -eq 1224) {
        Write-WarnLine 'elevation not approved - ask the user first, then re-run with -Elevate -Approved'
        if ($PassThru) { return [pscustomobject]@{ Restored = 0; Kept = 0; Skipped = 0; Failed = 0; NotApproved = $true; Modes = @{}; FailedList = $null; LinksFile = $null } }
        exit 1224
    }
    if ($r.Cancelled) {
        Write-WarnLine 'UAC was cancelled - links were not changed'
        if ($PassThru) { return [pscustomobject]@{ Restored = 0; Kept = 0; Skipped = 0; Failed = 0; Cancelled = $true; Modes = @{}; FailedList = $null; LinksFile = $null } }
        exit 1223
    }
    $res = Read-JsonFile $ResultFile
    if ($res) {
        $modesHash = @{}
        if ($res.Modes) {
            foreach ($p in $res.Modes.PSObject.Properties) { $modesHash[$p.Name] = $p.Value }
        }
        Write-Ok ("elevated run: restored {0} / kept {1} / failed {2}" -f $res.Restored, $res.Kept, $res.Failed)
        if ($PassThru) {
            return [pscustomobject]@{
                Restored   = $res.Restored
                Kept       = $res.Kept
                Skipped    = $res.Skipped
                Failed     = $res.Failed
                Modes      = $modesHash
                FailedList = $res.FailedList
                LinksFile  = $res.LinksFile
            }
        }
        if ([int]$res.Failed -gt 0) { exit 1 } else { exit 0 }
    }
    Write-WarnLine 'elevated run produced no result file'
    if ($PassThru) { return [pscustomobject]@{ Restored = 0; Kept = 0; Skipped = 0; Failed = -1; Modes = @{}; FailedList = $null; LinksFile = $null } }
    exit 1
}

if (-not (Test-Path -LiteralPath $dstFull)) { throw "destination not found: $dstFull" }

$loadedFromCache = $false
if (-not $Entries -or $Entries.Count -eq 0) {
    if (-not $Rescan -and (Test-Path -LiteralPath $linksFile)) {
        $cached = Read-JsonFile -Path $linksFile
        if ($cached -and $cached.entries -and $cached.source -and ((Get-NormalizedPath ([string]$cached.source)).Equals($srcFull, [StringComparison]::OrdinalIgnoreCase))) {
            $Entries = @($cached.entries)
            $loadedFromCache = $true
            Write-Info "loaded $($Entries.Count) reparse points from cached inventory ($linksFile)"
        }
    }
    if (-not $Entries -or $Entries.Count -eq 0) {
        Write-Info "enumerating reparse points of $srcFull"
        $Entries = @(Get-ReparseEntries -Root $srcFull -ExcludeDirs $excludedRel)
    }
}

# Probe once: deciding per file by catching an exception costs ~10x more than the IO itself.
$allowSymlink = Test-SymlinkCapable -ProbeDirectory (Join-Path $metaDir '.symlink-probe')
if (-not $allowSymlink) {
    Write-Info 'symbolic links are not permitted here -> file links fall back to hard links / copies'
}

$modes = @{}
$failed = [System.Collections.Generic.List[string]]::new()
$restored = 0; $skipped = 0; $kept = 0

foreach ($e in $Entries) {
    $rel = [string]$e.Rel
    if (-not $rel) { continue }
    if (Test-RelativePathExcluded -RelPath $rel -ExcludedRel $excludedRel) { $skipped++; continue }

    $dstPath = Join-Path $dstFull $rel
    $target = Convert-LinkTarget -Target $e.Target -SourceRoot $srcFull -CloneRoot $dstFull
    if ([string]::IsNullOrWhiteSpace($target)) {
        $failed.Add("$rel : no target recorded")
        continue
    }
    # Leave links that a previous step (e.g. the project's own ue_setup_helper.py or an earlier
    # restore run) already built correctly, so this script can be used as a fast gap filler.
    if (Test-Path -LiteralPath $dstPath) {
        $existing = Get-Item -LiteralPath $dstPath -Force -ErrorAction SilentlyContinue
        if ($existing) {
            if (($existing.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                $cur = (Strip-NtPathPrefix ($existing.Target -join ';')).TrimEnd('\')
                $want = (Strip-NtPathPrefix ([string]$target)).TrimEnd('\')
                if ([string]::Equals($cur, $want, [StringComparison]::OrdinalIgnoreCase)) {
                    $kept++
                    $keptMode = if ($existing -is [System.IO.DirectoryInfo]) {
                        if ($existing.LinkType -eq 'SymbolicLink') { 'SymlinkDir' } else { 'Junction' }
                    } else { 'SymlinkFile' }
                    if (-not $modes.ContainsKey($keptMode)) { $modes[$keptMode] = 0 }
                    $modes[$keptMode]++
                    continue
                }
            } elseif ($existing.LinkType -eq 'HardLink' -and -not ($existing -is [System.IO.DirectoryInfo])) {
                $tItem = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
                if ($tItem -and $tItem.Length -eq $existing.Length) {
                    $kept++
                    if (-not $modes.ContainsKey('HardLink')) { $modes['HardLink'] = 0 }
                    $modes['HardLink']++
                    continue
                }
            }
        }
    }
    try {
        if (Test-Path -LiteralPath $dstPath) { Remove-EntryNoFollow -Path $dstPath }
        $mode = New-ReparseLink -Path $dstPath -Target $target -Kind $e.Kind -SymlinkFallback $SymlinkFallback -AllowSymlink $allowSymlink
        if ($mode -eq 'Skipped') { $skipped++; continue }
        if (-not $modes.ContainsKey($mode)) { $modes[$mode] = 0 }
        $modes[$mode]++
        $restored++
        if (($restored % 2000) -eq 0) { Write-Info "  restored $restored ..." }
    } catch {
        $failed.Add("$rel : $($_.Exception.Message)")
    }
}

if (-not $loadedFromCache) {
    $inventory = @($Entries | Select-Object Rel, Kind, Target)
    Write-JsonFile -Path $linksFile -Object ([pscustomobject]@{
        schema      = $script:CowCloneSchema
        source      = $srcFull
        destination = $dstFull
        entries     = $inventory
    })
}

$failedList = Join-Path $metaDir "$metaBase.links.failed.txt"
if ($failed.Count -gt 0) {
    [System.IO.File]::WriteAllLines($failedList, $failed, [System.Text.UTF8Encoding]::new($false))
} elseif (Test-Path -LiteralPath $failedList) {
    Remove-Item -LiteralPath $failedList -Force -ErrorAction SilentlyContinue
}

Write-Info ("restored {0} / kept {1} / skipped {2} / failed {3}" -f $restored, $kept, $skipped, $failed.Count)
if (-not $PassThru) {
    foreach ($k in $modes.Keys) { Write-Info ("  {0,-12} {1,6}" -f $k, $modes[$k]) }
}
if ($failed.Count -gt 0) { Write-WarnLine "first failures:`n    $($failed[0..([Math]::Min(4,$failed.Count-1))] -join "`n    ")" }

$resultObj = [pscustomobject]@{
    Restored   = $restored
    Kept       = $kept
    Skipped    = $skipped
    Failed     = $failed.Count
    Modes      = $modes
    FailedList = $failedList
    LinksFile  = $linksFile
}
if ($ResultFile) { Write-JsonFile -Path $ResultFile -Object $resultObj }
if ($PassThru) { return $resultObj }
if ($failed.Count -gt 0) { exit 1 }
exit 0

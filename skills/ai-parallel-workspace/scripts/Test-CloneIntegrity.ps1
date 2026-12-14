#Requires -Version 7.0
<#
.SYNOPSIS
    Verifies a copy-on-write workspace clone: links, isolation, p4 state and space.

.DESCRIPTION
    Checks, in order:
      1. tree parity        file count and logical size vs the source (excluding excluded dirs)
      2. links              every source reparse point exists in the clone with the
                            exact expected target (rewritten / absolute)
      3. no write-through   no link in the clone may resolve inside the source
      4. isolation          optional: modify read-only files in the clone and prove the source
                            bytes do not change (this also catches stray hard links to source)
      5. p4                 have count vs source, opened files, sampled source revisions vs clone
      6. space              logical size vs physical bytes consumed on the volume

.PARAMETER Source
    Original workspace root. Optional when _meta/<name>.clone.json records the source.

.PARAMETER Destination
    Clone root.

.PARAMETER ExcludeDirs
    Excluded relative directories. Defaults to _meta/<name>.clone.json excludeDirs.

.PARAMETER SampleCount
    Number of files used by the isolation test.

.PARAMETER SkipIsolationTest
    Skip step 4 (it temporarily modifies read-only files in the clone, then restores them).

.EXAMPLE
    .\Test-CloneIntegrity.ps1 -Source X:\p4\MyProject -Destination X:\ai-parallel-ws\MyProject-01
#>
[CmdletBinding()]
param(
    [string]$Source,
    [Parameter(Mandatory)][string]$Destination,
    [string[]]$ExcludeDirs,
    [int]$SampleCount = 3,
    [switch]$SkipIsolationTest
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

$dstFull = Get-NormalizedPath $Destination
if (-not (Test-Path -LiteralPath $dstFull)) { throw "clone not found: $dstFull" }

$loc = Get-CloneMetaLocations -Destination $dstFull
$metaFile = $loc.CloneJson
$meta = if (Test-Path -LiteralPath $metaFile) { Read-JsonFile -Path $metaFile } else { $null }

if (-not $Source) {
    if ($meta -and $meta.source) {
        $Source = [string]$meta.source
    } else {
        throw "cannot infer -Source from metadata ($metaFile not found); pass -Source explicitly"
    }
}
$srcFull = Get-NormalizedPath $Source
if (-not (Test-Path -LiteralPath $srcFull)) { throw "source workspace not found: $srcFull" }

$excludedRel = Resolve-CloneExcludedDirs -Destination $dstFull -ExcludeDirs $ExcludeDirs -ExplicitlyProvided:($PSBoundParameters.ContainsKey('ExcludeDirs'))

$failures = [System.Collections.Generic.List[string]]::new()
$checks = 0

function Add-Check {
    param([bool]$Ok, [string]$Name, [string]$Detail)
    $script:checks++
    if ($Ok) { Write-Ok "$Name $Detail" } else { Write-Fail "$Name $Detail"; $script:failures.Add("$Name $Detail") }
}

Write-Host ''
Write-Host 'ai-parallel-workspace :: integrity check' -ForegroundColor White
Write-Info "source      : $srcFull"
Write-Info "destination : $dstFull"
Write-Info "exclude dirs: $($excludedRel -join '; ')"

# --------------------------------------------------------- 1. tree & links ---
Write-Section 'Tree parity'
$srcInv = Get-WorkspaceInventory -Root $srcFull -ExcludeDirs $excludedRel -IncludeReparseEntries
$dstInv = Get-WorkspaceInventory -Root $dstFull -ExcludeDirs $excludedRel -IncludeReparseEntries

Write-Info ("source: {0:N0} files + {1:N0} links / {2:N2} GB" -f $srcInv.Files, $srcInv.ReparsePoints, ($srcInv.Bytes / 1GB))
Write-Info ("clone : {0:N0} files + {1:N0} links / {2:N2} GB" -f $dstInv.Files, $dstInv.ReparsePoints, ($dstInv.Bytes / 1GB))

# A file symlink that could not be recreated as a link is materialised as a real file, so
# compare files+links, not files alone. Allow ±2% variance for minor untracked/cache files.
$srcTotal = $srcInv.Files + $srcInv.ReparsePoints
$dstTotal = $dstInv.Files + $dstInv.ReparsePoints
$treeOk = ($dstTotal -ge [int64]($srcTotal * 0.98)) -and ($dstTotal -le ([int64]($srcTotal * 1.02) + 5))
Add-Check $treeOk 'entry count' "clone=$dstTotal source=$srcTotal (within ±2%)"
# Copies created for un-linkable symlinks make the clone bigger; it must never be much smaller.
$sizeOk = ($dstInv.Bytes -ge ($srcInv.Bytes * 0.98)) -and ($dstInv.Bytes -le (($srcInv.Bytes * 1.15) + 1MB))
Add-Check $sizeOk 'logical size consistent' ("clone={0:N2} GB source={1:N2} GB" -f ($dstInv.Bytes / 1GB), ($srcInv.Bytes / 1GB))

# ----------------------------------------------------------------- 2. links ---
Write-Section 'Reparse points'
$expected = @($srcInv.ReparseEntries)
$dstLinks = @($dstInv.ReparseEntries)
Write-Info "source links=$($expected.Count)  clone links=$($dstLinks.Count)"

$cloneMap = @{}
foreach ($l in $dstLinks) { $cloneMap[$l.Rel.ToLowerInvariant()] = $l }

$missing = 0; $wrongTarget = 0; $writeThrough = 0; $materialized = 0; $hardlinked = 0
foreach ($e in $expected) {
    $key = $e.Rel.ToLowerInvariant()
    if (-not $cloneMap.ContainsKey($key)) {
        # No reparse point there. Valid when the source entry was a file symbolic link and the
        # clone holds either a same-volume hard link or a materialised copy of the target.
        $materialisedPath = Join-Path $dstFull $e.Rel
        $isMaterialised = $false
        $isHardLink = $false
        if (Test-Path -LiteralPath $materialisedPath) {
            if (Test-Path -LiteralPath $materialisedPath -PathType Leaf) {
                $targetPath = Convert-LinkTarget -Target $e.Target -SourceRoot $srcFull -CloneRoot $dstFull
                $tItem = Get-Item -LiteralPath $targetPath -Force -ErrorAction SilentlyContinue
                $mItem = Get-Item -LiteralPath $materialisedPath -Force -ErrorAction SilentlyContinue
                if ($tItem -and $mItem -and ($tItem.Length -eq $mItem.Length)) {
                    if ($mItem.LinkType -eq 'HardLink') { $isHardLink = $true }
                    else { $isMaterialised = $true }
                }
            } else {
                $isMaterialised = $true
            }
        }
        if ($isHardLink) { $hardlinked++; continue }
        if ($isMaterialised) { $materialized++; continue }
        $missing++
        if ($missing -le 5) { Write-Fail "missing link: $($e.Rel)" }
        continue
    }
    $actual = $cloneMap[$key]
    $want = Convert-LinkTarget -Target $e.Target -SourceRoot $srcFull -CloneRoot $dstFull
    $aW = (Strip-NtPathPrefix $actual.Target).TrimEnd('\')
    $wW = (Strip-NtPathPrefix ([string]$want)).TrimEnd('\')
    if (-not [string]::Equals($aW, $wW, [StringComparison]::OrdinalIgnoreCase)) {
        $wrongTarget++
        if ($wrongTarget -le 5) { Write-Fail "wrong target: $($e.Rel)`n         want: $wW`n         got : $aW" }
    }
    $resolved = $aW
    if ($resolved -and (Test-PathUnderRoot -Child $resolved -Root $srcFull)) {
        $writeThrough++
        if ($writeThrough -le 5) { Write-Fail "WRITE-THROUGH RISK: $($e.Rel) -> $resolved (inside source)" }
    }
}
Add-Check ($missing -eq 0) 'all links present or materialised' "missing=$missing hardlinked=$hardlinked materialised=$materialized"
if ($materialized -gt 0) {
    Write-WarnLine "$materialized file symbolic links were materialised as copies (no SeCreateSymbolicLinkPrivilege)"
    Write-Info '  -> run Restore-WorkspaceLinks.ps1 -Elevate -Approved (or enable Developer Mode) to turn them into links'
}
Add-Check ($wrongTarget -eq 0) 'all link targets exact' "mismatched=$wrongTarget"
Add-Check ($writeThrough -eq 0) 'no link points back into the source' "offending=$writeThrough"

# ------------------------------------------------------------- 3. isolation ---
if (-not $SkipIsolationTest) {
    Write-Section 'Isolation (clone writes must not reach the source)'
    $candidates = [System.Collections.Generic.List[string]]::new()
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($dstFull)
    while ($stack.Count -gt 0 -and $candidates.Count -lt 200) {
        $dir = $stack.Pop()
        try { $items = [System.IO.DirectoryInfo]::new($dir).EnumerateFileSystemInfos() } catch { continue }
        foreach ($it in $items) {
            if (($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
            if ($it -is [System.IO.DirectoryInfo]) {
                $relDir = $it.FullName.Substring($dstFull.Length).TrimStart('\')
                if (Test-RelativePathExcluded -RelPath $relDir -ExcludedRel $excludedRel) { continue }
                $stack.Push($it.FullName)
                continue
            }
            # Only pick read-only files (unopened in p4) that also exist in the source with the
            # same size, so we never touch files the user has opened/edited in the clone.
            if (($it.Attributes -band [System.IO.FileAttributes]::ReadOnly) -eq 0) { continue }
            if ($it.Length -lt 1024 -or $it.Length -gt 5MB) { continue }
            $relFile = $it.FullName.Substring($dstFull.Length).TrimStart('\')
            $srcCandidate = Join-Path $srcFull $relFile
            $srcInfo = Get-Item -LiteralPath $srcCandidate -Force -ErrorAction SilentlyContinue
            if (-not $srcInfo -or ($srcInfo.Length -ne $it.Length)) { continue }
            $candidates.Add($it.FullName)
            if ($candidates.Count -ge 200) { break }
        }
    }
    if ($candidates.Count -eq 0) {
        Write-WarnLine 'no suitable read-only file found for the isolation test; skipped'
    } else {
        $picked = @($candidates | Get-Random -Count ([Math]::Min($SampleCount, $candidates.Count)))
        $isolated = 0
        foreach ($cloneFile in $picked) {
            $rel = $cloneFile.Substring($dstFull.Length).TrimStart('\')
            $srcFile = Join-Path $srcFull $rel
            $before = (Get-FileHash -LiteralPath $srcFile -Algorithm SHA256).Hash
            $cloneItem = Get-Item -LiteralPath $cloneFile -Force
            $origAttrs = $cloneItem.Attributes
            $origWriteUtc = $cloneItem.LastWriteTimeUtc
            try {
                $cloneItem.Attributes = [System.IO.FileAttributes]::Normal
                $marker = [System.Text.Encoding]::UTF8.GetBytes("`nCOWCLONE-ISOLATION-PROBE`n")
                $fs = [System.IO.File]::Open($cloneFile, 'Append', 'Write', 'None')
                try { $fs.Write($marker, 0, $marker.Length) } finally { $fs.Dispose() }
                $after = (Get-FileHash -LiteralPath $srcFile -Algorithm SHA256).Hash
                if ($before -eq $after) { $isolated++ }
                else { Write-Fail "source changed while writing clone: $rel" }
            } finally {
                # Always restore the clone file's exact bytes, timestamp, and attributes
                [System.IO.File]::Copy($srcFile, $cloneFile, $true)
                $restoredItem = Get-Item -LiteralPath $cloneFile -Force
                try { $restoredItem.LastWriteTimeUtc = $origWriteUtc } catch { }
                try { $restoredItem.Attributes = $origAttrs } catch { }
            }
        }
        Add-Check ($isolated -eq $picked.Count) 'clone writes stay in the clone' "verified=$isolated/$($picked.Count)"
    }
} else {
    Write-Info 'isolation test skipped (-SkipIsolationTest)'
}

# --------------------------------------------------------------------- 4. p4 ---
Write-Section 'Perforce state'
$p4config = Join-Path $dstFull '.p4config'
if (Test-Path -LiteralPath $p4config) {
    $cloneClient = $null
    foreach ($line in (Get-Content -LiteralPath $p4config)) {
        if ($line -match '^\s*P4CLIENT\s*=\s*(.+)$') { $cloneClient = $Matches[1].Trim() }
    }
    if (-not $cloneClient) { throw '.p4config has no P4CLIENT' }
    Write-Info "clone client: $cloneClient"

    $srcP4 = Resolve-P4WorkspaceInfo -WorkspaceRoot $srcFull
    $srcClient = $srcP4.Client

    if ($srcClient) {
        $srcSpecs = [System.Collections.Generic.List[string]]::new()
        foreach ($l in (& p4 -d $srcFull -c $srcClient have 2>&1)) {
            if ($l -match '^(//[^#]+#\d+) - ') { $srcSpecs.Add($Matches[1]) }
        }
        $srcHave = $srcSpecs.Count
        $dstHave = @(& p4 -d $dstFull -c $cloneClient have 2>&1 | Where-Object { $_ -match '^//[^#]+#\d+ - ' }).Count
        $dstOpened = @(& p4 -d $dstFull -c $cloneClient opened 2>&1 | Where-Object { $_ -match '^//' }).Count
        Write-Info "have: source=$srcHave clone=$dstHave   opened: $dstOpened"
        Add-Check ($dstHave -eq $srcHave) 'have count matches source' "clone=$dstHave source=$srcHave"
        Add-Check ($dstOpened -eq 0) 'clone has no opened files' "opened=$dstOpened"

        # Sample from the SOURCE workspace's have-revisions and verify the clone's fstat matches them.
        if ($srcSpecs.Count -gt 0) {
            $sample = @($srcSpecs | Get-Random -Count ([Math]::Min(20, $srcSpecs.Count)))
            $want = @{}
            foreach ($s in $sample) { if ($s -match '^(//[^#]+)#(\d+)$') { $want[$Matches[1]] = [int]$Matches[2] } }
            $fstat = & p4 -d $dstFull -c $cloneClient fstat -T depotFile,haveRev @sample 2>&1
            $got = @{}; $cur = $null
            foreach ($line in $fstat) {
                if ($line -match '^\.\.\. depotFile (.+)$') { $cur = $Matches[1].Trim(); $got[$cur] = $null }
                elseif ($line -match '^\.\.\. haveRev (\d+)$' -and $cur) { $got[$cur] = [int]$Matches[1]; $cur = $null }
            }
            $mismatch = 0
            foreach ($k in $want.Keys) { if (-not $got.ContainsKey($k) -or $got[$k] -ne $want[$k]) { $mismatch++ } }
            Add-Check ($mismatch -eq 0) 'sampled source have revisions match clone' "mismatched=$mismatch/$($sample.Count)"
        }
    } else {
        Write-WarnLine 'source client not resolvable; p4 checks skipped'
    }
} else {
    Write-WarnLine 'no .p4config in the clone; p4 checks skipped'
}

# ------------------------------------------------------------------ 5. space ---
Write-Section 'Space'
$vol = Get-VolumeInfo $dstFull
Write-Info ("clone logical   : {0:N2} GB" -f ($dstInv.Bytes / 1GB))
Write-Info ("volume          : $($vol.DriveLetter): ReFS  used={0:N1}GB  free={1:N1}GB" -f (($vol.SizeBytes - $vol.FreeBytes) / 1GB), ($vol.FreeBytes / 1GB))

if ($meta) {
    # Recompute instead of trusting the stored field, so summaries written by older versions
    # (which had the subtraction backwards) still yield a usable number.
    $delta = $null
    if ($null -ne $meta.freeBytesBefore -and $null -ne $meta.freeBytesAfter -and $meta.freeBytesBefore -gt 0) {
        $delta = [int64]$meta.freeBytesBefore - [int64]$meta.freeBytesAfter
    } elseif ($null -ne $meta.physicalDeltaBytes) {
        $delta = [int64]$meta.physicalDeltaBytes
    }
    if ($null -ne $delta) {
        $plausible = ($delta -ge 0) -and ($delta -le ($dstInv.Bytes * 1.05))
        if ($plausible) {
            Write-Info ("clone physical  : {0:N2} GB (measured at creation)" -f ($delta / 1GB))
            if ($dstInv.Bytes -gt 0) {
                $pct = $delta / $dstInv.Bytes
                Write-Info ("space saving    : {0:N1}%" -f (100.0 * (1 - $pct)))
                # If block cloning silently failed this would be near 100%.
                Add-Check ($pct -lt 0.10) 'block cloning effective' ("physical={0:N2} GB = {1:N1}% of logical" -f ($delta / 1GB), (100 * $pct))
            }
        } else {
            Write-WarnLine 'creation-time physical delta is unusable (another process was writing to the volume)'
            Write-Info '  measure it by deleting the clone: the freed bytes are its real footprint'
        }
    }
}

# ------------------------------------------------------------------ verdict ----
Write-Host ''
if ($failures.Count -eq 0) {
    Write-Host "INTEGRITY OK ($checks checks)" -ForegroundColor Green
    exit 0
} else {
    Write-Host "INTEGRITY FAILED ($($failures.Count)/$checks checks)" -ForegroundColor Red
    foreach ($f in $failures) { Write-Host "  - $f" -ForegroundColor Red }
    exit 1
}

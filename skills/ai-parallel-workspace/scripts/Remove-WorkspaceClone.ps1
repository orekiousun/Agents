#Requires -Version 7.0
<#
.SYNOPSIS
    Deletes a workspace clone and its p4 client safely.

.DESCRIPTION
    Order of operations:
      1. verify the target is a CoW clone and NEVER a registered source workspace
      2. resolve P4CLIENT from .p4config (or fallback to _meta/<name>.clone.json / .client.txt)
      3. refuse when the clone still has opened (unsubmitted) files unless -Force
      4. p4 client -d (fallback -d -f) to remove the client and its have-list from the server
      5. delete the local tree in one pass WITHOUT following any junction / symbolic link
         (a naive Remove-Item -Recurse can walk into the shared dependency folder)
      6. remove the clone's metadata files in _meta (and legacy _cowmeta)

    Refuses to run unless the target has positive CoW clone markers (_meta summary,
    _cow client name, or "CoW clone of" client description) unless -Force.
    Always refuses if any clone metadata records the target path as a source workspace.

.PARAMETER Destination
    Clone root to delete.

.PARAMETER KeepP4Client
    Keep the p4 client spec (only delete the local directory).

.PARAMETER Force
    Discard opened files in the clone and allow deleting an unverified clone directory.

.EXAMPLE
    .\Remove-WorkspaceClone.ps1 -Destination X:\ai-parallel-ws\MyProject-01
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Destination,
    [switch]$KeepP4Client,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

$dstFull = Get-NormalizedPath $Destination
$loc = Get-CloneMetaLocations -Destination $dstFull
$metaBase = $loc.BaseName

Write-Host ''
Write-Host 'ai-parallel-workspace :: remove clone' -ForegroundColor White
Write-Info "destination : $dstFull"

# ------------------------------------------------ guard against source delete --
$driveRoot = [System.IO.Path]::GetPathRoot($dstFull)
$candidateMetaDirs = @(
    $loc.MetaDir,
    $loc.LegacyMetaDir,
    (Join-Path $driveRoot 'ai-parallel-ws\_meta'),
    (Join-Path $driveRoot 'ai-parallel-ws\_cowmeta')
) | Select-Object -Unique

foreach ($mDir in $candidateMetaDirs) {
    if (-not (Test-Path -LiteralPath $mDir)) { continue }
    foreach ($cf in (Get-ChildItem -LiteralPath $mDir -Filter '*.clone.json' -File -ErrorAction SilentlyContinue)) {
        $m = Read-JsonFile -Path $cf.FullName
        if ($m -and $m.source) {
            $recordedSrc = Get-NormalizedPath ([string]$m.source)
            if ($recordedSrc.Equals($dstFull, [StringComparison]::OrdinalIgnoreCase)) {
                throw "REFUSING TO DELETE: '$dstFull' is registered as a SOURCE workspace in '$($cf.FullName)'. Never delete a source workspace with Remove-WorkspaceClone.ps1."
            }
        }
    }
}

# --------------------------------------------------------- resolve p4 client --
$p4config = Join-Path $dstFull '.p4config'
$metaObj = if (Test-Path -LiteralPath $loc.CloneJson) { Read-JsonFile -Path $loc.CloneJson } else { $null }

$client = $null
if (Test-Path -LiteralPath $p4config) {
    foreach ($line in (Get-Content -LiteralPath $p4config -ErrorAction SilentlyContinue)) {
        if ($line -match '^\s*P4CLIENT\s*=\s*(.+)$') { $client = $Matches[1].Trim() }
    }
}
if (-not $client -and $metaObj -and $metaObj.p4Client) {
    $client = [string]$metaObj.p4Client
}
if (-not $client -and (Test-Path -LiteralPath $loc.ClientTxt)) {
    foreach ($line in (Get-Content -LiteralPath $loc.ClientTxt -ErrorAction SilentlyContinue)) {
        if ($line -match '^Client:\s*(.+)$') { $client = $Matches[1].Trim(); break }
    }
}

# ---------------------------------------------------- verify clone identity --
$hasCloneMeta = (Test-Path -LiteralPath $loc.CloneJson) -or
                (Test-Path -LiteralPath $loc.LinksJson) -or
                (Test-Path -LiteralPath $loc.ClientTxt)
$isCowClientName = ($client -and ($client -match '_cow$'))
$isCowDescription = $false
$p4WorkDir = if (Test-Path -LiteralPath $dstFull) { $dstFull }
             elseif ($metaObj -and $metaObj.source -and (Test-Path -LiteralPath ([string]$metaObj.source))) { [string]$metaObj.source }
             else { $null }

if ($client -and -not $hasCloneMeta -and -not $isCowClientName) {
    $specArgs = @()
    if ($p4WorkDir) { $specArgs += @('-d', $p4WorkDir) }
    $specArgs += @('client', '-o', $client)
    $specOut = (& p4 @specArgs 2>&1) -join "`n"
    if ($specOut -match 'CoW clone of ') { $isCowDescription = $true }
}

$looksLikeClone = $hasCloneMeta -or $isCowClientName -or $isCowDescription
if (-not $Force -and -not $looksLikeClone) {
    if (Test-Path -LiteralPath $dstFull) {
        throw "refusing to delete: '$dstFull' does not look like a CoW clone (no _meta summary and client '$client' is not a *_cow clone). If this is a primary workspace, do NOT delete it; otherwise pass -Force."
    } else {
        Write-WarnLine 'destination does not exist and no clone metadata was found; nothing to do'
        exit 0
    }
}

# ----------------------------------------------------------------- p4 client --
if (-not $KeepP4Client -and $client) {
    Write-Info "p4 client   : $client"
    $p4BaseArgs = @()
    if ($p4WorkDir) { $p4BaseArgs += @('-d', $p4WorkDir) }

    $existsLine = @(& p4 @p4BaseArgs clients -e $client 2>&1 | Where-Object { $_ -match "\s$([regex]::Escape($client))\s" })
    if ($existsLine.Count -eq 0) {
        Write-Info "p4 client '$client' is already gone from the server"
    } else {
        $opened = @(& p4 @p4BaseArgs -c $client opened 2>&1 | Where-Object { $_ -match '^//' })
        if ($opened.Count -gt 0) {
            Write-WarnLine "$($opened.Count) files are still opened in this clone - they will be discarded"
            if (-not $Force) { throw 'refusing to discard opened files; submit/revert them first or pass -Force' }
            $null = & p4 @p4BaseArgs -c $client revert -k //... 2>&1
            $null = & p4 @p4BaseArgs -c $client revert //... 2>&1
        }
        # "p4 client -d" is the normal path; "-f" is often denied on shared servers.
        $out = & p4 @p4BaseArgs client -d $client 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-WarnLine "p4 client -d failed ($($out -join ' ')); retrying with -f"
            $out = & p4 @p4BaseArgs client -d -f $client 2>&1
        }
        if ($LASTEXITCODE -ne 0) { throw "p4 client -d failed: $out" }
        Write-Ok "p4 client deleted: $client"
    }
} elseif ($KeepP4Client) {
    Write-Info 'p4 client kept (-KeepP4Client)'
}

# ---------------------------------------------------------------- local tree --
if (-not (Test-Path -LiteralPath $dstFull)) {
    Write-WarnLine 'local clone directory does not exist; skipping directory removal'
} else {
    Write-Section 'Delete local tree (never following links)'
    $rmStats = Remove-TreeWithoutFollowingLinks -Root $dstFull
    if (Test-Path -LiteralPath $dstFull) { throw "failed to delete $dstFull" }
    Write-Info ("removed {0:N0} files, {1:N0} directories, {2:N0} reparse links (targets untouched)" -f $rmStats.FilesRemoved, $rmStats.DirectoriesRemoved, $rmStats.LinksRemoved)
    Write-Ok 'clone directory removed'
}

# ------------------------------------------------------------------ metadata --
$metaSuffixes = @(
    "$metaBase.clone.json",
    "$metaBase.links.json",
    "$metaBase.links.result.json",
    "$metaBase.links.failed.txt",
    "$metaBase.have.txt",
    "$metaBase.robocopy.log",
    "$metaBase.client.txt",
    "$metaBase.xprobe.txt",
    "$metaBase.flush.log",
    "$metaBase.flush.log.err"
)
foreach ($mDir in @($loc.MetaDir, $loc.LegacyMetaDir) | Select-Object -Unique) {
    if (-not (Test-Path -LiteralPath $mDir)) { continue }
    foreach ($f in $metaSuffixes) {
        $p = Join-Path $mDir $f
        if (Test-Path -LiteralPath $p) {
            Remove-Item -LiteralPath $p -Force
            Write-Info "removed $f"
        }
    }
    if ((Test-Path -LiteralPath $mDir) -and -not (Get-ChildItem -LiteralPath $mDir -Force)) {
        Remove-Item -LiteralPath $mDir -Force
        Write-Info "removed empty $mDir"
    }
}

$vol = Get-VolumeInfo $dstFull
Write-Host ''
Write-Host "DONE  free on $($vol.DriveLetter): $([math]::Round($vol.FreeBytes/1GB,1)) GB" -ForegroundColor Green

#Requires -Version 7.0
<#
.SYNOPSIS
    Self-test for the copy -> link-restore -> isolation -> safe-delete pipeline.

.DESCRIPTION
    Builds a small synthetic workspace (read-only files, excluded directories, plus
    internal/external junctions), runs the same code paths the real clone uses, and asserts:

      * Get-WorkspaceInventory skips excluded directories in one pass
      * Convert-LinkTarget strips \??\ prefixes and rewrites internal targets only
      * robocopy /XJ skips reparse points and excluded directories
      * external junctions keep their absolute target
      * in-workspace junctions are rewritten into the clone
      * no restored link resolves back into the source
      * writing to a clone file does not change the source
      * Restore-WorkspaceLinks is idempotent (second run reports Kept, not Restored)
      * Remove-WorkspaceClone refuses to delete a registered source workspace
      * safe delete removes the clone (and its links) without touching external link targets

    Everything happens under a throw-away directory on the pool volume.

.PARAMETER PoolDrive
    ReFS volume used for the test, e.g. X (any ReFS drive on this machine)

.PARAMETER ExternalTarget
    Optional external directory for the junction fixture. When omitted, a synthetic
    external directory with a sentinel file is created alongside the test fixture.

.EXAMPLE
    .\tests\Test-ClonePipeline.ps1 -PoolDrive X
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][char]$PoolDrive,
    [string]$ExternalTarget
)

$ErrorActionPreference = 'Stop'
$scriptsDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts'
. (Join-Path $scriptsDir 'CowClone.Common.ps1')

$drivePrefix = "$($PoolDrive.ToString().TrimEnd(':', '\'))`:"
$parentTestDir = "$drivePrefix\_cowselftest"
$root = Join-Path $parentTestDir ([guid]::NewGuid().ToString('N').Substring(0, 8))
$src = Join-Path $root 'src'
$dst = Join-Path $root 'dst'
$extDir = if ($ExternalTarget) { Get-NormalizedPath $ExternalTarget } else { Join-Path $root 'ext_shared_deps' }
$sentinelFile = if ($ExternalTarget) { $null } else { Join-Path $extDir 'sentinel.txt' }

$passed = 0; $failed = 0
function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) { Write-Ok $Name; $script:passed++ }
    else { Write-Fail $Name; $script:failed++ }
}

Write-Host ''
Write-Host 'ai-parallel-workspace :: pipeline self-test' -ForegroundColor White
Write-Info "work root : $root"
Write-Info "volume    : $drivePrefix"

try {
    if (-not (Test-IsReFsVolume "$drivePrefix\")) {
        throw "pool drive $drivePrefix is not ReFS"
    }
    if ($ExternalTarget -and -not (Test-Path -LiteralPath $extDir)) {
        throw "external target for the junction fixture not found: $extDir"
    }

    Write-Section 'Build fixture'
    if (-not $ExternalTarget) {
        New-Item -ItemType Directory -Force -Path $extDir | Out-Null
        [System.IO.File]::WriteAllText($sentinelFile, 'shared-dependency-sentinel')
    }
    New-Item -ItemType Directory -Force -Path (Join-Path $src 'dirA') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $src 'dirB\sub') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $src 'empty') | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $src 'Saved\Logs') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $src 'Saved\Logs\excluded.log'), 'should-be-excluded')

    $rnd = [System.Random]::new(1234)
    foreach ($i in 1..5) {
        $buf = [byte[]]::new(64KB); $rnd.NextBytes($buf)
        $fa = Join-Path $src "dirA\a$i.bin"
        $fb = Join-Path $src "dirB\sub\b$i.bin"
        [System.IO.File]::WriteAllBytes($fa, $buf)
        [System.IO.File]::WriteAllBytes($fb, $buf)
        # Mark files ReadOnly just like Perforce workspace files
        (Get-Item -LiteralPath $fa).Attributes = [System.IO.FileAttributes]::ReadOnly
        (Get-Item -LiteralPath $fb).Attributes = [System.IO.FileAttributes]::ReadOnly
    }
    New-Item -ItemType Junction -Path (Join-Path $src 'ext') -Target $extDir | Out-Null
    New-Item -ItemType Junction -Path (Join-Path $src 'int') -Target (Join-Path $src 'dirA') | Out-Null
    New-Item -ItemType Junction -Path (Join-Path $src 'Saved\excluded_junc') -Target $extDir | Out-Null
    Write-Ok 'fixture created (10 read-only files, 1 excluded dir, 3 junctions)'

    Write-Section 'Enumerate & Target Rewriting'
    $inv = Get-WorkspaceInventory -Root $src -ExcludeDirs @('Saved') -IncludeReparseEntries
    $entries = @($inv.ReparseEntries)
    Assert-True ($inv.Files -eq 10) "inventory counted $($inv.Files) files (excluded dir skipped)"
    Assert-True ($entries.Count -eq 2) "inventory found $($entries.Count) non-excluded reparse points"
    $rewrittenExt = Convert-LinkTarget -Target "\??\$extDir" -SourceRoot $src -CloneRoot $dst
    $rewrittenInt = Convert-LinkTarget -Target "\??\$(Join-Path $src 'dirA')" -SourceRoot $src -CloneRoot $dst
    Assert-True ($rewrittenExt -ieq $extDir) 'Convert-LinkTarget strips \??\ on external targets'
    Assert-True ($rewrittenInt -ieq (Join-Path $dst 'dirA')) 'Convert-LinkTarget strips \??\ and rewrites internal targets'

    Write-Section 'Copy'
    $rc = Invoke-RobocopyTree -Source $src -Destination $dst -ExcludeDirs @(Join-Path $src 'Saved')
    Assert-True $rc.Success "robocopy exit $($rc.ExitCode)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dst 'ext'))) 'junction not copied as a directory'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $dst 'Saved'))) 'excluded directory not copied'
    Assert-True (Test-Path -LiteralPath (Join-Path $dst 'dirA\a1.bin')) 'regular files copied'

    Write-Section 'Restore links'
    $res = & (Join-Path $scriptsDir 'Restore-WorkspaceLinks.ps1') -Source $src -Destination $dst -Entries $entries -ExcludeDirs @('Saved') -PassThru
    Assert-True ($res.Restored -eq 2 -and $res.Failed -eq 0) "restored $($res.Restored) links, failed $($res.Failed)"

    $extItem = Get-Item -LiteralPath (Join-Path $dst 'ext') -Force
    $intItem = Get-Item -LiteralPath (Join-Path $dst 'int') -Force
    Assert-True ($extItem.LinkType -eq 'Junction') 'external link is a junction'
    Assert-True ((Strip-NtPathPrefix ([string]$extItem.Target)).TrimEnd('\') -ieq $extDir.TrimEnd('\')) "external target kept absolute ($($extItem.Target))"
    Assert-True ((Strip-NtPathPrefix ([string]$intItem.Target)).TrimEnd('\') -ieq (Join-Path $dst 'dirA').TrimEnd('\')) "internal target rewritten into the clone ($($intItem.Target))"

    $bad = 0
    foreach ($l in @(Get-ReparseEntries -Root $dst)) {
        if (Test-PathUnderRoot -Child $l.Target -Root $src) { $bad++ }
    }
    Assert-True ($bad -eq 0) 'no clone link points back into the source'

    Write-Section 'Isolation'
    $srcFile = Join-Path $src 'dirA\a1.bin'
    $dstFile = Join-Path $dst 'dirA\a1.bin'
    $beforeHash = (Get-FileHash -LiteralPath $srcFile -Algorithm SHA256).Hash
    $beforeFree = Get-FreeBytes $root
    (Get-Item -LiteralPath $dstFile -Force).Attributes = [System.IO.FileAttributes]::Normal
    $fs = [System.IO.File]::Open($dstFile, 'Append', 'Write', 'None')
    try { $m = [System.Text.Encoding]::UTF8.GetBytes('COW-PROBE'); $fs.Write($m, 0, $m.Length) } finally { $fs.Dispose() }
    (Get-Item -LiteralPath $dstFile -Force).Attributes = [System.IO.FileAttributes]::ReadOnly
    $afterHash = (Get-FileHash -LiteralPath $srcFile -Algorithm SHA256).Hash
    $afterFree = Get-FreeBytes $root
    Assert-True ($beforeHash -eq $afterHash) 'writing to the clone left the source bytes unchanged'
    Assert-True (((Get-Item -LiteralPath $dstFile).Length) -gt ((Get-Item -LiteralPath $srcFile).Length)) 'clone file really changed'
    Write-Info ("copy-on-write cost of a 64 KB file append: {0:N1} KB" -f (($beforeFree - $afterFree) / 1KB))

    Write-Section 'Idempotency & Cached Inventory'
    # Second run omits -Entries so Restore-WorkspaceLinks loads from _meta/dst.links.json
    $res2 = & (Join-Path $scriptsDir 'Restore-WorkspaceLinks.ps1') -Source $src -Destination $dst -ExcludeDirs @('Saved') -PassThru
    Assert-True ($res2.Kept -eq 2 -and $res2.Restored -eq 0 -and $res2.Failed -eq 0) "second restore run is idempotent from cache (kept=$($res2.Kept), restored=$($res2.Restored))"
    Assert-True ((Strip-NtPathPrefix ([string](Get-Item -LiteralPath (Join-Path $dst 'int') -Force).Target)).TrimEnd('\') -ieq (Join-Path $dst 'dirA').TrimEnd('\')) 'targets still correct after re-run'

    Write-Section 'Safe delete & Source guard'
    # Write a mock clone.json recording $src as source, and verify Remove-WorkspaceClone refuses to delete $src
    $metaFile = Join-Path $root '_meta\dst.clone.json'
    Write-JsonFile -Path $metaFile -Object ([pscustomobject]@{ schema = $script:CowCloneSchema; source = $src; destination = $dst })
    $srcDeleteBlocked = $false
    try {
        & (Join-Path $scriptsDir 'Remove-WorkspaceClone.ps1') -Destination $src -KeepP4Client -Force *>$null
    } catch {
        if ($_.Exception.Message -match 'REFUSING TO DELETE') { $srcDeleteBlocked = $true }
    }
    Assert-True $srcDeleteBlocked 'Remove-WorkspaceClone refuses to delete a registered source workspace'

    $rmStats = Remove-TreeWithoutFollowingLinks -Root $dst
    Assert-True (-not (Test-Path -LiteralPath $dst)) "clone directory removed ($($rmStats.FilesRemoved) files, $($rmStats.LinksRemoved) links)"
    Assert-True (Test-Path -LiteralPath $extDir) 'external junction target survived the delete'
    if ($sentinelFile) {
        Assert-True (Test-Path -LiteralPath $sentinelFile) 'sentinel file inside external junction target survived the delete'
    }
    Assert-True (Test-Path -LiteralPath $src) 'source tree untouched'
}
catch {
    Write-Fail $_.Exception.Message
    $failed++
}
finally {
    if (Test-Path -LiteralPath $root) {
        try { [void](Remove-TreeWithoutFollowingLinks -Root $root) } catch { Write-WarnLine "cleanup failed: $root" }
    }
    if ((Test-Path -LiteralPath $parentTestDir) -and -not (Get-ChildItem -LiteralPath $parentTestDir -Force -ErrorAction SilentlyContinue)) {
        try { Remove-Item -LiteralPath $parentTestDir -Force -ErrorAction SilentlyContinue } catch { }
    }
}

Write-Host ''
if ($failed -eq 0) {
    Write-Host "PIPELINE SELF-TEST PASSED ($passed assertions)" -ForegroundColor Green
    exit 0
} else {
    Write-Host "PIPELINE SELF-TEST FAILED ($failed failed / $passed passed)" -ForegroundColor Red
    exit 1
}

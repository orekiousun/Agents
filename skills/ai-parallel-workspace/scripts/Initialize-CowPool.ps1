#Requires -Version 7.0
<#
.SYNOPSIS
    Prints (never executes) the exact steps needed to turn a disk into a ReFS
    Dev Drive suitable for copy-on-write workspace clones.

.DESCRIPTION
    Block cloning - the mechanism behind the zero-cost clone - exists only on
    ReFS. On Windows 11 clients a ReFS volume can only be created through the
    Dev Drive path; a plain "format as ReFS" is not offered.

    This script inspects a drive letter and emits a ready-to-paste plan. It never
    formats anything: destroying a volume is a decision the human has to make and
    run in an elevated shell.

.PARAMETER DriveLetter
    Candidate drive letter, e.g. H

.EXAMPLE
    .\Initialize-CowPool.ps1 -DriveLetter H
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][char]$DriveLetter,
    [switch]$SkipProbe
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

$letter = $DriveLetter.ToString().TrimEnd(':', '\')
$root = $letter + ':\'

Write-Host ''
Write-Host 'ai-parallel-workspace :: ReFS pool setup' -ForegroundColor White
Write-Section "Volume $letter`:"

$vol = Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue
if (-not $vol) {
    Write-Fail "volume $letter`: not found"
    exit 1
}
Write-Info "filesystem : $($vol.FileSystemType)"
Write-Info "label      : $($vol.FileSystemLabel)"
Write-Info "size       : $([math]::Round($vol.Size/1GB,1)) GB"
Write-Info "free       : $([math]::Round($vol.SizeRemaining/1GB,1)) GB"
Write-Info "cluster    : $([math]::Round($vol.AllocationUnitSize/1KB,0)) KB"

if ($vol.FileSystemType -eq 'ReFS') {
    Write-Host ''
    Write-Ok 'this volume is already ReFS - ready for copy-on-write clones'
    if ($SkipProbe) { Write-Info 'block-clone probe skipped (-SkipProbe)'; exit 0 }
    $probe = Join-Path $root ('.cow-probe-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        New-Item -ItemType Directory -Force -Path $probe | Out-Null
        $a = Get-FreeBytes $root
        $f = Join-Path $probe 'a.bin'
        $fs = [System.IO.File]::Create($f)
        $buf = [byte[]]::new(1MB); ([System.Random]::new()).NextBytes($buf)
        for ($i = 0; $i -lt 64; $i++) { $fs.Write($buf, 0, $buf.Length) }
        $fs.Dispose()
        $b = Get-FreeBytes $root
        Copy-Item -LiteralPath $f -Destination (Join-Path $probe 'b.bin')
        $c = Get-FreeBytes $root
        Write-Info ("wrote 64 MB       : {0:N1} MB consumed" -f (($a - $b) / 1MB))
        Write-Info ("copied those 64 MB: {0:N2} MB consumed  <- must be near zero for block cloning" -f (($b - $c) / 1MB))
        if ((($b - $c) / 1MB) -lt 8) { Write-Ok 'block cloning works on this volume' }
        else { Write-Fail 'copy consumed real space - block cloning is NOT active here' }
    } finally {
        if (Test-Path -LiteralPath $probe) { Remove-TreeWithoutFollowingLinks -Root $probe }
    }
    if ($vol.AllocationUnitSize -gt 65536) {
        Write-WarnLine 'cluster size above 64 KB amplifies copy-on-write writes; 4 KB is recommended'
    }
    exit 0
}

Write-WarnLine "this volume is $($vol.FileSystemType); copy-on-write clones require ReFS"
Write-Host ''
Write-Host 'Choose ONE of the following and run it in an ELEVATED PowerShell.' -ForegroundColor Yellow
Write-Host 'These commands DESTROY data on the target. Back up first.' -ForegroundColor Yellow

$disk = Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue | Select-Object -First 1
$diskNumber = if ($disk) { $disk.DiskNumber } else { '<disk-number>' }

Write-Section 'Option A - the disk exists only for the pool (fastest)'
Write-Host @"
  # format $letter`: in place as a Dev Drive (erases it)
  Format-Volume -DriveLetter $letter -DevDrive -NewFileSystemLabel CoWPool -Confirm:`$false

  # if that refuses because the volume already holds a filesystem:
  Remove-Partition -DriveLetter $letter -Confirm:`$false
  New-Partition -DiskNumber $diskNumber -UseMaximumSize -DriveLetter $letter | Out-Null
  Format-Volume -DriveLetter $letter -DevDrive -NewFileSystemLabel CoWPool -Confirm:`$false
"@

Write-Section 'Option B - keep existing data, carve out free space'
Write-Host @"
  # shrink the current volume, then build a Dev Drive in the new free space
  # (<keep-size> = everything except the new pool; the pool needs at least 50 GB)
  Resize-Partition -DriveLetter $letter -Size <keep-size>
  `$new = Get-PartitionSupportedSize -DiskNumber $diskNumber -PartitionNumber <partition-number>
  New-Partition -DiskNumber $diskNumber -UseMaximumSize -DriveLetter <new-letter> | Out-Null
  Format-Volume -DriveLetter <new-letter> -DevDrive -NewFileSystemLabel CoWPool -Confirm:`$false
"@

Write-Section 'Option C - no partition changes (VHDX backed)'
Write-Host @"
  # <size> = maximum logical size of the pool (dynamic VHDX, e.g. 1000GB); pick a new drive letter that is free
  `$vhd = '<some-drive>:\VHD\CoWPool.vhdx'
  New-Item -ItemType Directory -Force (Split-Path `$vhd) | Out-Null
  New-VHD -Path `$vhd -SizeBytes <size> -Dynamic | Out-Null
  Mount-VHD -Path `$vhd | Out-Null
  `$d = Get-Disk | Where-Object Location -EQ `$vhd
  Initialize-Disk -Number `$d.Number -PartitionStyle GPT
  New-Partition -DiskNumber `$d.Number -UseMaximumSize -DriveLetter <new-letter> | Out-Null
  Format-Volume -DriveLetter <new-letter> -DevDrive -NewFileSystemLabel CoWPool -Confirm:`$false

  # Mount-VHD is not persistent - re-mount at logon:
  `$act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -Command `"Mount-VHD -Path '`$vhd' -ErrorAction SilentlyContinue | Out-Null`""
  Register-ScheduledTask -TaskName 'MountCoWPool' -Action `$act -Trigger (New-ScheduledTaskTrigger -AtLogOn) -RunLevel Highest -Force
"@

Write-Section 'Verify afterwards'
Write-Host @"
  Get-Volume -DriveLetter <new-letter> | Select-Object FileSystemType,AllocationUnitSize
  fsutil devdrv query <new-letter>:            # needs elevation
  fsutil fsinfo refsinfo <new-letter>:         # shows the ReFS version (needs elevation)
  .\Initialize-CowPool.ps1 -DriveLetter <new-letter>   # re-runs the block-clone probe
"@

Write-Host ''
Write-Host 'Notes' -ForegroundColor Cyan
Write-Host '  - minimum Dev Drive size is 50 GB; the volume cannot be converted, only formatted'
Write-Host '  - ReFS cannot be shrunk; size it once'
Write-Host '  - put the pool on a different physical disk than the source workspace when possible'
Write-Host '  - after formatting, register it as a trusted Dev Drive: fsutil devdrv trust <letter>:'
exit 0

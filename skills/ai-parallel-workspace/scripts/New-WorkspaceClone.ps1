#Requires -Version 7.0
<#
.SYNOPSIS
    Creates a copy-on-write clone of a Perforce workspace and registers it as a
    new p4 client on the same stream, so the clone can submit changes natively.

.DESCRIPTION
    Steps:
      1. single-pass inventory of the source workspace (reparse points + size, skipping excluded dirs)
      2. robocopy /XJ  -> every file becomes a block clone (no data copied on ReFS)
      3. recreate all junctions / symbolic links (in-workspace targets are rewritten
         to the clone, external shared dependencies stay absolute)
      4. create a new p4 client from the source spec (same stream, new root)
      5. write .p4config into the clone (inheriting source settings, swapping P4CLIENT)
      6. p4 flush  -> record the source's have-revisions without downloading data
      7. neutralise the source's pending (opened) files to #have so the clone starts clean
      8. verify have count / opened count / sampled revisions

    The clone is an independent workspace: edits there never touch the source and
    are submitted through normal p4 submit.

.PARAMETER Source
    Existing p4 workspace root, e.g. X:\p4\MyProject

.PARAMETER Destination
    New clone root, e.g. X:\ai-parallel-ws\MyProject-01  (must be on the same ReFS volume)

.PARAMETER P4Client
    Client name for the clone. Generated from the source name when omitted.

.PARAMETER Pending
    Clean (default): restore the source's opened files to depot #have content so the
    clone starts clean. Skip: leave the copied content as is.

.PARAMETER ElevateLinks
    Recreate cross-volume symbolic links via an elevated pass (requires -Approved).

.EXAMPLE
    .\New-WorkspaceClone.ps1 -Source X:\p4\MyProject -Destination X:\ai-parallel-ws\MyProject-01

.EXAMPLE
    .\New-WorkspaceClone.ps1 -Source X:\p4\MyProject -Destination X:\ai-parallel-ws\MyProject-01 -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [string]$Destination,
    [string]$Branch,
    [int]$Index = 0,
    [string]$P4Client,
    [string[]]$ExcludeDirs,
    [string[]]$ExcludeFiles,
    [ValidateSet('Clean', 'Skip')][string]$Pending = 'Clean',
    [ValidateSet('Copy', 'Skip', 'Fail')][string]$SymlinkFallback = 'Copy',
    [string]$DepsRoot,
    [switch]$UseProjectLinkHelper,
    [switch]$ElevateLinks,
    [switch]$Approved,
    [int]$Threads = 32,
    [switch]$SkipP4,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

if (-not $PSBoundParameters.ContainsKey('ExcludeDirs')) { $ExcludeDirs = @($script:DefaultCloneExcludeDirs) }
if (-not $PSBoundParameters.ContainsKey('ExcludeFiles')) { $ExcludeFiles = @('.p4config') }
if (-not $ExcludeDirs) { $ExcludeDirs = @() }
if (-not $ExcludeFiles) { $ExcludeFiles = @() }

$srcFull = Get-NormalizedPath $Source

# Destination convention: <source drive>:\ai-parallel-ws\<branch>-<NN>
# The same helper is used by Test-CowEnvironment, so both scripts agree on the path.
$derivedDestination = -not $Destination
$dstFull = Resolve-CloneDestination -Source $srcFull -Destination $Destination -Branch $Branch -Index $Index -NoCreate:$DryRun
if ($derivedDestination) {
    $branchTag = if ($Branch) { $Branch } else { Split-Path -Leaf $srcFull }
    Write-Info "destination : $dstFull  (derived from branch '$branchTag')"
}
$metaDir = Join-Path (Split-Path -Parent $dstFull) '_meta'
$metaBase = Split-Path -Leaf $dstFull

$summary = [ordered]@{
    schema               = $script:CowCloneSchema
    startedAt            = (Get-Date).ToString('s')
    source               = $srcFull
    destination          = $dstFull
    p4Client             = $null
    p4Stream             = $null
    excludeDirs          = @($ExcludeDirs)
    excludeFiles         = @($ExcludeFiles)
    filesCopied          = 0
    bytesLogical         = 0
    freeBytesBefore      = 0
    freeBytesAfter       = 0
    physicalDeltaBytes   = 0
    reparseTotal         = 0
    reparseRestored      = 0
    reparseKept          = 0
    reparseSkipped       = 0
    reparseFailed        = 0
    reparseOutside       = 0
    reparseRewritten     = 0
    linkModes            = @{}
    haveSource           = 0
    haveClone            = 0
    openedClone          = 0
    pendingRestored      = 0
    pendingRemoved       = 0
    flushMode            = $null
    verifySampleMismatch = 0
    durationSeconds      = 0
    ok                   = $false
    error                = $null
    notes                = @()
    problems             = @()
}

$swTotal = [System.Diagnostics.Stopwatch]::StartNew()

# ----------------------------------------------------------------- preamble ---
Write-Host ''
Write-Host 'ai-parallel-workspace :: new workspace' -ForegroundColor White
Write-Section 'Pre-flight'
Write-Info "source      : $srcFull"
Write-Info "destination : $dstFull"
Write-Info "exclude dirs: $($ExcludeDirs -join '; ')"

if (-not (Test-Path -LiteralPath $srcFull -PathType Container)) { throw "source not found: $srcFull" }
if (Test-PathUnderRoot -Child $dstFull -Root $srcFull) { throw 'destination must not be inside the source' }
if (Test-Path -LiteralPath $dstFull) {
    $existing = @(Get-ChildItem -LiteralPath $dstFull -Force -ErrorAction SilentlyContinue)
    if ($existing.Count -gt 0 -and -not $Force) { throw "destination is not empty: $dstFull (use -Force to merge)" }
}

$srcVol = Get-VolumeInfo $srcFull
$dstVol = Get-VolumeInfo (Split-Path -Parent $dstFull)
if ($dstVol.FileSystem -ne 'ReFS') { throw "destination volume $($dstVol.DriveLetter): is $($dstVol.FileSystem); ReFS required" }
if ($srcVol.DriveLetter -ne $dstVol.DriveLetter) { throw "source and destination must share one volume for block cloning" }
Write-Ok "volume $($dstVol.DriveLetter): ReFS cluster=$($dstVol.ClusterSize) free=$([math]::Round($dstVol.FreeBytes/1GB,1))GB"

if (-not $SkipP4) {
    $p4cfgCheck = Test-P4ConfigEnabled
    if (-not $p4cfgCheck.Enabled) {
        Write-WarnLine 'P4CONFIG is not set in p4 -> run "p4 set P4CONFIG=.p4config" so p4 honours the clone .p4config'
        $summary.notes += 'p4configNotSetInRegistry'
    }
}

# --------------------------------------------------------- reparse inventory ---
Write-Section 'Reparse points & source inventory'
$excludedRel = @($ExcludeDirs | Where-Object { $_ } | ForEach-Object { ($_.Trim('\', '/') -replace '/', '\') })
$srcInv = Get-WorkspaceInventory -Root $srcFull -ExcludeDirs $excludedRel -IncludeReparseEntries
$reparse = @($srcInv.ReparseEntries)
$srcStats = $srcInv
$summary.reparseTotal = $reparse.Count

$symlinkCount = @($reparse | Where-Object { $_.Kind -in @('SymlinkFile', 'SymlinkDir') }).Count
$junctionCount = @($reparse | Where-Object { $_.Kind -eq 'Junction' }).Count
$crossVolSymlinks = 0
$dstRootDrive = [System.IO.Path]::GetPathRoot($dstFull)
foreach ($r in $reparse) {
    if ($r.Target -and [System.IO.Path]::IsPathRooted($r.Target)) {
        if (Test-PathUnderRoot -Child $r.Target -Root $srcFull) {
            $summary.reparseRewritten++
        } else {
            $summary.reparseOutside++
            if ($r.Kind -in @('SymlinkFile', 'SymlinkDir') -and ([System.IO.Path]::GetPathRoot($r.Target) -ine $dstRootDrive)) {
                $crossVolSymlinks++
            }
        }
    } else { $summary.reparseRewritten++ }
}
Write-Info "reparse points : $($reparse.Count) (junctions=$junctionCount  symbolic links=$symlinkCount  external=$($summary.reparseOutside)  rewritten=$($summary.reparseRewritten))"
Write-Info ("source tree    : {0:N0} files / {1:N2} GB logical (after exclusions)" -f $srcStats.Files, ($srcStats.Bytes / 1GB))

# Pre-check UAC approval BEFORE running the multi-minute robocopy step so the caller fails fast
if (($UseProjectLinkHelper -or $ElevateLinks) -and $crossVolSymlinks -gt 0 -and -not (Test-IsElevated)) {
    $probeBase = if (Test-Path -LiteralPath (Split-Path -Parent $dstFull)) { Split-Path -Parent $dstFull } else { $dstRootDrive }
    $canSymlinkNow = Test-SymlinkCapable -ProbeDirectory (Join-Path $probeBase ('.ai-parallel-ws-probe-' + [guid]::NewGuid().ToString('N').Substring(0, 8)))
    if (-not $canSymlinkNow -and -not $Approved) {
        Write-Host ''
        Write-Host '将要提权创建跨卷符号链接（这一步会弹出 Windows UAC 窗口）：' -ForegroundColor Yellow
        Write-Info "Restore-WorkspaceLinks.ps1 / Invoke-ProjectLinkHelper.ps1 on $dstFull ($crossVolSymlinks symbolic links)"
        Write-Host ''
        Write-WarnLine '尚未执行。请先向用户说明用途并取得同意，然后加 -Approved 重新运行（或去掉 -ElevateLinks / -UseProjectLinkHelper 使用免提权复制回退）。'
        exit 1224
    }
}

if ($DryRun) {
    Write-Section 'Dry run'
    Write-Info 'no change made. Planned operations:'
    Write-Info "  1) robocopy $srcFull -> $dstFull  (/XJ, excluded: $($ExcludeDirs -join ', '))"
    Write-Info "  2) recreate $($reparse.Count) reparse points"
    if (-not $SkipP4) {
        Write-Info '  3) p4 client -i (new client from source spec)'
        Write-Info '  4) p4 flush (record have-revisions)'
        Write-Info "  5) pending policy: $Pending"
    }
    exit 0
}

$metaWritten = $false
try {
    # -------------------------------------------------------------------- copy ---
    Write-Section 'Copy (block clone)'
    Write-Info ("copying {0:N0} files / {1:N2} GB - block cloning is metadata bound (~2,000 files/s)," -f $srcStats.Files, ($srcStats.Bytes / 1GB))
    Write-Info ("expect roughly {0:N0} minutes (heartbeat every 15s). Do not re-run it." -f [Math]::Ceiling($srcStats.Files / 2000 / 60))
    $summary.freeBytesBefore = Get-FreeBytes (Split-Path -Parent $dstFull)
    New-Item -ItemType Directory -Force -Path $dstFull | Out-Null
    if (-not (Test-Path -LiteralPath $metaDir)) { New-Item -ItemType Directory -Force -Path $metaDir | Out-Null }
    $logPath = Join-Path $metaDir "$metaBase.robocopy.log"

    # robocopy /XD only honours absolute paths (a relative path with a separator never matches)
    $excludeDirsAbsolute = @($ExcludeDirs | Where-Object { $_ } | ForEach-Object { Join-Path $srcFull $_ })
    $rc = Invoke-RobocopyTree -Source $srcFull -Destination $dstFull -ExcludeDirs $excludeDirsAbsolute -ExcludeFiles $ExcludeFiles -LogPath $logPath -Threads $Threads
    if (-not $rc.Success) {
        Write-Fail "robocopy failed with exit code $($rc.ExitCode)"
        Write-Info 'exit 9 usually means a file is locked by an editor/build running in the source workspace;'
        Write-Info 'close it and delete the destination, or re-run with -Force to merge into the partial tree.'
        if (Test-Path -LiteralPath $logPath) {
            Write-Info 'last interesting lines of the robocopy log:'
            Get-Content -LiteralPath $logPath -Tail 15 | ForEach-Object { Write-Info "  $_" }
        }
        throw "robocopy failed with exit code $($rc.ExitCode) (see $logPath)"
    }
    Write-Ok ("robocopy finished (exit {0}, {1:N1}s)" -f $rc.ExitCode, $rc.DurationSeconds)

    # --------------------------------------------------------- restore links ---
    Write-Section 'Restore reparse points'

    $depsRoot = $DepsRoot
    if (-not $depsRoot) {
        $cfg = Get-CowCloneConfig
        if ($cfg.depsRoot) { $depsRoot = $cfg.depsRoot; Write-Info "deps root : $depsRoot (from config)" }
    }
    $helperInClone = Join-Path $dstFull 'UnrealEngine\BatchFiles\ue_setup_helper.py'
    $helperInSource = Join-Path $srcFull 'UnrealEngine\BatchFiles\ue_setup_helper.py'
    $helper = if (Test-Path -LiteralPath $helperInClone) { $helperInClone } elseif (Test-Path -LiteralPath $helperInSource) { $helperInSource } else { $null }
    if ($UseProjectLinkHelper -and $helper) {
        if (-not $depsRoot) {
            Write-WarnLine 'no shared dependency root configured - run Initialize-CowDeps.ps1 first, or pass -DepsRoot'
            $summary.notes += 'linkHelperSkippedNoDepsRoot'
        } else {
            $hArgs = @{ Root = (Join-Path $dstFull 'UnrealEngine'); DepsRoot = $depsRoot; Op = 'link'; PassThru = $true }
            if ($Approved) { $hArgs.Approved = $true }
            $hr = & (Join-Path $PSScriptRoot 'Invoke-ProjectLinkHelper.ps1') @hArgs
            if ($hr.ExitCode -eq 1224) {
                Write-WarnLine 'elevation not approved - re-run with -Approved after the user agrees, or drop -UseProjectLinkHelper'
                $summary.notes += 'linkHelperNotApproved'
            } elseif ($hr.ExitCode -eq 0) {
                Write-Ok 'project link helper finished'
                $summary.notes += 'linkHelper=ok'
            } else {
                Write-WarnLine "project link helper exited with $($hr.ExitCode); native restore will fill the gaps"
                $summary.notes += "linkHelper=$($hr.ExitCode)"
            }
        }
    } elseif ($UseProjectLinkHelper) {
        Write-WarnLine 'ue_setup_helper.py not found; using native restore only'
    }

    $restoreScript = Join-Path $PSScriptRoot 'Restore-WorkspaceLinks.ps1'
    $restoreArgs = @{
        Source          = $srcFull
        Destination     = $dstFull
        Entries         = $reparse
        ExcludeDirs     = $excludedRel
        SymlinkFallback = $SymlinkFallback
        PassThru        = $true
    }
    if ($ElevateLinks) {
        $restoreArgs.Elevate = $true
        if ($Approved) { $restoreArgs.Approved = $true }
    }
    $linkResult = & $restoreScript @restoreArgs
    if ($linkResult) {
        $summary.reparseKept = [int]$linkResult.Kept
        $summary.reparseRestored = [int]$linkResult.Restored + [int]$linkResult.Kept
        $summary.reparseSkipped = [int]$linkResult.Skipped
        $summary.reparseFailed = [int]$linkResult.Failed
        $summary.linkModes = $linkResult.Modes
        foreach ($k in $linkResult.Modes.Keys) { Write-Info ("{0,-12} {1,6}" -f $k, $linkResult.Modes[$k]) }
        if ($linkResult.Failed -gt 0) {
            Write-WarnLine "$($linkResult.Failed) links could not be restored - see $($linkResult.FailedList)"
            $summary.problems += "reparseFailed=$($linkResult.Failed)"
        }
    }
    Write-Ok "restored $($summary.reparseRestored) / $($reparse.Count) reparse points (new=$($linkResult.Restored) kept=$($linkResult.Kept))"

    # Measure clone tree stats AFTER link restoration so any materialised copies are included
    $cloneStats = Get-TreeStats -Root $dstFull
    $summary.filesCopied = $cloneStats.Files
    $summary.bytesLogical = $cloneStats.Bytes
    Write-Info ("clone tree  : {0:N0} files + {1:N0} links / {2:N2} GB logical" -f $cloneStats.Files, $cloneStats.ReparsePoints, ($cloneStats.Bytes / 1GB))

    # ---------------------------------------------------------------------- p4 ---
    if (-not $SkipP4) {
        Write-Section 'Perforce workspace'
        $p4Info = Resolve-P4WorkspaceInfo -WorkspaceRoot $srcFull
        $srcClient = $p4Info.Client
        $user = $p4Info.User
        if (-not $srcClient) { throw 'cannot resolve the p4 client in the source workspace' }
        Write-Ok "source client: $srcClient"
        $summary.notes += "sourceClient=$srcClient"

        $specText = (& p4 -d $srcFull -c $srcClient client -o 2>&1) -join "`n"
        $stream = $null; $srcRootSpec = $null
        if ($specText -match '(?m)^Stream:\s*(.+)$') { $stream = $Matches[1].Trim() }
        if ($specText -match '(?m)^Root:\s*(.+)$')   { $srcRootSpec = $Matches[1].Trim() }
        $summary.p4Stream = $stream

        if (-not $P4Client) {
            $hostTag = [System.Net.Dns]::GetHostName()
            $suffix = ($stream -replace '.*/', '') -replace '[^A-Za-z0-9_]', '_'
            if (-not $suffix) { $suffix = (Split-Path -Leaf $srcFull) -replace '[^A-Za-z0-9_]', '_' }
            $P4Client = "{0}_{1}_{2}_{3}_cow" -f $user, $hostTag, (Get-Random -Minimum 1000 -Maximum 9999), $suffix
        }
        if ((& p4 -d $srcFull clients -e $P4Client 2>&1 | Where-Object { $_ -match "\s$([regex]::Escape($P4Client))\s" }).Count -gt 0) {
            throw "p4 client already exists: $P4Client"
        }
        Write-Info "new client   : $P4Client"
        Write-Info "stream       : $stream"

        # --- build the spec from the source spec ------------------------------
        # NOTE: "p4 client -i" reads the specification from STDIN; it does not accept a
        # file argument. Field values use a tab separator, lines use CRLF.
        $specLines = @($specText -split "`n" | ForEach-Object { $_.TrimEnd("`r") })
        $skipDescriptionBody = $false
        $outLines = foreach ($line in $specLines) {
            if ($skipDescriptionBody) {
                if ($line -match '^\t') { continue } else { $skipDescriptionBody = $false }
            }
            if     ($line -match '^Client:')      { "Client:`t$P4Client" }
            elseif ($line -match '^Root:')        { "Root:`t$dstFull" }
            elseif ($line -match '^AltRoots:')    { 'AltRoots:' }
            elseif ($line -match '^Description:') {
                $skipDescriptionBody = $true
                "Description:`n`tCoW clone of $srcClient ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"
            }
            else { $line }
        }
        $newSpec = ($outLines -join "`r`n") + "`r`n"
        $specFile = Join-Path $metaDir "$metaBase.client.txt"
        [System.IO.File]::WriteAllText($specFile, $newSpec, [System.Text.UTF8Encoding]::new($false))

        # --- .p4config --------------------------------------------------------
        # Write .p4config before creating/flushing so -d $dstFull always has the exact config.
        $srcP4Config = Join-Path $srcFull '.p4config'
        if (Test-Path -LiteralPath $srcP4Config) {
            $out = [System.Collections.Generic.List[string]]::new()
            $seenClient = $false
            foreach ($l in (Get-Content -LiteralPath $srcP4Config)) {
                if ($l -match '^\s*P4CLIENT\s*=') { $out.Add("P4CLIENT=$P4Client"); $seenClient = $true }
                elseif ($l -match '^\s*P4USER\s*=' -and $user) { $out.Add("P4USER=$user") }
                else { $out.Add($l) }
            }
            if (-not $seenClient) { $out.Add("P4CLIENT=$P4Client") }
            $p4config = ($out -join "`r`n") + "`r`n"
            Write-Info 'source .p4config inherited (only P4CLIENT changed)'
        } else {
            $p4config = "P4USER=$user`r`nP4CLIENT=$P4Client`r`n"
            Write-Info 'source has no .p4config; wrote P4USER + P4CLIENT'
        }
        [System.IO.File]::WriteAllText((Join-Path $dstFull '.p4config'), $p4config, [System.Text.UTF8Encoding]::new($false))
        Write-Ok '.p4config written'
        foreach ($l in ($p4config.TrimEnd() -split "`r?`n")) { Write-Info "  $l" }

        $prevEnc = $OutputEncoding
        $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        try {
            $create = $newSpec | & p4 -d $srcFull client -i 2>&1
            if ($LASTEXITCODE -ne 0) { throw "p4 client -i failed: $create" }
            $summary.p4Client = $P4Client
        } finally { $OutputEncoding = $prevEnc }
        Write-Ok "p4 client created: $P4Client"

        # Persist intermediate clone.json as soon as the P4 client exists on the server
        Write-JsonFile -Path (Join-Path $metaDir "$metaBase.clone.json") -Object ([pscustomobject]$summary)

        # --- flush have-revisions ---------------------------------------------
        Write-Section 'Flush have-revisions'
        $haveLines = & p4 -d $srcFull -c $srcClient have 2>&1
        $specs = [System.Collections.Generic.List[string]]::new()
        foreach ($line in $haveLines) {
            if ($line -match '^(//[^#]+#\d+) - ') { $specs.Add($Matches[1]) }
        }
        $summary.haveSource = $specs.Count
        Write-Info ("source have entries: {0:N0}" -f $specs.Count)
        if ($specs.Count -eq 0) { throw 'source workspace has no have entries' }

        $argsFile = Join-Path $metaDir "$metaBase.have.txt"
        # "p4 -x" splits arguments on whitespace and does NOT strip surrounding quotes,
        # so entries whose depot path contains a space must never go through the args file.
        $noSpace = [System.Collections.Generic.List[string]]::new()
        $withSpace = [System.Collections.Generic.List[string]]::new()
        foreach ($s in $specs) { if ($s -match '\s') { $withSpace.Add($s) } else { $noSpace.Add($s) } }
        $sb = [System.Text.StringBuilder]::new()
        foreach ($s in $noSpace) { [void]$sb.Append($s).Append("`n") }
        [System.IO.File]::WriteAllText($argsFile, $sb.ToString(), [System.Text.UTF8Encoding]::new($false))
        Write-Info ("args file: {0:N0} entries, {1:N0} paths with spaces handled separately" -f $noSpace.Count, $withSpace.Count)

        $xProbe = Join-Path $metaDir "$metaBase.xprobe.txt"
        [System.IO.File]::WriteAllText($xProbe, ($noSpace[0] + "`n"), [System.Text.UTF8Encoding]::new($false))
        $probeOut = & p4 -d $dstFull -x $xProbe files 2>&1
        $xSupported = ($LASTEXITCODE -eq 0) -and (-not ($probeOut -match 'Invalid option|Unknown option'))

        $flushSw = [System.Diagnostics.Stopwatch]::StartNew()
        $flushLog = Join-Path $metaDir "$metaBase.flush.log"
        if ($xSupported) {
            $summary.flushMode = 'args-file'
            Write-Info ("flushing {0:N0} revisions (one batched command, quiet)" -f $noSpace.Count)
            $fr = Invoke-P4Quiet -Arguments @('-d', $dstFull, '-c', $P4Client, '-x', $argsFile, 'flush', '-q') -WorkingDirectory $dstFull -LogFile $flushLog
            if ($fr.ExitCode -ne 0) {
                $err = if (Test-Path -LiteralPath $fr.ErrorFile) { Get-Content -LiteralPath $fr.ErrorFile -Raw } else { '' }
                throw "p4 flush failed (exit $($fr.ExitCode)): $($err.Substring(0, [Math]::Min(400, $err.Length)))"
            }
        } else {
            $summary.flushMode = 'chunked'
            Write-WarnLine 'p4 -x unsupported, falling back to chunked command lines'
            $chunk = 150
            for ($i = 0; $i -lt $noSpace.Count; $i += $chunk) {
                $end = [Math]::Min($i + $chunk - 1, $noSpace.Count - 1)
                $slice = $noSpace.GetRange($i, $end - $i + 1).ToArray()
                $fr = Invoke-P4Quiet -Arguments (@('-d', $dstFull, '-c', $P4Client, 'flush', '-q') + $slice) -WorkingDirectory $dstFull -LogFile $flushLog
                if ($fr.ExitCode -ne 0) { throw "p4 flush failed at offset $i (exit $($fr.ExitCode))" }
                if (($i % 15000) -eq 0) { Write-Info ("  flushed {0:N0}/{1:N0}" -f $end, $noSpace.Count) }
            }
        }
        # paths with whitespace: pass them as a real argv array (PowerShell quotes each element)
        if ($withSpace.Count -gt 0) {
            $chunk = 100
            for ($i = 0; $i -lt $withSpace.Count; $i += $chunk) {
                $end = [Math]::Min($i + $chunk - 1, $withSpace.Count - 1)
                $slice = $withSpace.GetRange($i, $end - $i + 1).ToArray()
                $out = & p4 -d $dstFull -c $P4Client flush -q @slice 2>&1
                if ($LASTEXITCODE -ne 0) { throw "p4 flush failed for whitespace paths near '$($slice[0])'" }
            }
        }
        $flushSw.Stop()
        Write-Ok ("flush complete in {0:N1}s ({1:N0} files/s)" -f $flushSw.Elapsed.TotalSeconds, ($specs.Count / [Math]::Max(1, $flushSw.Elapsed.TotalSeconds)))

        # --- pending (opened) files -------------------------------------------
        $openedLines = @(& p4 -d $srcFull -c $srcClient opened 2>&1 | Where-Object { $_ -match '^//' })
        if ($openedLines.Count -gt 0) {
            Write-Section "Pending files in source ($($openedLines.Count))"
            if ($Pending -eq 'Clean') {
                $streamPrefix = if ($stream) { $stream.TrimEnd('/') + '/' } else { $null }
                foreach ($line in $openedLines) {
                    if ($line -notmatch '^(//[^#]+)#\d+ - (\S+)') { continue }
                    $depot = $Matches[1]; $action = $Matches[2]
                    if ($action -in @('add', 'branch', 'move/add')) {
                        $local = $null
                        $whereOut = @(& p4 -d $dstFull -c $P4Client where $depot 2>&1)
                        foreach ($wl in $whereOut) {
                            # p4 where format: //depot/... //client/... <local path>
                            if ($wl -match '\s([A-Za-z]:\\.+)$') { $local = $Matches[1].Trim(); break }
                        }
                        if (-not $local -and $streamPrefix -and $depot.StartsWith($streamPrefix, [StringComparison]::OrdinalIgnoreCase)) {
                            $rel = $depot.Substring($streamPrefix.Length) -replace '/', '\'
                            $local = Join-Path $dstFull $rel
                        }
                        if ($local -and (Test-Path -LiteralPath $local)) {
                            Remove-EntryNoFollow -Path $local
                            $summary.pendingRemoved++
                        }
                    } else {
                        # Sync specifically to #have so the clone matches the source's synced revision, not #head.
                        $out = & p4 -d $dstFull -c $P4Client sync -f "$depot#have" 2>&1
                        if ($LASTEXITCODE -eq 0) { $summary.pendingRestored++ }
                        else { $summary.problems += "pending restore failed: $depot" }
                    }
                }
                Write-Info "restored=$($summary.pendingRestored) removed=$($summary.pendingRemoved)"
            } else {
                Write-WarnLine 'pending files left as copied; they will show as modified/untracked in the clone'
                $summary.notes += "pendingLeftAsIs=$($openedLines.Count)"
            }
        }

        # --- verify ------------------------------------------------------------
        Write-Section 'Verify'
        $cloneHave = @(& p4 -d $dstFull -c $P4Client have 2>&1 | Where-Object { $_ -match '^//[^#]+#\d+ - ' })
        $summary.haveClone = $cloneHave.Count
        $summary.openedClone = @(& p4 -d $dstFull -c $P4Client opened 2>&1 | Where-Object { $_ -match '^//' }).Count
        Write-Info ("have   : source={0:N0}  clone={1:N0}" -f $summary.haveSource, $summary.haveClone)
        Write-Info ("opened : clone={0}" -f $summary.openedClone)

        if ($summary.haveClone -ne $summary.haveSource) {
            Write-WarnLine 'have count mismatch - run Test-CloneIntegrity.ps1 for details'
            $summary.problems += 'haveCountMismatch'
        } else {
            Write-Ok 'have count matches the source'
        }
        if ($summary.openedClone -ne 0) {
            Write-WarnLine "clone still has $($summary.openedClone) opened files"
            $summary.problems += 'cloneHasOpened'
        } else {
            Write-Ok 'clone has no opened files'
        }

        $sample = @($specs | Get-Random -Count ([Math]::Min(20, $specs.Count)))
        $fstat = & p4 -d $dstFull -c $P4Client fstat -T depotFile,haveRev @sample 2>&1
        $have = @{}; $cur = $null
        foreach ($line in $fstat) {
            if ($line -match '^\.\.\. depotFile (.+)$') { $cur = $Matches[1].Trim(); $have[$cur] = $null }
            elseif ($line -match '^\.\.\. haveRev (\d+)$' -and $cur) { $have[$cur] = [int]$Matches[1]; $cur = $null }
        }
        foreach ($s in $sample) {
            if ($s -match '^(//[^#]+)#(\d+)$') {
                $p = $Matches[1]; $want = [int]$Matches[2]
                if ($have.ContainsKey($p) -and $have[$p] -ne $want) { $summary.verifySampleMismatch++ }
            }
        }
        if ($summary.verifySampleMismatch -eq 0) { Write-Ok 'sampled revisions match' }
        else { Write-Fail "$($summary.verifySampleMismatch) sampled revisions differ"; $summary.problems += 'sampleMismatch' }
    } else {
        Write-Section 'Perforce workspace'
        Write-Info 'skipped (-SkipP4); the clone has no p4 client and no .p4config'
    }

    # ----------------------------------------------------------------- summary ---
    $summary.freeBytesAfter = Get-FreeBytes (Split-Path -Parent $dstFull)
    # Consuming space means free went DOWN, so the delta is before minus after.
    $summary.physicalDeltaBytes = $summary.freeBytesBefore - $summary.freeBytesAfter
    $swTotal.Stop()
    $summary.durationSeconds = [math]::Round($swTotal.Elapsed.TotalSeconds, 1)
    $summary.ok = ($summary.reparseFailed -eq 0) -and (@($summary.problems).Count -eq 0)

    # Free-space deltas are only meaningful if nothing else was writing to the volume.
    $measurementReliable = ($summary.physicalDeltaBytes -ge 0) -and ($summary.physicalDeltaBytes -le ($summary.bytesLogical * 1.05))
    if (-not $measurementReliable) { $summary.notes += 'physicalDeltaUnreliable' }

    Write-Section 'Result'
    Write-Info ("duration        : {0:N1}s" -f $summary.durationSeconds)
    Write-Info ("files           : {0:N0}" -f $summary.filesCopied)
    Write-Info ("logical size    : {0:N2} GB" -f ($summary.bytesLogical / 1GB))
    if ($measurementReliable) {
        $usedGB = $summary.physicalDeltaBytes / 1GB
        $usedPct = 100.0 * $summary.physicalDeltaBytes / [Math]::Max(1L, $summary.bytesLogical)
        Write-Info ("physical on disk: {0:N2} GB ({1:N1}% of logical)" -f $usedGB, $usedPct)
    } else {
        Write-WarnLine ("physical delta  : {0:N2} GB - implausible, another process was writing to this volume; re-measure with Test-CloneIntegrity.ps1" -f ($summary.physicalDeltaBytes / 1GB))
    }
    Write-Info ("reparse points  : restored {0} (kept {1}) / skipped {2} / failed {3}" -f $summary.reparseRestored, $summary.reparseKept, $summary.reparseSkipped, $summary.reparseFailed)
    if ($summary.p4Client) { Write-Info ("p4 client       : {0} (stream {1})" -f $summary.p4Client, $summary.p4Stream) }
    Write-Info ("summary json    : $metaDir\$metaBase.clone.json")

    Write-JsonFile -Path (Join-Path $metaDir "$metaBase.clone.json") -Object ([pscustomobject]$summary)
    $metaWritten = $true
} catch {
    $summary.error = $_.Exception.Message
    $summary.ok = $false
    $swTotal.Stop()
    $summary.durationSeconds = [math]::Round($swTotal.Elapsed.TotalSeconds, 1)
    if (Test-Path -LiteralPath $metaDir) {
        try { Write-JsonFile -Path (Join-Path $metaDir "$metaBase.clone.json") -Object ([pscustomobject]$summary) } catch { }
    }
    throw
} finally {
    if (-not $metaWritten -and (Test-Path -LiteralPath $metaDir)) {
        try { Write-JsonFile -Path (Join-Path $metaDir "$metaBase.clone.json") -Object ([pscustomobject]$summary) } catch { }
    }
}

Write-Host ''
if ($summary.ok) {
    Write-Host 'CLONE READY' -ForegroundColor Green
    if ($summary.p4Client) {
        Write-Host "  cd $dstFull"
        Write-Host "  p4 -c $($summary.p4Client) opened"
    }
    exit 0
} else {
    Write-Host 'CLONE CREATED WITH WARNINGS - review the problems/notes above' -ForegroundColor Yellow
    if (@($summary.problems).Count -gt 0) { Write-Host "  problems: $($summary.problems -join '; ')" -ForegroundColor Yellow }
    if (@($summary.notes).Count -gt 0)    { Write-Host "  notes   : $($summary.notes -join '; ')" }
    exit 2
}

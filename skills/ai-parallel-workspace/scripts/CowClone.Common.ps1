#Requires -Version 7.0
<#
    CowClone.Common.ps1
    Shared helpers for the ai-parallel-workspace skill. Dot-source it, never run it directly.

        . "$PSScriptRoot\CowClone.Common.ps1"
#>

$script:CowCloneSchema = 'ai-parallel-workspace/1'
$script:DefaultCloneExcludeDirs = @('UnrealEngine\Marvel\Saved', 'UnrealEngine\.vs', 'UnrealEngine\.temp')

# ---------------------------------------------------------------- output ----

function Write-Section { param([string]$Text) Write-Host ''; Write-Host "== $Text ==" -ForegroundColor Cyan }
function Write-Ok      { param([string]$Text) Write-Host "  [OK]   $Text" -ForegroundColor Green }
function Write-WarnLine{ param([string]$Text) Write-Host "  [WARN] $Text" -ForegroundColor Yellow }
function Write-Fail    { param([string]$Text) Write-Host "  [FAIL] $Text" -ForegroundColor Red }
function Write-Info    { param([string]$Text) Write-Host "         $Text" }

# ------------------------------------------------------------------ paths ---

function Get-NormalizedPath {
    param([Parameter(Mandatory)][string]$Path)
    return ([System.IO.Path]::GetFullPath($Path)).TrimEnd('\')
}

function Strip-NtPathPrefix {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    return ($Path -replace '^\\\?\?\\', '' -replace '^\\\\\?\\', '')
}

function Get-DriveLetterFromPath {
    param([Parameter(Mandatory)][string]$Path)
    return [System.IO.Path]::GetPathRoot((Get-NormalizedPath $Path)).Substring(0, 1)
}

function Get-FreeBytes {
    param([Parameter(Mandatory)][string]$Path)
    $root = [System.IO.Path]::GetPathRoot((Get-NormalizedPath $Path))
    return [System.IO.DriveInfo]::new($root).AvailableFreeSpace
}

function Get-VolumeInfo {
    param([Parameter(Mandatory)][string]$Path)
    $letter = Get-DriveLetterFromPath $Path
    $v = Get-Volume -DriveLetter $letter -ErrorAction Stop
    return [pscustomobject]@{
        DriveLetter = $letter
        FileSystem  = $v.FileSystemType
        Label       = $v.FileSystemLabel
        ClusterSize = $v.AllocationUnitSize
        SizeBytes   = $v.Size
        FreeBytes   = $v.SizeRemaining
    }
}

function Test-IsReFsVolume {
    param([Parameter(Mandatory)][string]$Path)
    $root = [System.IO.Path]::GetPathRoot((Get-NormalizedPath $Path))
    return ([System.IO.DriveInfo]::new($root).DriveFormat -eq 'ReFS')
}

function Test-PathUnderRoot {
    param([Parameter(Mandatory)][string]$Child, [Parameter(Mandatory)][string]$Root)
    $c = Get-NormalizedPath (Strip-NtPathPrefix $Child)
    $r = Get-NormalizedPath (Strip-NtPathPrefix $Root)
    return ($c.Equals($r, [StringComparison]::OrdinalIgnoreCase) -or
            $c.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase))
}

# Clone destination convention: <source drive>:\ai-parallel-ws\<branch>-<NN>
# -Branch defaults to the source workspace folder name; the index auto-increments.
# -NoCreate leaves the pool folder alone (read-only checks and -DryRun use it).
function Resolve-CloneDestination {
    param(
        [Parameter(Mandatory)][string]$Source,
        [string]$Destination,
        [string]$Branch,
        [int]$Index = 0,
        [switch]$NoCreate
    )
    if ($Destination) { return (Get-NormalizedPath $Destination) }

    $srcFull = Get-NormalizedPath $Source
    $driveRoot = [System.IO.Path]::GetPathRoot($srcFull)
    $branchTag = if ($Branch) { $Branch } else { Split-Path -Leaf $srcFull }
    $poolRoot = Join-Path $driveRoot 'ai-parallel-ws'

    if ($Index -gt 0) {
        $result = Join-Path $poolRoot ('{0}-{1:D2}' -f $branchTag, $Index)
        if (-not $NoCreate -and -not (Test-Path -LiteralPath $poolRoot)) { [void][System.IO.Directory]::CreateDirectory($poolRoot) }
        return $result
    }

    $n = 1
    while (Test-Path -LiteralPath (Join-Path $poolRoot ('{0}-{1:D2}' -f $branchTag, $n))) { $n++ }
    $result = Join-Path $poolRoot ('{0}-{1:D2}' -f $branchTag, $n)
    if (-not $NoCreate -and -not (Test-Path -LiteralPath $poolRoot)) { [void][System.IO.Directory]::CreateDirectory($poolRoot) }
    return $result
}

function Get-CloneMetaLocations {
    param([Parameter(Mandatory)][string]$Destination)
    $dstFull = Get-NormalizedPath $Destination
    $parent = Split-Path -Parent $dstFull
    $base = Split-Path -Leaf $dstFull
    $metaDir = Join-Path $parent '_meta'
    $legacyDir = Join-Path $parent '_cowmeta'
    $activeDir = if (Test-Path -LiteralPath (Join-Path $metaDir "$base.clone.json")) { $metaDir }
                 elseif (Test-Path -LiteralPath (Join-Path $legacyDir "$base.clone.json")) { $legacyDir }
                 else { $metaDir }
    return [pscustomobject]@{
        MetaDir       = $metaDir
        LegacyMetaDir = $legacyDir
        ActiveMetaDir = $activeDir
        BaseName      = $base
        CloneJson     = Join-Path $activeDir "$base.clone.json"
        LinksJson     = Join-Path $activeDir "$base.links.json"
        ClientTxt     = Join-Path $activeDir "$base.client.txt"
    }
}

function Resolve-CloneExcludedDirs {
    param(
        [string]$Destination,
        [string[]]$ExcludeDirs,
        [switch]$ExplicitlyProvided
    )
    if ($ExplicitlyProvided) {
        if (-not $ExcludeDirs) { return @() }
        return @($ExcludeDirs | Where-Object { $_ } | ForEach-Object { ($_.Trim('\', '/') -replace '/', '\') })
    }
    if ($Destination) {
        $loc = Get-CloneMetaLocations -Destination $Destination
        if (Test-Path -LiteralPath $loc.CloneJson) {
            $meta = Read-JsonFile -Path $loc.CloneJson
            if ($meta -and $null -ne $meta.excludeDirs) {
                return @($meta.excludeDirs | Where-Object { $_ } | ForEach-Object { ($_.Trim('\', '/') -replace '/', '\') })
            }
        }
    }
    return @($script:DefaultCloneExcludeDirs)
}

function Test-RelativePathExcluded {
    param([string]$RelPath, [string[]]$ExcludedRel)
    if (-not $ExcludedRel -or -not $RelPath) { return $false }
    $normRel = $RelPath.Trim('\', '/') -replace '/', '\'
    foreach ($x in $ExcludedRel) {
        if (-not $x) { continue }
        if ($normRel.Equals($x, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($normRel.StartsWith($x + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# -------------------------------------------------------------- inventory ---

# Single-pass recursive inventory. Never follows reparse points and skips excluded directories
# so callers do not traverse .vs / Saved or walk 540k files twice.
function Get-WorkspaceInventory {
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$ExcludeDirs,
        [switch]$IncludeReparseEntries
    )
    $rootFull = Get-NormalizedPath $Root
    $files = 0L; $bytes = 0L; $dirs = 0L; $links = 0L
    $reparseOut = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $rootFull)) {
        return [pscustomobject]@{
            Files          = 0L
            Directories    = 0L
            ReparsePoints  = 0L
            Bytes          = 0L
            ReparseEntries = $reparseOut
        }
    }

    $excludedRel = @($ExcludeDirs | Where-Object { $_ } | ForEach-Object { ($_.Trim('\', '/') -replace '/', '\') })
    $hasExcludes = ($excludedRel.Count -gt 0)

    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($rootFull)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        try { $items = [System.IO.DirectoryInfo]::new($dir).EnumerateFileSystemInfos() } catch { continue }
        foreach ($e in $items) {
            $isReparse = (($e.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
            $isDir = ($e -is [System.IO.DirectoryInfo])

            if ($isReparse) {
                $rel = $e.FullName.Substring($rootFull.Length).TrimStart('\')
                if ($hasExcludes -and (Test-RelativePathExcluded -RelPath $rel -ExcludedRel $excludedRel)) { continue }
                $links++
                if ($IncludeReparseEntries) {
                    $target = $null
                    try { $target = $e.LinkTarget } catch { $target = $null }
                    $kind = if ($isDir) { 'Junction' } else { 'SymlinkFile' }
                    if (-not $target) {
                        try {
                            $gi = Get-Item -LiteralPath $e.FullName -Force -ErrorAction Stop
                            if ($gi.Target) { $target = ($gi.Target -join ';') }
                            if ($gi.LinkType -eq 'SymbolicLink') { $kind = if ($isDir) { 'SymlinkDir' } else { 'SymlinkFile' } }
                        } catch { }
                    } elseif ($isDir) {
                        try {
                            $gi = Get-Item -LiteralPath $e.FullName -Force -ErrorAction Stop
                            if ($gi.LinkType -eq 'SymbolicLink') { $kind = 'SymlinkDir' }
                        } catch { }
                    }
                    $reparseOut.Add([pscustomobject]@{
                        Path   = $e.FullName
                        Rel    = $rel
                        Kind   = $kind
                        Target = (Strip-NtPathPrefix $target)
                    })
                }
                continue
            }

            if ($isDir) {
                if ($hasExcludes) {
                    $rel = $e.FullName.Substring($rootFull.Length).TrimStart('\')
                    if (Test-RelativePathExcluded -RelPath $rel -ExcludedRel $excludedRel) { continue }
                }
                $dirs++
                $stack.Push($e.FullName)
            } else {
                $files++
                $bytes += $e.Length
            }
        }
    }

    return [pscustomobject]@{
        Files          = $files
        Directories    = $dirs
        ReparsePoints  = $links
        Bytes          = $bytes
        ReparseEntries = $reparseOut
    }
}

# Fast recursive inventory. Does not follow reparse points.
function Get-TreeStats {
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$ExcludeDirs
    )
    $inv = Get-WorkspaceInventory -Root $Root -ExcludeDirs $ExcludeDirs
    return [pscustomobject]@{
        Files         = $inv.Files
        Directories   = $inv.Directories
        ReparsePoints = $inv.ReparsePoints
        Bytes         = $inv.Bytes
    }
}

# Enumerates every reparse point (junction / directory symlink / file symlink).
# Returns objects: Path, Rel, Kind (Junction|SymlinkDir|SymlinkFile), Target
function Get-ReparseEntries {
    param(
        [Parameter(Mandatory)][string]$Root,
        [string[]]$ExcludeDirs
    )
    $inv = Get-WorkspaceInventory -Root $Root -ExcludeDirs $ExcludeDirs -IncludeReparseEntries
    return $inv.ReparseEntries
}

# Rewrites a recorded link target so an in-workspace target follows the clone,
# while out-of-workspace targets stay absolute (shared third-party dependencies).
function Convert-LinkTarget {
    param([string]$Target, [string]$SourceRoot, [string]$CloneRoot)
    if ([string]::IsNullOrWhiteSpace($Target)) { return $Target }
    $t = Strip-NtPathPrefix $Target
    if (-not [System.IO.Path]::IsPathRooted($t)) { return $t }
    $src = Get-NormalizedPath $SourceRoot
    $tf = try { [System.IO.Path]::GetFullPath($t) } catch { $t }
    if ($tf.Equals($src, [StringComparison]::OrdinalIgnoreCase)) { return (Get-NormalizedPath $CloneRoot) }
    if ($tf.StartsWith($src + '\', [StringComparison]::OrdinalIgnoreCase)) {
        return (Join-Path (Get-NormalizedPath $CloneRoot) $tf.Substring($src.Length + 1))
    }
    return $t
}

# ------------------------------------------------------------------ links ---

function New-ReparseLink {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][string]$Kind,
        [ValidateSet('Copy', 'Skip', 'Fail')][string]$SymlinkFallback = 'Copy',
        [bool]$AllowSymlink = $true
    )
    $cleanTarget = Strip-NtPathPrefix $Target
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { [void][System.IO.Directory]::CreateDirectory($parent) }
    switch ($Kind) {
        'Junction' {
            New-Item -ItemType Junction -Path $Path -Target $cleanTarget -ErrorAction Stop | Out-Null
            return 'Junction'
        }
        'SymlinkDir' {
            if ($AllowSymlink) {
                [void][System.IO.Directory]::CreateSymbolicLink($Path, $cleanTarget)
                return 'SymlinkDir'
            }
            # no SeCreateSymbolicLinkPrivilege: a junction has the same effect for a local directory
            New-Item -ItemType Junction -Path $Path -Target $cleanTarget -ErrorAction Stop | Out-Null
            return 'Junction'
        }
        default {
            if ($AllowSymlink) {
                [void][System.IO.File]::CreateSymbolicLink($Path, $cleanTarget)
                return 'SymlinkFile'
            }
            # Decide once, never by throwing per file: exceptions cost ~10x more than the IO.
            $sameVolume = $false
            try {
                $sameVolume = ([System.IO.Path]::GetPathRoot($Path) -ieq [System.IO.Path]::GetPathRoot($cleanTarget))
            } catch { $sameVolume = $false }
            if ($sameVolume -and (Test-Path -LiteralPath $cleanTarget -PathType Leaf)) {
                try {
                    New-Item -ItemType HardLink -Path $Path -Target $cleanTarget -ErrorAction Stop | Out-Null
                    return 'HardLink'
                } catch { }
            }
            switch ($SymlinkFallback) {
                'Copy' {
                    if (-not (Test-Path -LiteralPath $cleanTarget -PathType Leaf)) { throw "link target missing: $cleanTarget" }
                    [System.IO.File]::Copy($cleanTarget, $Path, $true)
                    return 'Copy'
                }
                'Skip' { return 'Skipped' }
                default { throw "cannot create symbolic link (needs admin / Developer Mode): $Path" }
            }
        }
    }
}

# One-shot probe: can this process create symbolic links?
# Probe with a FILE link: PowerShell's New-Item is ambiguous about directory symlinks, which
# used to make this probe fail even in an elevated process and silently force the Copy path.
function Test-SymlinkCapable {
    param([Parameter(Mandatory)][string]$ProbeDirectory)
    $ok = $false
    try {
        [void][System.IO.Directory]::CreateDirectory($ProbeDirectory)
        $target = Join-Path $ProbeDirectory 'symlink-probe-target.txt'
        $link = Join-Path $ProbeDirectory 'symlink-probe-link.txt'
        [System.IO.File]::WriteAllText($target, 'probe')
        if (Test-Path -LiteralPath $link) { [System.IO.File]::Delete($link) }
        [void][System.IO.File]::CreateSymbolicLink($link, $target)
        $ok = Test-Path -LiteralPath $link
        if (Test-Path -LiteralPath $link) { [System.IO.File]::Delete($link) }
        if (Test-Path -LiteralPath $target) { [System.IO.File]::Delete($target) }
    } catch {
        $ok = $false
    } finally {
        try { if (Test-Path -LiteralPath $ProbeDirectory) { [System.IO.Directory]::Delete($ProbeDirectory, $true) } } catch { }
    }
    return $ok
}

# Deletes whatever sits at $Path without ever following a reparse point.
function Remove-EntryNoFollow {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $item = Get-Item -LiteralPath $Path -Force
    if ($item -is [System.IO.DirectoryInfo]) {
        if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            if (($item.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
            }
            [System.IO.Directory]::Delete($item.FullName, $false)
        } else {
            [void](Remove-TreeWithoutFollowingLinks -Root $item.FullName)
        }
    } else {
        if (($item.Attributes -band ([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)) -ne 0) {
            $item.Attributes = [System.IO.FileAttributes]::Normal
        }
        [System.IO.File]::Delete($item.FullName)
    }
}

# Recursive delete that removes links as links and directories bottom-up (non-recursive).
# Never walks into a junction target. Returns counts of removed files, directories, and links.
function Remove-TreeWithoutFollowingLinks {
    param([Parameter(Mandatory)][string]$Root)
    $rootFull = Get-NormalizedPath $Root
    if (-not (Test-Path -LiteralPath $rootFull)) {
        return [pscustomobject]@{ FilesRemoved = 0L; DirectoriesRemoved = 0L; LinksRemoved = 0L }
    }

    $rootItem = Get-Item -LiteralPath $rootFull -Force
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        if ($rootItem -is [System.IO.DirectoryInfo]) {
            if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                $rootItem.Attributes = $rootItem.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
            }
            [System.IO.Directory]::Delete($rootItem.FullName, $false)
        } else {
            if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) { $rootItem.Attributes = [System.IO.FileAttributes]::Normal }
            [System.IO.File]::Delete($rootItem.FullName)
        }
        return [pscustomobject]@{ FilesRemoved = 0L; DirectoriesRemoved = 0L; LinksRemoved = 1L }
    }

    $filesRemoved = 0L; $dirsRemoved = 0L; $linksRemoved = 0L
    $stack = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
    $postOrderDirs = [System.Collections.Generic.Stack[System.IO.DirectoryInfo]]::new()
    $stack.Push([System.IO.DirectoryInfo]::new($rootFull))

    while ($stack.Count -gt 0) {
        $dirInfo = $stack.Pop()
        $postOrderDirs.Push($dirInfo)
        try { $items = $dirInfo.EnumerateFileSystemInfos() } catch { continue }
        foreach ($e in $items) {
            $isLink = (($e.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
            if ($isLink) {
                if ($e -is [System.IO.DirectoryInfo]) {
                    if (($e.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                        $e.Attributes = $e.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                    }
                    [System.IO.Directory]::Delete($e.FullName, $false)
                } else {
                    if (($e.Attributes -band ([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)) -ne 0) {
                        $e.Attributes = [System.IO.FileAttributes]::Normal
                    }
                    [System.IO.File]::Delete($e.FullName)
                }
                $linksRemoved++
                continue
            }
            if ($e -is [System.IO.DirectoryInfo]) {
                $stack.Push($e)
            } else {
                if (($e.Attributes -band ([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)) -ne 0) {
                    $e.Attributes = [System.IO.FileAttributes]::Normal
                }
                [System.IO.File]::Delete($e.FullName)
                $filesRemoved++
            }
        }
    }

    # Delete directories bottom-up without recursive flag so no surviving child or link is ever followed.
    while ($postOrderDirs.Count -gt 0) {
        $d = $postOrderDirs.Pop()
        try {
            if (($d.Attributes -band ([System.IO.FileAttributes]::ReadOnly -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System)) -ne 0) {
                $d.Attributes = [System.IO.FileAttributes]::Directory
            }
        } catch { }
        [System.IO.Directory]::Delete($d.FullName, $false)
        $dirsRemoved++
    }

    return [pscustomobject]@{
        FilesRemoved       = $filesRemoved
        DirectoriesRemoved = $dirsRemoved
        LinksRemoved       = $linksRemoved
    }
}

# ------------------------------------------------------------------- copy ---

function Invoke-RobocopyTree {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [string[]]$ExcludeDirs,
        [string[]]$ExcludeFiles,
        [string]$LogPath,
        [int]$Threads = 32,
        [switch]$VerboseFileLog
    )
    # By default pass /NFL /NDL so 32 worker threads do not serialize on a global log lock
    # writing 500k+ file lines. Errors, retries, and the final summary table are still logged.
    $rcArgs = @($Source, $Destination, '/E', '/COPY:DAT', '/DCOPY:T', "/MT:$Threads", '/R:1', '/W:1', '/XJ', '/NP', '/NJH')
    if (-not $VerboseFileLog) { $rcArgs += @('/NFL', '/NDL') }
    if ($ExcludeDirs -and $ExcludeDirs.Count -gt 0) { $rcArgs += '/XD'; $rcArgs += $ExcludeDirs }
    if ($ExcludeFiles -and $ExcludeFiles.Count -gt 0) { $rcArgs += '/XF'; $rcArgs += $ExcludeFiles }
    if ($LogPath) { $rcArgs += "/LOG:$LogPath" }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $outNull = [System.IO.Path]::GetTempFileName()
    try {
        $p = Start-Process -FilePath 'robocopy.exe' -ArgumentList $rcArgs -NoNewWindow -PassThru -RedirectStandardOutput $outNull
        while (-not $p.WaitForExit(15000)) {
            Write-Info ("... robocopy running ({0:N0}s elapsed)" -f $sw.Elapsed.TotalSeconds)
        }
        $p.WaitForExit()
        $code = $p.ExitCode
    } finally {
        $sw.Stop()
        if (Test-Path -LiteralPath $outNull) { Remove-Item -LiteralPath $outNull -Force -ErrorAction SilentlyContinue }
    }
    # robocopy exit codes 0..7 are success variants, 8+ are failures
    return [pscustomobject]@{ ExitCode = $code; Success = ($code -lt 8); DurationSeconds = $sw.Elapsed.TotalSeconds }
}

# ------------------------------------------------------------------- misc ---

function Test-IsElevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-CowCloneConfigPath {
    return (Join-Path $env:LOCALAPPDATA 'ai-parallel-workspace\config.json')
}

function Get-CowCloneConfig {
    $p = Get-CowCloneConfigPath
    if (-not (Test-Path -LiteralPath $p)) { return [pscustomobject]@{} }
    try { return (Get-Content -LiteralPath $p -Raw -Encoding utf8 | ConvertFrom-Json) } catch { return [pscustomobject]@{} }
}

function Save-CowCloneConfig {
    param([Parameter(Mandatory)]$Config)
    $p = Get-CowCloneConfigPath
    $dir = Split-Path -Parent $p
    if (-not (Test-Path -LiteralPath $dir)) { [void][System.IO.Directory]::CreateDirectory($dir) }
    [System.IO.File]::WriteAllText($p, ($Config | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
    return $p
}

# Prints the explanation the skill must show before asking where shared UE dependencies live.
function Write-DepsRootExplanation {
    Write-Host ''
    Write-Host '共享依赖目录（shared dependency folder）' -ForegroundColor Cyan
    Write-Host '  UE 的 Setup 依赖（约 60 GB）只需要在这个目录里存一份，所有工作区和克隆都链接过来，'
    Write-Host '  磁盘占用随之减半、克隆才可能是"零成本"。这个目录是机器本地的缓存，不进 p4。'
    Write-Host ''
    Write-Host '  存放位置会影响是否需要管理员权限：'
    Write-Host '    A. 与工作区/克隆同一个卷（例如 <工作区盘>:\ue_deps）'
    Write-Host '       目录用 junction、文件用硬链接 -> 不需要提权，零额外空间   [推荐]'
    Write-Host '    B. 其他卷（例如已有的 <其他盘>:\ue_deps）'
    Write-Host '       文件只能建符号链接 -> 每次都要弹 UAC，同样零额外空间'
    Write-Host '    C. 你自己指定的任意路径（任意盘符，不要带引擎版本号子目录）'
    Write-Host ''
}

function Test-P4ConfigEnabled {
    if (-not [string]::IsNullOrWhiteSpace($env:P4CONFIG)) {
        return [pscustomobject]@{ Enabled = $true; Value = $env:P4CONFIG; Source = 'env' }
    }
    try {
        $lines = & p4 set P4CONFIG 2>&1
        foreach ($l in $lines) {
            if ($l -match '^P4CONFIG=([^\s(]+)') {
                return [pscustomobject]@{ Enabled = $true; Value = $Matches[1].Trim(); Source = 'p4 set' }
            }
        }
    } catch { }
    return [pscustomobject]@{ Enabled = $false; Value = $null; Source = $null }
}

function Resolve-P4WorkspaceInfo {
    param([Parameter(Mandatory)][string]$WorkspaceRoot)
    $wsFull = Get-NormalizedPath $WorkspaceRoot
    $cfgClient = $null; $cfgUser = $null; $cfgPort = $null
    $cfgPath = Join-Path $wsFull '.p4config'
    if (Test-Path -LiteralPath $cfgPath) {
        foreach ($l in (Get-Content -LiteralPath $cfgPath -ErrorAction SilentlyContinue)) {
            if ($l -match '^\s*P4CLIENT\s*=\s*(.+)$') { $cfgClient = $Matches[1].Trim() }
            elseif ($l -match '^\s*P4USER\s*=\s*(.+)$') { $cfgUser = $Matches[1].Trim() }
            elseif ($l -match '^\s*P4PORT\s*=\s*(.+)$') { $cfgPort = $Matches[1].Trim() }
        }
    }

    $infoArgs = @('-d', $wsFull)
    if ($cfgClient) { $infoArgs += @('-c', $cfgClient) }
    $infoArgs += 'info'
    $infoLines = @(& p4 @infoArgs 2>&1)

    $client = $null; $user = $null; $root = $null; $stream = $null; $hostName = $null; $unknown = $false
    foreach ($line in $infoLines) {
        if ($line -match '^Client name:\s*(.+)$')   { $client = $Matches[1].Trim() }
        elseif ($line -match '^User name:\s*(.+)$')     { $user = $Matches[1].Trim() }
        elseif ($line -match '^Client root:\s*(.+)$')   { $root = $Matches[1].Trim() }
        elseif ($line -match '^Client stream:\s*(.+)$') { $stream = $Matches[1].Trim() }
        elseif ($line -match '^Client host:\s*(.+)$')   { $hostName = $Matches[1].Trim() }
        elseif ($line -match '^Client unknown\.')       { $unknown = $true }
    }
    if ($cfgClient -and -not $client) { $client = $cfgClient }
    if ($cfgUser -and -not $user) { $user = $cfgUser }

    return [pscustomobject]@{
        WorkspaceRoot = $wsFull
        Client        = if ($unknown -and -not $cfgClient) { $null } else { $client }
        ConfigClient  = $cfgClient
        User          = $user
        Port          = $cfgPort
        Root          = $root
        Stream        = $stream
        Host          = $hostName
        ClientUnknown = $unknown
        RawLines      = $infoLines
    }
}

# Runs p4 without pulling its stdout through the PowerShell pipeline.
# 400k+ output lines through a pipeline dominate the runtime; Start-Process
# redirects straight to a file instead.
function Invoke-P4Quiet {
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [string]$WorkingDirectory,
        [string]$LogFile
    )
    if (-not $LogFile) { $LogFile = [System.IO.Path]::GetTempFileName() }
    $errFile = "$LogFile.err"
    $spArgs = @{
        FilePath               = 'p4'
        ArgumentList           = $Arguments
        NoNewWindow            = $true
        PassThru               = $true
        RedirectStandardOutput = $LogFile
        RedirectStandardError  = $errFile
    }
    if ($WorkingDirectory -and (Test-Path -LiteralPath $WorkingDirectory)) {
        $spArgs.WorkingDirectory = $WorkingDirectory
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $p = Start-Process @spArgs
        while (-not $p.WaitForExit(15000)) {
            Write-Info ("... p4 running ({0:N0}s elapsed)" -f $sw.Elapsed.TotalSeconds)
        }
        $p.WaitForExit()
    } finally {
        $sw.Stop()
    }
    return [pscustomobject]@{ ExitCode = $p.ExitCode; LogFile = $LogFile; ErrorFile = $errFile; DurationSeconds = $sw.Elapsed.TotalSeconds }
}

# Runs a block of PowerShell and returns the exit code without throwing.
function Invoke-P4Captured {
    param([Parameter(Mandatory)][string]$CommandLine)
    $out = cmd /c $CommandLine 2>&1
    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $out }
}

function Write-JsonFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Object)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = $Object | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($Path, $json, [System.Text.UTF8Encoding]::new($false))
}

function Read-JsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding utf8 | ConvertFrom-Json) } catch { return $null }
}

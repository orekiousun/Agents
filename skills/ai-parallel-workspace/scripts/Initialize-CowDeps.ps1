#Requires -Version 7.0
<#
.SYNOPSIS
    Makes the shared UE dependency folder usable for a workspace (and remembers where it is).

.DESCRIPTION
    1. inspects the workspace with Test-CowDeps.ps1 (real / linked / dangling / missing)
    2. resolves the shared dependency root: -DepsRoot, else %LOCALAPPDATA%\ai-parallel-workspace\config.json,
       else it asks the user and stores the answer
    3. when the workspace still holds its own copy of the dependencies, runs
       ue_setup_helper.py --op create [--move-op] followed by --op link to centralise them
       and wire the links back into the workspace
    4. re-checks and reports

    The shared folder holds one copy of the ~60 GB UE Setup dependencies; every workspace and
    every clone links to it instead of keeping its own copy. Put it on the same volume as the
    workspaces when possible: the helper then uses junctions and hard links, which need no
    elevation at all. A folder on another volume forces symbolic links, which need UAC.

.PARAMETER Workspace
    Workspace root (containing UnrealEngine) or the UnrealEngine folder itself.

.PARAMETER DepsRoot
    Shared dependency root, e.g. <workspace-drive>:\ue_deps. Omit to use the stored value or be asked.

.PARAMETER Origin
    Source workspace root when converting a PartialShared clone's materialised copies back
    into symbolic links.

.PARAMETER Reconfigure
    Ignore the stored value and ask again.

.PARAMETER CopyInsteadOfMove
    Use "--op create" without --move-op (copies instead of moving; slower, needs twice the space).

.PARAMETER NoElevate
    Never raise a UAC prompt; fail instead when elevation would be required.

.EXAMPLE
    .\Initialize-CowDeps.ps1 -Workspace X:\p4\MyProject -DepsRoot X:\ue_deps

.EXAMPLE
    .\Initialize-CowDeps.ps1 -Workspace X:\ai-parallel-ws\MyProject-01 -Origin X:\p4\MyProject -Approved
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Workspace,
    [string]$DepsRoot,
    [string]$Origin,
    [switch]$Reconfigure,
    [switch]$NoElevate,
    [switch]$Approved,
    [switch]$CopyInsteadOfMove,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

function Resolve-CowDepsRoot {
    param([string]$Provided, [switch]$Reconfigure)

    $cfg = Get-CowCloneConfig
    if ($Provided) {
        $merged = [ordered]@{}
        foreach ($p in $cfg.PSObject.Properties) { $merged[$p.Name] = $p.Value }
        $merged['depsRoot'] = (Get-NormalizedPath $Provided)
        $merged['updatedAt'] = (Get-Date).ToString('s')
        $saved = Save-CowCloneConfig -Config ([pscustomobject]$merged)
        Write-Info "deps root : $($merged['depsRoot'])  (saved to $saved)"
        return $merged['depsRoot']
    }
    if (-not $Reconfigure -and $cfg.depsRoot) {
        Write-Info "deps root : $($cfg.depsRoot)  (from $(Get-CowCloneConfigPath))"
        return $cfg.depsRoot
    }

    Write-DepsRootExplanation
    $answer = $null
    try { $answer = Read-Host '请输入共享依赖目录（例如 <工作区盘>:\ue_deps）' } catch { $answer = $null }
    if ([string]::IsNullOrWhiteSpace($answer)) {
        throw @'
没有共享依赖目录就继续不下去。请先向用户说明用途并让他选一个路径，然后带 -DepsRoot 重新运行：

  .\Initialize-CowDeps.ps1 -Workspace <workspace> -DepsRoot <path>

用途说明：UE 的 Setup 依赖约 60 GB，只在这个目录里存一份，所有工作区/克隆都链接过来，
磁盘占用随之减少、克隆才能接近零成本。放在与工作区同一个卷可以用 junction/硬链接（免提权），
放在其他卷只能用符号链接（每次需要 UAC）。
'@
    }
    return (Resolve-CowDepsRoot -Provided $answer.Trim())
}

Write-Host ''
Write-Host 'ai-parallel-workspace :: shared dependencies' -ForegroundColor White

$stats = & (Join-Path $PSScriptRoot 'Test-CowDeps.ps1') -Workspace $Workspace -Sample 500 -PassThru

Write-Section 'Decision'
if ($stats.State -eq 'Ready') {
    Write-Ok 'dependencies are shared and reachable - nothing to do'
    $currentRoots = @($stats.Roots)
    if ($currentRoots.Count -gt 0) { Write-Info ("current root(s): " + ($currentRoots -join '; ')) }
    if ($DepsRoot) {
        $want = Get-NormalizedPath $DepsRoot
        $matchesWant = $false
        foreach ($cr in $currentRoots) {
            if (Test-PathUnderRoot -Child $cr -Root $want) { $matchesWant = $true; break }
        }
        if ($currentRoots.Count -gt 0 -and -not $matchesWant) {
            Write-WarnLine "workspace is already linked to $($currentRoots -join '; '), not to $want"
            Write-Info 'switching needs a clear + re-link; run:'
            Write-Info "  Invoke-ProjectLinkHelper.ps1 -Root <ws>\UnrealEngine -DepsRoot $want -Op clear"
            Write-Info "  Invoke-ProjectLinkHelper.ps1 -Root <ws>\UnrealEngine -DepsRoot $want -Op link"
        }
    }
    if ($PassThru) { return ([pscustomobject]@{ State = 'Ready'; DepsRoot = ($currentRoots -join ';'); Changed = $false }) }
    exit 0
}

if ($stats.State -eq 'Dangling') {
    Write-Fail 'dependencies are links, but the shared root they point at is missing'
    Write-Info 'the bytes no longer exist on this machine. Recover by either:'
    Write-Info '  * running Setup.bat in the workspace (re-downloads the deps), then re-run this script'
    Write-Info '  * copying the dependency folder from a machine with the same engine version'
    if ($PassThru) { return ([pscustomobject]@{ State = 'Dangling'; DepsRoot = $null; Changed = $false }) }
    exit 1
}

if ($stats.State -eq 'NotInstalled') {
    Write-Fail 'no dependency files at all - run Setup.bat in the workspace first'
    Write-Info 'after Setup.bat completes, re-run this script to centralise them'
    if ($PassThru) { return ([pscustomobject]@{ State = 'NotInstalled'; DepsRoot = $null; Changed = $false }) }
    exit 1
}

# ---------------------------------------------------------------- PartialShared
# A clone created without symlink privilege holds copies of file-level dependency links while the
# directory junctions still resolve through the shared root. The fix is to re-create those links,
# NOT to create a new dependency tree (which would duplicate the existing one).
if ($stats.State -eq 'PartialShared') {
    Write-Info "state: PartialShared - $($stats.Real) of $($stats.Checked) sampled files are local copies"
    Write-Info 'these are dependency links that were materialised as copies (no symlink privilege at clone time)'
    Write-Info 'harmless, but they cost ~6.5 GB disk; converting them back into links needs one elevated pass'
    $cloneRoot = if ((Split-Path -Leaf $stats.Workspace) -eq 'UnrealEngine') { Split-Path -Parent $stats.Workspace } else { $stats.Workspace }
    if (-not $Origin) {
        $loc = Get-CloneMetaLocations -Destination $cloneRoot
        if (Test-Path -LiteralPath $loc.CloneJson) {
            $meta = Read-JsonFile -Path $loc.CloneJson
            if ($meta -and $meta.source) {
                $Origin = [string]$meta.source
                Write-Info "origin resolved from clone metadata: $Origin"
            }
        }
    }
    if (-not $Origin) {
        Write-Info 'pass -Origin <source workspace> to convert them now, e.g.'
        Write-Info "  Initialize-CowDeps.ps1 -Workspace $Workspace -Origin <source workspace> -Approved"
        if ($PassThru) { return ([pscustomobject]@{ State = 'PartialShared'; DepsRoot = $null; Changed = $false }) }
        exit 3
    }
    $originRoot = Get-NormalizedPath $Origin
    if ((Split-Path -Leaf $originRoot) -eq 'UnrealEngine') { $originRoot = Split-Path -Parent $originRoot }
    $restoreArgs = @{ Source = $originRoot; Destination = $cloneRoot; PassThru = $true }
    if (-not $NoElevate) { $restoreArgs.Elevate = $true; if ($Approved) { $restoreArgs.Approved = $true } }
    $r = & (Join-Path $PSScriptRoot 'Restore-WorkspaceLinks.ps1') @restoreArgs
    if ($r.NotApproved) {
        Write-Fail 'elevation not approved - ask the user first, then re-run with -Approved'
        if ($PassThru) { return ([pscustomobject]@{ State = 'PartialShared'; DepsRoot = $null; Changed = $false; NotApproved = $true }) }
        exit 1224
    }
    if ($r.Cancelled) {
        Write-Fail 'UAC was cancelled - nothing changed'
        if ($PassThru) { return ([pscustomobject]@{ State = 'PartialShared'; DepsRoot = $null; Changed = $false; Cancelled = $true }) }
        exit 1223
    }
    $after = & (Join-Path $PSScriptRoot 'Test-CowDeps.ps1') -Workspace $Workspace -Sample 500 -PassThru
    if ($after.State -eq 'Ready') { Write-Ok 'dependencies are now fully shared' }
    else { Write-WarnLine "post-check state is $($after.State) (restored=$($r.Restored) kept=$($r.Kept) failed=$($r.Failed))" }
    if ($PassThru) { return ([pscustomobject]@{ State = $after.State; DepsRoot = (@($after.Roots) -join ';'); Changed = $true; Restored = $r.Restored; Kept = $r.Kept }) }
    if ($after.State -eq 'Ready') { exit 0 } else { exit 2 }
}

# ---------------------------------------------------------------- LocalOnly / Partial
Write-Info "state: $($stats.State) - the workspace keeps its own copy of the dependencies"
$ueRoot = $stats.Workspace
$depsPath = Resolve-CowDepsRoot -Provided $DepsRoot -Reconfigure:$Reconfigure

$vol = Get-VolumeInfo $depsPath
Write-Info ("target   : {0}  ({1:N1} GB free)" -f $depsPath, ($vol.FreeBytes / 1GB))
$sameVolume = ([System.IO.Path]::GetPathRoot($ueRoot) -ieq [System.IO.Path]::GetPathRoot($depsPath))
if ((-not $sameVolume -or $CopyInsteadOfMove) -and $vol.FreeBytes -lt (70GB)) {
    Write-WarnLine ("less than 70 GB free on {0}:, the dependency tree needs roughly 60 GB" -f $vol.DriveLetter)
}
Write-Info ("mode     : {0}" -f $(if ($CopyInsteadOfMove) { 'copy + link' } else { 'move + link (instant when source and target share a volume)' }))

if ($NoElevate -and -not $sameVolume -and -not (Test-IsElevated)) {
    Write-Fail 'cross-volume dependency links need elevation; re-run without -NoElevate or use a same-volume -DepsRoot'
    if ($PassThru) { return ([pscustomobject]@{ State = $stats.State; DepsRoot = $depsPath; Changed = $false }) }
    exit 1
}

# Always run create_and_link so moved files are immediately linked back into UnrealEngine.
$helper = @{
    Root     = $ueRoot
    DepsRoot = $depsPath
    Op       = 'create_and_link'
    PassThru = $true
}
if (-not $CopyInsteadOfMove) { $helper.MoveOp = $true }
if ($NoElevate) { $helper.NoElevate = $true }
if ($Approved) { $helper.Approved = $true }

$r = & (Join-Path $PSScriptRoot 'Invoke-ProjectLinkHelper.ps1') @helper
if ($r.ExitCode -eq 1224) {
    Write-Fail 'elevation not approved - ask the user first, then re-run with -Approved'
    if ($PassThru) { return ([pscustomobject]@{ State = $stats.State; DepsRoot = $depsPath; Changed = $false; NotApproved = $true }) }
    exit 1224
}
if ($r.Cancelled) {
    Write-Fail 'UAC was cancelled - dependencies were left untouched'
    if ($PassThru) { return ([pscustomobject]@{ State = $stats.State; DepsRoot = $depsPath; Changed = $false; Cancelled = $true }) }
    exit 1223
}
if ($r.ExitCode -ne 0) {
    Write-Fail "ue_setup_helper (create_and_link) failed (exit $($r.ExitCode)); log: $($r.LogPath)"
    if ($PassThru) { return ([pscustomobject]@{ State = $stats.State; DepsRoot = $depsPath; Changed = $false; ExitCode = $r.ExitCode }) }
    exit $r.ExitCode
}

Write-Section 'Verify'
$after = & (Join-Path $PSScriptRoot 'Test-CowDeps.ps1') -Workspace $Workspace -Sample 500 -PassThru
if ($after.State -eq 'Ready') {
    Write-Ok 'dependencies are now shared and reachable'
} else {
    Write-WarnLine "post-check state is $($after.State); inspect the helper log: $($r.LogPath)"
}
if ($PassThru) { return ([pscustomobject]@{ State = $after.State; DepsRoot = $depsPath; Changed = $true; HelperExit = $r.ExitCode }) }
if ($after.State -eq 'Ready') { exit 0 } else { exit 2 }

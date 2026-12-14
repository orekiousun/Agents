#Requires -Version 7.0
<#
.SYNOPSIS
    Lists existing copy-on-write workspace clones and any orphaned *_cow Perforce clients.

.DESCRIPTION
    Discovers clones from both:
      1. local pool directories (<ReFS drive>:\ai-parallel-ws and any custom -PoolPath)
      2. Perforce clients owned by the current user on this host (*_cow / "CoW clone of ...")

    Reports each clone's root path, source workspace, p4 client, stream, opened-file count,
    link mode summary, and health status (Ready / CopyDegraded / OrphanedClient / MissingClient).

.PARAMETER PoolPath
    Optional pool directory to scan (in addition to <Drive>:\ai-parallel-ws on ReFS drives).

.PARAMETER Source
    Optional source workspace root used to resolve p4 connection settings (.p4config).

.PARAMETER PassThru
    Return clone objects to the pipeline.

.EXAMPLE
    .\Get-WorkspaceClones.ps1

.EXAMPLE
    .\Get-WorkspaceClones.ps1 -PoolPath X:\CoW\ws
#>
[CmdletBinding()]
param(
    [string]$PoolPath,
    [string]$Source,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

Write-Host ''
Write-Host 'ai-parallel-workspace :: list clones' -ForegroundColor White

$byRoot = @{}
function Get-OrCreateEntry {
    param([string]$RootPath)
    $norm = Get-NormalizedPath $RootPath
    $key = $norm.ToLowerInvariant()
    if (-not $byRoot.ContainsKey($key)) {
        $byRoot[$key] = [ordered]@{
            Destination   = $norm
            Name          = Split-Path -Leaf $norm
            Source        = $null
            P4Client      = $null
            Stream        = $null
            CreatedAt     = $null
            RootExists    = (Test-Path -LiteralPath $norm -PathType Container)
            ClientExists  = $false
            OpenedCount   = 0
            CopyLinks     = 0
            MetaOk        = $null
            Status        = 'Unknown'
        }
    }
    return $byRoot[$key]
}

# 1. Scan local pool directories on all ReFS volumes + optional -PoolPath
$poolDirs = [System.Collections.Generic.List[string]]::new()
if ($PoolPath -and (Test-Path -LiteralPath $PoolPath)) {
    $poolDirs.Add((Get-NormalizedPath $PoolPath))
}
foreach ($v in (Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.FileSystemType -eq 'ReFS' -and $_.DriveLetter })) {
    $stdPool = "$($v.DriveLetter):\ai-parallel-ws"
    if ((Test-Path -LiteralPath $stdPool) -and -not $poolDirs.Contains($stdPool)) {
        $poolDirs.Add($stdPool)
    }
}

foreach ($pool in $poolDirs) {
    foreach ($sub in (Get-ChildItem -LiteralPath $pool -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($sub.Name -in @('_meta', '_cowmeta') -or $sub.Name.StartsWith('.')) { continue }
        [void](Get-OrCreateEntry -RootPath $sub.FullName)
    }
    foreach ($mName in @('_meta', '_cowmeta')) {
        $mDir = Join-Path $pool $mName
        if (-not (Test-Path -LiteralPath $mDir)) { continue }
        foreach ($cf in (Get-ChildItem -LiteralPath $mDir -Filter '*.clone.json' -File -ErrorAction SilentlyContinue)) {
            $m = Read-JsonFile -Path $cf.FullName
            if ($m -and $m.destination) {
                $entry = Get-OrCreateEntry -RootPath ([string]$m.destination)
                if ($m.source)    { $entry.Source = [string]$m.source }
                if ($m.p4Client)  { $entry.P4Client = [string]$m.p4Client }
                if ($m.p4Stream)  { $entry.Stream = [string]$m.p4Stream }
                if ($m.startedAt) { $entry.CreatedAt = [string]$m.startedAt }
                if ($null -ne $m.ok) { $entry.MetaOk = [bool]$m.ok }
                if ($m.linkModes -and $m.linkModes.Copy) { $entry.CopyLinks = [int]$m.linkModes.Copy }
            }
        }
    }
}

# 2. Query Perforce for *_cow clients on this host
$p4 = Get-Command p4 -ErrorAction SilentlyContinue
$p4BaseArgs = @()
if ($Source -and (Test-Path -LiteralPath $Source)) {
    $p4BaseArgs += @('-d', (Get-NormalizedPath $Source))
}
$serverClients = @{}
if ($p4) {
    $hostTag = [System.Net.Dns]::GetHostName()
    $user = $null
    foreach ($l in (& p4 @p4BaseArgs info 2>&1)) {
        if ($l -match '^User name:\s*(.+)$') { $user = $Matches[1].Trim(); break }
    }
    $clientArgs = @($p4BaseArgs) + @('clients')
    if ($user) { $clientArgs += @('-u', $user) }
    foreach ($line in (& p4 @clientArgs 2>&1)) {
        # Format: Client <name> <date> root <root> '<desc>'
        if ($line -match "^Client\s+(\S+)\s+(\S+)\s+root\s+(.+?)\s+'(.*)'\s*$") {
            $cName = $Matches[1]
            $cDate = $Matches[2]
            $cRoot = $Matches[3].Trim()
            $cDesc = $Matches[4].Trim()
            $serverClients[$cName] = [pscustomobject]@{ Name = $cName; Date = $cDate; Root = $cRoot; Description = $cDesc }

            $isThisHost = ($cName -match [regex]::Escape($hostTag))
            $isCow = ($cName -match '_cow$') -or ($cDesc -match 'CoW clone of ')
            if ($isCow -and ($isThisHost -or (Test-Path -LiteralPath $cRoot))) {
                $entry = Get-OrCreateEntry -RootPath $cRoot
                if (-not $entry.P4Client)  { $entry.P4Client = $cName }
                if (-not $entry.CreatedAt) { $entry.CreatedAt = $cDate }
                $entry.ClientExists = $true
            }
        }
    }
}

# 3. Enrich each discovered entry from local .p4config / _meta and p4 opened
$results = [System.Collections.Generic.List[object]]::new()
foreach ($key in ($byRoot.Keys | Sort-Object)) {
    $e = $byRoot[$key]
    $dst = $e.Destination
    $loc = Get-CloneMetaLocations -Destination $dst
    if ((Test-Path -LiteralPath $loc.CloneJson) -and -not $e.Source) {
        $m = Read-JsonFile -Path $loc.CloneJson
        if ($m) {
            if ($m.source)    { $e.Source = [string]$m.source }
            if ($m.p4Client -and -not $e.P4Client) { $e.P4Client = [string]$m.p4Client }
            if ($m.p4Stream)  { $e.Stream = [string]$m.p4Stream }
            if ($m.startedAt) { $e.CreatedAt = [string]$m.startedAt }
            if ($null -ne $m.ok) { $e.MetaOk = [bool]$m.ok }
            if ($m.linkModes -and $m.linkModes.Copy) { $e.CopyLinks = [int]$m.linkModes.Copy }
        }
    }
    if ((Test-Path -LiteralPath $loc.LinksJson) -and (Test-Path -LiteralPath (Join-Path $loc.ActiveMetaDir "$($loc.BaseName).links.result.json"))) {
        $lr = Read-JsonFile -Path (Join-Path $loc.ActiveMetaDir "$($loc.BaseName).links.result.json")
        if ($lr -and $lr.Modes -and $lr.Modes.SymlinkFile -gt 0 -and -not $lr.Modes.Copy) {
            $e.CopyLinks = 0
        }
    }
    $cfgPath = Join-Path $dst '.p4config'
    if (-not $e.P4Client -and (Test-Path -LiteralPath $cfgPath)) {
        foreach ($l in (Get-Content -LiteralPath $cfgPath -ErrorAction SilentlyContinue)) {
            if ($l -match '^\s*P4CLIENT\s*=\s*(.+)$') { $e.P4Client = $Matches[1].Trim() }
        }
    }
    if ($e.P4Client -and $serverClients.ContainsKey($e.P4Client)) {
        $e.ClientExists = $true
    } elseif ($e.P4Client -and $p4) {
        $wArgs = if ($e.RootExists) { @('-d', $dst) } else { $p4BaseArgs }
        $chk = @(& p4 @wArgs clients -e $e.P4Client 2>&1 | Where-Object { $_ -match "\s$([regex]::Escape($e.P4Client))\s" })
        if ($chk.Count -gt 0) { $e.ClientExists = $true }
    }
    if ($e.ClientExists -and $p4) {
        $wArgs = if ($e.RootExists) { @('-d', $dst) } else { $p4BaseArgs }
        $opened = @(& p4 @wArgs -c $e.P4Client opened 2>&1 | Where-Object { $_ -match '^//' })
        $e.OpenedCount = $opened.Count
    }

    $e.Status = if (-not $e.RootExists -and $e.ClientExists) { 'OrphanedClient' }
                elseif ($e.RootExists -and -not $e.ClientExists) { 'MissingClient' }
                elseif ($e.MetaOk -eq $false) { 'FailedOrWarn' }
                elseif ($e.CopyLinks -gt 0) { 'Ready (CopyFallback)' }
                else { 'Ready' }

    $results.Add([pscustomobject]$e)
}

if ($results.Count -eq 0) {
    Write-Info 'no CoW workspace clones or *_cow p4 clients found on this host.'
} else {
    Write-Section "Discovered Clones ($($results.Count))"
    foreach ($r in $results) {
        $color = switch -Wildcard ($r.Status) {
            'Ready*'         { 'Green' }
            'OrphanedClient' { 'Yellow' }
            default          { 'Red' }
        }
        Write-Host ("  [{0}] {1}" -f $r.Status, $r.Destination) -ForegroundColor $color
        Write-Info ("client : {0}  (exists={1}, opened={2})" -f $(if ($r.P4Client) { $r.P4Client } else { '<none>' }), $r.ClientExists, $r.OpenedCount)
        if ($r.Source)    { Write-Info ("source : {0}  stream={1}" -f $r.Source, $r.Stream) }
        if ($r.CreatedAt) { Write-Info ("created: {0}" -f $r.CreatedAt) }
    }
}

if ($PassThru) { return $results }
exit 0

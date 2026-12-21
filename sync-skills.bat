@echo off
chcp 65001 >nul
set "SKILL_SYNC_SCRIPT=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c = Get-Content -LiteralPath $env:SKILL_SYNC_SCRIPT -Raw -Encoding UTF8; $c = $c.Substring($c.LastIndexOf('#__PS_START__')); & ([scriptblock]::Create($c)) %*"
set "EXIT_CODE=%ERRORLEVEL%"
echo.
pause
exit /b %EXIT_CODE%

#__PS_START__
[CmdletBinding()]
param([string[]]$Harnesses, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
$userRoot = [Environment]::GetFolderPath('UserProfile')
if (-not $userRoot) { throw '无法获取当前用户目录。' }
$centralRoot = Join-Path (Split-Path -Parent $env:SKILL_SYNC_SCRIPT) 'skills'
$allowed = @('.agents', '.claude', '.codex', '.pi')

if ($Harnesses) {
    $selected = @(($Harnesses -join ',' -split ',') | ForEach-Object {
        $name = $_.Trim()
        if ($name -and -not $name.StartsWith('.')) { $name = ".$name" }
        if ($name -and $name -notin $allowed) { throw "不支持的工具目录: $name" }
        if ($name) { $name }
    } | Select-Object -Unique)
} else {
    $checked = @{}
    for ($i = 0; $i -lt $allowed.Count; $i++) {
        $checked[$i] = Test-Path -LiteralPath (Join-Path $userRoot $allowed[$i]) -PathType Container
    }
    $cursor = 0
    do {
        Clear-Host
        Write-Host ''
        $title = if ($DryRun) { '选择要同步的工具（预览模式）' } else { '选择要同步的工具' }
        Write-Host "  $title" -ForegroundColor Cyan
        Write-Host '  (↑/↓ 移动，空格 勾选/取消，Enter 确认，Esc 退出)' -ForegroundColor DarkGray
        Write-Host ''
        for ($i = 0; $i -lt $allowed.Count; $i++) {
            $prefix = if ($i -eq $cursor) { ' >' } else { '  ' }
            $check = if ($checked[$i]) { '[x]' } else { '[ ]' }
            $state = if (Test-Path -LiteralPath (Join-Path $userRoot $allowed[$i]) -PathType Container) { '已存在' } else { '不存在，选择后创建' }
            $color = if ($i -eq $cursor) { 'White' } else { 'Gray' }
            Write-Host "$prefix $check $($allowed[$i])  ($state)" -ForegroundColor $color
        }
        Write-Host ''
        $key = [Console]::ReadKey($true)
        if ($key.Key -eq 'UpArrow') { $cursor = [Math]::Max(0, $cursor - 1) }
        elseif ($key.Key -eq 'DownArrow') { $cursor = [Math]::Min($allowed.Count - 1, $cursor + 1) }
        elseif ($key.Key -eq 'Spacebar') { $checked[$cursor] = -not $checked[$cursor] }
        elseif ($key.Key -eq 'Escape') { Write-Host '已取消。'; exit 0 }
        elseif ($key.Key -eq 'Enter') {
            $selected = @(for ($i = 0; $i -lt $allowed.Count; $i++) { if ($checked[$i]) { $allowed[$i] } })
            if ($selected.Count -gt 0) { break }
            Write-Host '  请至少选择一个工具。' -ForegroundColor Yellow
            Start-Sleep -Seconds 1
        }
    } while ($true)
}

function Is-Link($item) { return [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) }
function Same-Target($item, $target) {
    if (-not (Is-Link $item)) { return $false }
    $expected = (Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue).FullName
    if (-not $expected) { return $false }
    foreach ($t in @($item.Target)) {
        $resolved = (Get-Item -LiteralPath $t -Force -ErrorAction SilentlyContinue).FullName
        if ($resolved -and $resolved -eq $expected) { return $true }
    }
    return $false
}
function Remove-ExistingItem($item) {
    if ($DryRun) { Write-Host "[预览] 移除 $($item.FullName)"; return }
    if (Is-Link $item) {
        if ($item -is [System.IO.DirectoryInfo]) { [System.IO.Directory]::Delete($item.FullName) }
        else { [System.IO.File]::Delete($item.FullName) }
    } elseif ($item -is [System.IO.DirectoryInfo]) {
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
    } else {
        Remove-Item -LiteralPath $item.FullName -Force
    }
    Write-Host "[移除] $($item.FullName)"
}
function Link-Dir($link, $target) {
    $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if ($item -and (Same-Target $item $target)) { Write-Host "[已有链接] $link"; return }
    if ($item) { Remove-ExistingItem $item }
    if ($DryRun) { Write-Host "[预览] 链接 $link -> $target" }
    else { New-Item -ItemType Junction -Path $link -Target $target | Out-Null; Write-Host "[链接] $link -> $target" }
}

if ((Test-Path -LiteralPath $centralRoot -PathType Container) -and (Is-Link (Get-Item -LiteralPath $centralRoot -Force))) { throw '中心 skills 目录本身是链接，请先检查，脚本不会修改它。' }
Write-Host "中心目录: $centralRoot"
Write-Host "工具: $($selected -join ', ')"
if ($DryRun) { Write-Host '[预览模式] 不会修改文件。' }
if (-not (Test-Path -LiteralPath $centralRoot -PathType Container)) {
    if ($DryRun) { Write-Host "[预览] 创建 $centralRoot" }
    else { New-Item -ItemType Directory -Path $centralRoot -Force | Out-Null }
}

# 对中心目录中不存在的同名目录，按最新修改时间选择来源。
$candidates = @{}
foreach ($h in $selected) {
    $hRoot = Join-Path $userRoot $h
    $dir = Join-Path $hRoot 'skills'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
    if (Is-Link (Get-Item -LiteralPath $dir -Force)) { Write-Host "[跳过] 工具的 skills 目录本身是链接: $dir"; continue }
    if ((Get-Item -LiteralPath $dir -Force).FullName -eq (Get-Item -LiteralPath $centralRoot -Force -ErrorAction SilentlyContinue).FullName) { throw "工具目录与中心目录相同: $dir" }
    foreach ($item in @(Get-ChildItem -LiteralPath $dir -Directory -Force | Where-Object { -not $_.Name.StartsWith('.') })) {
        $target = Join-Path $centralRoot $item.Name
        if (Test-Path -LiteralPath $target) { continue }
        $copySource = $item.FullName
        if (Is-Link $item) {
            $copySource = @($item.Target)[0]
            if (-not $copySource -or -not (Test-Path -LiteralPath $copySource -PathType Container)) {
                Write-Host "[移除失效链接] $($item.FullName) -> $copySource" -ForegroundColor Yellow
                Remove-ExistingItem $item
                continue
            }
        }
        $copyItem = Get-Item -LiteralPath $copySource -Force
        $time = $copyItem.LastWriteTimeUtc
        Get-ChildItem -LiteralPath $copySource -File -Recurse -Force | ForEach-Object { if ($_.LastWriteTimeUtc -gt $time) { $time = $_.LastWriteTimeUtc } }
        if (-not $candidates.ContainsKey($item.Name) -or $time -gt $candidates[$item.Name].Time) {
            $candidates[$item.Name] = @{ Path = $copySource; Time = $time }
        }
    }
}
foreach ($name in @($candidates.Keys | Sort-Object)) {
    $dest = Join-Path $centralRoot $name
    if ($DryRun) { Write-Host "[预览] 复制 $($candidates[$name].Path) -> $dest" }
    else { Copy-Item -LiteralPath $candidates[$name].Path -Destination $dest -Recurse; Write-Host "[复制] $dest" }
}
$names = @{}
if (Test-Path -LiteralPath $centralRoot -PathType Container) {
    Get-ChildItem -LiteralPath $centralRoot -Directory -Force | Where-Object { -not $_.Name.StartsWith('.') } | ForEach-Object { $names[$_.Name] = $true }
}
if ($DryRun) { foreach ($name in $candidates.Keys) { $names[$name] = $true } }
foreach ($h in $selected) {
    $hRoot = Join-Path $userRoot $h
    $dir = Join-Path $hRoot 'skills'
    if ((Test-Path -LiteralPath $dir -PathType Container) -and (Is-Link (Get-Item -LiteralPath $dir -Force))) { continue }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        if ($DryRun) { Write-Host "[预览] 创建 $dir" }
        else { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    }
    foreach ($name in @($names.Keys | Sort-Object)) {
        Link-Dir (Join-Path $dir $name) (Join-Path $centralRoot $name)
    }
}
Write-Host '完成。'

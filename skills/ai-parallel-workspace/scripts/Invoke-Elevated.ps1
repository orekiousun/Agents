#Requires -Version 7.0
<#
.SYNOPSIS
    Runs a PowerShell snippet, automatically re-launching it elevated (UAC prompt) when needed.

.DESCRIPTION
    If the current process is already elevated the command runs inline and its output is
    streamed. Otherwise a new elevated pwsh window is started with "Start-Process -Verb RunAs",
    which makes Windows show the UAC consent dialog; the caller waits for it to finish (up to
    -TimeoutSeconds) and gets the exit code plus a log.

    Cancelling the UAC prompt is reported as ExitCode 1223 / Cancelled = $true, never as a
    generic failure, so callers can tell "user declined" from "the command failed".

.PARAMETER Command
    PowerShell snippet to run (runs with the elevated identity).

.PARAMETER ScriptPath
    Alternative to -Command: a .ps1 file to run.

.PARAMETER ArgumentList
    Arguments forwarded to -ScriptPath.

.PARAMETER LogPath
    Where stdout/stderr go. Defaults to a temp file and is returned in the result.

.PARAMETER TimeoutSeconds
    Give up waiting after this long (the elevated process is killed and ExitCode 1460 returned).

.PARAMETER KeepWindowOnError
    Leave the elevated window open when the command fails, so a human can read the error.

.EXAMPLE
    Invoke-Elevated.ps1 -Command "Get-Service | Select-Object -First 1" -PassThru

.EXAMPLE
    Invoke-Elevated.ps1 -ScriptPath C:\tools\do.ps1 -ArgumentList 'a','b'
#>
[CmdletBinding(DefaultParameterSetName = 'Command')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Command')][string]$Command,
    [Parameter(Mandatory, ParameterSetName = 'Script')][string]$ScriptPath,
    [Parameter(ParameterSetName = 'Script')][string[]]$ArgumentList = @(),
    [string]$LogPath,
    [int]$TimeoutSeconds = 3600,
    [switch]$KeepWindowOnError,
    [switch]$Approved,
    [switch]$DryRun,
    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\CowClone.Common.ps1"

if (-not $LogPath) {
    $LogPath = Join-Path ([System.IO.Path]::GetTempPath()) ("ai-parallel-ws-elev-{0}.log" -f ([guid]::NewGuid().ToString('N').Substring(0, 8)))
}
$logDir = Split-Path -Parent $LogPath
if ($logDir -and -not (Test-Path -LiteralPath $logDir)) { [void][System.IO.Directory]::CreateDirectory($logDir) }

function Quote-PS {
    param([string]$s)
    return "'" + ($s -replace "'", "''") + "'"
}

# ------------------------------------------------------------- already elevated ---
if (Test-IsElevated) {
    Write-Info 'already elevated - running inline'
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($PSCmdlet.ParameterSetName -eq 'Script') {
            $out = & $ScriptPath @ArgumentList 2>&1
        } else {
            $out = & ([scriptblock]::Create($Command)) 2>&1
        }
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = if ($?) { 0 } else { 1 } }
    } finally {
        $ErrorActionPreference = $prev
    }
    $text = ($out | Out-String)
    [System.IO.File]::WriteAllText($LogPath, $text, [System.Text.UTF8Encoding]::new($false))
    $text.TrimEnd() -split "`r?`n" | Select-Object -Last 20 | ForEach-Object { Write-Info $_ }
    $result = [pscustomobject]@{ ExitCode = [int]$code; Elevated = $false; Cancelled = $false; TimedOut = $false; LogPath = $LogPath; Output = $text }
    if ($PassThru) { return $result }
    exit ([int]$code)
}

# ------------------------------------------------------------------ elevate ---
# A UAC dialog is a modal interruption the human cannot interpret out of context, so it is
# never raised implicitly: without -Approved this only prints what would run.
$launcherPreview = if ($PSCmdlet.ParameterSetName -eq 'Script') {
    "& $(Quote-PS $ScriptPath) " + (($ArgumentList | ForEach-Object { Quote-PS $_ }) -join ' ')
} else { $Command }

if ($DryRun -or -not $Approved) {
    Write-Host ''
    Write-Host '将要提权执行（这一步会弹出 Windows UAC 窗口）：' -ForegroundColor Yellow
    Write-Info $launcherPreview
    Write-Host ''
    Write-WarnLine '尚未执行。请先向用户说明用途并取得同意，然后加 -Approved 重新运行。'
    $result = [pscustomobject]@{ ExitCode = 1224; Elevated = $false; Cancelled = $false; Approved = $false; TimedOut = $false; LogPath = $LogPath; Output = $launcherPreview }
    if ($PassThru) { return $result }
    exit 1224
}

Write-Info 'requesting elevation - approve the Windows UAC prompt to continue'

if ($PSCmdlet.ParameterSetName -eq 'Script') {
    $argLine = ($ArgumentList | ForEach-Object { Quote-PS $_ }) -join ' '
    $inner = "& $(Quote-PS $ScriptPath) $argLine"
} else {
    $inner = $Command
}

$launcher = Join-Path ([System.IO.Path]::GetTempPath()) ("ai-parallel-ws-elev-{0}.ps1" -f ([guid]::NewGuid().ToString('N').Substring(0, 8)))
$launcherBody = @"
`$ErrorActionPreference = 'Continue'
`$code = 0
try {
    & {
$inner
    } 2>&1 | Tee-Object -FilePath $(Quote-PS $LogPath)
    `$code = `$LASTEXITCODE
    if (`$null -eq `$code) { `$code = if (`$?) { 0 } else { 1 } }
} catch {
    (`$_ | Out-String) | Tee-Object -FilePath $(Quote-PS $LogPath) -Append
    `$code = 1
}
"@
if ($KeepWindowOnError) {
    $launcherBody += @"

if (`$code -ne 0) {
    Write-Host ''
    Write-Host "exit code: `$code  (log: $(Quote-PS $LogPath))" -ForegroundColor Red
    [void](Read-Host 'Press Enter to close')
}
"@
}
$launcherBody += "`r`nexit `$code`r`n"
[System.IO.File]::WriteAllText($launcher, $launcherBody, [System.Text.UTF8Encoding]::new($false))

$proc = $null
$timedOut = $false
try {
    $proc = Start-Process -FilePath 'pwsh.exe' `
        -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$launcher`"") `
        -Verb RunAs -PassThru -ErrorAction Stop
    $waitMs = [Math]::Max(1, $TimeoutSeconds) * 1000
    if (-not $proc.WaitForExit($waitMs)) {
        $timedOut = $true
        try { $proc.Kill($true) } catch { }
        Write-Fail "elevated command timed out after ${TimeoutSeconds}s and was terminated"
    } else {
        $proc.WaitForExit()
    }
} catch {
    $native = 0
    try { $native = $_.Exception.NativeErrorCode } catch { }
    $isCancel = ($native -eq 1223) -or ($_.Exception.Message -match 'cancell?ed|取消|1223')
    if ($isCancel) {
        Write-WarnLine 'elevation cancelled by the user (UAC denied)'
        $result = [pscustomobject]@{ ExitCode = 1223; Elevated = $true; Cancelled = $true; TimedOut = $false; LogPath = $LogPath; Output = '' }
        if ($PassThru) { return $result }
        exit 1223
    }
    throw
} finally {
    if (Test-Path -LiteralPath $launcher) { Remove-Item -LiteralPath $launcher -Force -ErrorAction SilentlyContinue }
}

$code = if ($timedOut) { 1460 } elseif ($proc) { $proc.ExitCode } else { 1 }
$text = if (Test-Path -LiteralPath $LogPath) { Get-Content -LiteralPath $LogPath -Raw } else { '' }
if ($text) { $text.TrimEnd() -split "`r?`n" | Select-Object -Last 20 | ForEach-Object { Write-Info $_ } }
if ($code -eq 0) { Write-Ok 'elevated command finished' } else { Write-WarnLine "elevated command exited with $code" }

$result = [pscustomobject]@{ ExitCode = [int]$code; Elevated = $true; Cancelled = $false; TimedOut = $timedOut; LogPath = $LogPath; Output = $text }
if ($PassThru) { return $result }
exit ([int]$code)

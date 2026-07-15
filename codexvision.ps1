[CmdletBinding()]
param(
    [Parameter(Position = 0)][string]$Command = "start",
    [Parameter(ValueFromRemainingArguments = $true)][string[]]$RemainingArgs
)

$ErrorActionPreference = "Stop"
$stateDirectory = Join-Path $env:LOCALAPPDATA "CodexVision"
$stateFile = Join-Path $stateDirectory "server-state.json"
$serverScript = Join-Path $PSScriptRoot "codexvision-server.ps1"

function Read-State {
    if (-not (Test-Path -LiteralPath $stateFile)) { return $null }
    try { return (Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json) } catch { return $null }
}

function Test-State {
    param($State)
    if (-not $State -or -not $State.pid -or -not $State.port) { return $false }
    if (-not (Get-Process -Id ([int]$State.pid) -ErrorAction SilentlyContinue)) { return $false }
    try {
        $health = Invoke-RestMethod -Uri ("http://127.0.0.1:{0}/api/health" -f $State.port) -TimeoutSec 1
        return ($health.ok -and $health.version -eq 2)
    } catch { return $false }
}

function Get-FreePort {
    param([int]$Preferred = 8765)
    try {
        $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Preferred)
        $probe.Start(); $probe.Stop(); return $Preferred
    } catch {
        $probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $probe.Start(); $port = ([Net.IPEndPoint]$probe.LocalEndpoint).Port; $probe.Stop(); return $port
    }
}

function Ensure-Server {
    New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
    $state = Read-State
    if (Test-State $state) { return $state }
    Remove-Item -LiteralPath $stateFile -Force -ErrorAction SilentlyContinue

    $port = Get-FreePort 8765
    $token = [guid]::NewGuid().ToString("N")
    $args = @("-NoProfile","-ExecutionPolicy","Bypass","-File",('"' + $serverScript + '"'),"-Port",$port,"-Token",$token,"-StateDirectory",('"' + $stateDirectory + '"'),"-WebRoot",('"' + $PSScriptRoot + '"'))
    $process = Start-Process powershell.exe -ArgumentList $args -WindowStyle Hidden -PassThru
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Milliseconds 100
        $state = Read-State
        if (Test-State $state) { return $state }
        if ($process.HasExited) { break }
    }
    throw "CodexVision server failed to start. See $stateDirectory\server.log"
}

function Stop-Server {
    $state = Read-State
    if (-not (Test-State $state)) {
        Remove-Item -LiteralPath $stateFile -Force -ErrorAction SilentlyContinue
        Write-Host "CodexVision is not running."
        return
    }
    try {
        Invoke-RestMethod -Method Post -Uri ("http://127.0.0.1:{0}/api/shutdown" -f $state.port) -Headers @{"X-CodexVision-Token"=[string]$state.token} -TimeoutSec 2 | Out-Null
    } catch { Stop-Process -Id ([int]$state.pid) -Force -ErrorAction SilentlyContinue }
    Write-Host "CodexVision stopped."
}

if ($Command -eq "--") { $RemainingArgs = @($RemainingArgs); $Command = "start" }

switch ($Command.ToLowerInvariant()) {
    "status" {
        $state = Read-State
        if (-not (Test-State $state)) { Write-Host "CodexVision: stopped"; exit 1 }
        $status = Invoke-RestMethod -Uri ("http://127.0.0.1:{0}/api/status" -f $state.port)
        Write-Host ("CodexVision: running (PID {0}, port {1}, sessions {2}, launches {3})" -f $status.pid,$status.port,$status.sessions,$status.launches)
        exit 0
    }
    "stop" { Stop-Server; exit 0 }
    "restart" { Stop-Server; Start-Sleep -Milliseconds 300; $state = Ensure-Server; Write-Host ("CodexVision restarted at http://127.0.0.1:{0}/" -f $state.port); exit 0 }
    "open" { $state = Ensure-Server; Start-Process ("http://127.0.0.1:{0}/" -f $state.port); exit 0 }
    "sessions" {
        $state = Ensure-Server
        $data = Invoke-RestMethod -Uri ("http://127.0.0.1:{0}/api/sessions" -f $state.port)
        $data.sessions | Select-Object folderName,cwd,status,eventCount,sessionId | Format-Table -AutoSize
        exit 0
    }
    "start" { }
    default {
        $RemainingArgs = @($Command) + @($RemainingArgs)
        $Command = "start"
    }
}

$state = Ensure-Server
$launchId = [guid]::NewGuid().ToString("N")
$cwd = (Get-Location).Path
$payload = [ordered]@{launchId=$launchId;cwd=$cwd;startedAt=(Get-Date).ToString("o");launcherPid=$PID} | ConvertTo-Json
Invoke-RestMethod -Method Post -Uri ("http://127.0.0.1:{0}/api/launch/register" -f $state.port) -Headers @{"X-CodexVision-Token"=[string]$state.token} -ContentType "application/json" -Body $payload | Out-Null
Start-Process ("http://127.0.0.1:{0}/?launch={1}" -f $state.port,$launchId)

Write-Host ("CodexVision is watching: {0}" -f $cwd) -ForegroundColor Green
Write-Host ("Dashboard: http://127.0.0.1:{0}/" -f $state.port) -ForegroundColor DarkGray
& codex @RemainingArgs
exit $LASTEXITCODE

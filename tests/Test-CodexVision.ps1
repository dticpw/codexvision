[CmdletBinding()]
param()

$ErrorActionPreference = "Stop"
$projectRoot = Split-Path -Parent $PSScriptRoot
$scripts = @(
    "codexvision-server.ps1",
    "codexvision.ps1",
    "install-codexvision.ps1",
    "uninstall-codexvision.ps1"
)

foreach ($name in $scripts) {
    $tokens = $null
    $errors = $null
    $path = Join-Path $projectRoot $name
    [void][Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw "Syntax errors in $name`: $($errors[0].Message)" }
}

$tempRoot = Join-Path $env:TEMP ("codexvision-test-" + [guid]::NewGuid().ToString("N"))
$sessionRoot = Join-Path $tempRoot "sessions"
$stateRoot = Join-Path $tempRoot "state"
New-Item -ItemType Directory -Path $sessionRoot,$stateRoot -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "fixtures\rollout-incremental-test.jsonl") -Destination (Join-Path $sessionRoot "rollout-test.jsonl")

$probe = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$probe.Start(); $port = ([Net.IPEndPoint]$probe.LocalEndpoint).Port; $probe.Stop()
$token = [guid]::NewGuid().ToString("N")
$serverPath = Join-Path $projectRoot "codexvision-server.ps1"
$server = Start-Process powershell.exe -ArgumentList @(
    "-NoProfile","-ExecutionPolicy","Bypass","-File",('"' + $serverPath + '"'),
    "-Port",$port,"-Token",$token,"-StateDirectory",('"' + $stateRoot + '"'),
    "-SessionRoot",('"' + $sessionRoot + '"'),"-WebRoot",('"' + $projectRoot + '"')
) -WindowStyle Hidden -PassThru

try {
    $healthy = $false
    for ($i = 0; $i -lt 60; $i++) {
        try {
            $health = Invoke-RestMethod ("http://127.0.0.1:{0}/api/health" -f $port) -TimeoutSec 1
            if ($health.ok) { $healthy = $true; break }
        } catch { Start-Sleep -Milliseconds 100 }
    }
    if (-not $healthy) { throw "Server did not become healthy" }

    $body = [ordered]@{
        launchId="fixture-launch";cwd="C:\CodexVisionFixture\alpha"
        startedAt="2026-07-15T07:59:59.000Z";launcherPid=$PID
    } | ConvertTo-Json
    Invoke-RestMethod -Method Post -Uri ("http://127.0.0.1:{0}/api/launch/register" -f $port) -Headers @{"X-CodexVision-Token"=$token} -ContentType "application/json" -Body $body | Out-Null
    Start-Sleep -Seconds 1

    $sessions = (Invoke-RestMethod ("http://127.0.0.1:{0}/api/sessions" -f $port)).sessions
    if (@($sessions).Count -ne 1) { throw "Expected one bound session" }
    if ($sessions[0].sessionId -ne "fixture-session-001") { throw "Unexpected session binding" }
    if ($sessions[0].eventCount -ne 2) { throw "Expected two initial events" }

    $append = '{"timestamp":"2026-07-15T08:00:03.000Z","type":"response_item","payload":{"type":"message","id":"message-2","role":"assistant","content":[{"type":"output_text","text":"incremental fixture message"}],"phase":"final_answer"}}'
    Add-Content -LiteralPath (Join-Path $sessionRoot "rollout-test.jsonl") -Value $append -Encoding UTF8
    Start-Sleep -Seconds 1

    $sessions = (Invoke-RestMethod ("http://127.0.0.1:{0}/api/sessions" -f $port)).sessions
    if ($sessions[0].eventCount -ne 3) { throw "Incremental event was not parsed" }
    $delta = Invoke-RestMethod ("http://127.0.0.1:{0}/api/sessions/fixture-session-001/events?after=2" -f $port)
    if (@($delta.events).Count -ne 1) { throw "Expected one delta event" }
    if ($delta.events[0].body -ne "incremental fixture message") { throw "Unexpected delta event body" }

    Write-Host "CodexVision integration test passed." -ForegroundColor Green
} finally {
    try {
        Invoke-RestMethod -Method Post -Uri ("http://127.0.0.1:{0}/api/shutdown" -f $port) -Headers @{"X-CodexVision-Token"=$token} -TimeoutSec 2 | Out-Null
    } catch { }
    Start-Sleep -Milliseconds 250
    if (-not $server.HasExited) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
}

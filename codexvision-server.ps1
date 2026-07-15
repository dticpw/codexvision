[CmdletBinding()]
param(
    [int]$Port = 8765,
    [Parameter(Mandatory = $true)][string]$Token,
    [Parameter(Mandatory = $true)][string]$StateDirectory,
    [string]$SessionRoot = "$env:USERPROFILE\.codex\sessions",
    [string]$WebRoot = $PSScriptRoot
)

$ErrorActionPreference = "Stop"
$script:Launches = @{}
$script:Sessions = @{}
$script:LastDiscovery = [datetime]::MinValue
$stateFile = Join-Path $StateDirectory "server-state.json"
$registryFile = Join-Path $StateDirectory "registry.json"
$logFile = Join-Path $StateDirectory "server.log"
$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://127.0.0.1:$Port/")

function Write-Log {
    param([string]$Message)
    try {
        if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt 3145728) {
            $backup = Join-Path $StateDirectory "server.previous.log"
            if (Test-Path $backup) { Remove-Item -LiteralPath $backup -Force }
            Move-Item -LiteralPath $logFile -Destination $backup -Force
        }
        Add-Content -LiteralPath $logFile -Value ("{0:o} {1}" -f (Get-Date), $Message) -Encoding UTF8
    } catch { }
}

function Save-Registry {
    try {
        $items = @($script:Launches.Values | ForEach-Object {
            [ordered]@{
                launchId = $_.LaunchId; cwd = $_.Cwd; startedAt = $_.StartedAt.ToString("o")
                launcherPid = $_.LauncherPid; sessionId = $_.SessionId; filePath = $_.FilePath
            }
        })
        $json = $items | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($registryFile, $json, [Text.Encoding]::UTF8)
    } catch { Write-Log ("registry save failed: " + $_.Exception.Message) }
}

function New-SessionState {
    param([string]$SessionId, [string]$Cwd, [string]$FilePath, [string]$LaunchId, [datetime]$CreatedAt)
    return [pscustomobject]@{
        SessionId = $SessionId; Cwd = $Cwd; FilePath = $FilePath; LaunchId = $LaunchId
        CreatedAt = $CreatedAt; Offset = [int64]0
        Events = [Collections.ArrayList]::new(); ParseErrors = 0
        LastWriteTime = [datetime]::MinValue
    }
}

function Load-Registry {
    if (-not (Test-Path $registryFile)) { return }
    try {
        $items = @((Get-Content -LiteralPath $registryFile -Raw) | ConvertFrom-Json)
        foreach ($item in $items) {
            if (-not $item.launchId) { continue }
            $launch = [pscustomobject]@{
                LaunchId = [string]$item.launchId; Cwd = [string]$item.cwd
                StartedAt = [datetime]$item.startedAt; LauncherPid = [int]$item.launcherPid
                SessionId = [string]$item.sessionId; FilePath = [string]$item.filePath
            }
            $script:Launches[$launch.LaunchId] = $launch
            if ($launch.SessionId -and $launch.FilePath -and (Test-Path -LiteralPath $launch.FilePath)) {
                $script:Sessions[$launch.SessionId] = New-SessionState $launch.SessionId $launch.Cwd $launch.FilePath $launch.LaunchId $launch.StartedAt
            }
        }
    } catch { Write-Log ("registry load failed: " + $_.Exception.Message) }
}

function Get-TextValue {
    param($Content)
    if ($null -eq $Content) { return "" }
    if ($Content -is [string]) { return $Content }
    $parts = foreach ($part in @($Content)) {
        if ($part -is [string]) { $part }
        elseif ($part.text) { [string]$part.text }
        elseif ($part.content) { Get-TextValue $part.content }
    }
    return ($parts -join "`n")
}

function Convert-Event {
    param($Record, $Session)
    if ($Record.type -ne "response_item" -or -not $Record.payload) { return $null }
    $item = $Record.payload
    $index = $Session.Events.Count + 1
    $timestamp = if ($Record.timestamp) { [string]$Record.timestamp } else { "" }
    $result = $null

    switch ($item.type) {
        "message" {
            $body = Get-TextValue $item.content
            $result = [ordered]@{ index=$index; timestamp=$timestamp; kind="message"; role=[string]$item.role; title=[string]$item.role; body=$body; meta=[string]$item.phase }
        }
        "reasoning" {
            $body = Get-TextValue $item.summary
            $result = [ordered]@{ index=$index; timestamp=$timestamp; kind="reasoning"; role="reasoning"; title="Reasoning summary"; body=$body; meta="" }
        }
        { $_ -eq "custom_tool_call" -or $_ -eq "function_call" } {
            $inputValue = if ($item.input) { $item.input } else { $item.arguments }
            if ($inputValue -isnot [string]) { $inputValue = $inputValue | ConvertTo-Json -Depth 30 }
            $title = if ($item.name) { [string]$item.name } else { "tool call" }
            $result = [ordered]@{ index=$index; timestamp=$timestamp; kind="tool-call"; role="tool"; title=$title; body=[string]$inputValue; meta=[string]$item.status }
        }
        { $_ -eq "custom_tool_call_output" -or $_ -eq "function_call_output" } {
            $outputValue = $item.output
            if ($outputValue -isnot [string]) { $outputValue = $outputValue | ConvertTo-Json -Depth 30 }
            $result = [ordered]@{ index=$index; timestamp=$timestamp; kind="tool-output"; role="tool"; title="Tool output"; body=[string]$outputValue; meta=[string]$item.call_id }
        }
    }

    if ($result -and -not [string]::IsNullOrWhiteSpace([string]$result.body)) { return $result }
    return $null
}

function Read-SessionIncrement {
    param($Session)
    if (-not (Test-Path -LiteralPath $Session.FilePath)) { return }
    try {
        $info = Get-Item -LiteralPath $Session.FilePath
        if ($info.Length -lt $Session.Offset) {
            $Session.Offset = [int64]0
            $Session.Events.Clear()
        }
        if ($info.Length -eq $Session.Offset) { $Session.LastWriteTime = $info.LastWriteTime; return }

        $stream = [IO.File]::Open($Session.FilePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            [void]$stream.Seek($Session.Offset, [IO.SeekOrigin]::Begin)
            $remaining = [int]($stream.Length - $Session.Offset)
            $bytes = New-Object byte[] $remaining
            $read = $stream.Read($bytes, 0, $remaining)
        } finally { $stream.Dispose() }

        $lastNewline = -1
        for ($i = $read - 1; $i -ge 0; $i--) { if ($bytes[$i] -eq 10) { $lastNewline = $i; break } }
        if ($lastNewline -lt 0) { return }

        $text = [Text.Encoding]::UTF8.GetString($bytes, 0, $lastNewline + 1)
        $Session.Offset += ($lastNewline + 1)
        foreach ($line in ($text -split "`n")) {
            $line = $line.TrimEnd("`r")
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try {
                $record = $line | ConvertFrom-Json
                $event = Convert-Event $record $Session
                if ($event) { [void]$Session.Events.Add($event) }
            } catch { $Session.ParseErrors++ }
        }
        $Session.LastWriteTime = $info.LastWriteTime
    } catch { Write-Log ("increment read failed: " + $Session.FilePath + " :: " + $_.Exception.Message) }
}

function Get-SessionMeta {
    param([string]$FilePath)
    try {
        $stream = [IO.File]::Open($FilePath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $reader = [IO.StreamReader]::new($stream, [Text.Encoding]::UTF8, $true)
        try { $line = $reader.ReadLine() } finally { $reader.Dispose(); $stream.Dispose() }
        if (-not $line) { return $null }
        $record = $line | ConvertFrom-Json
        if ($record.type -ne "session_meta" -or -not $record.payload.session_id) { return $null }
        return [pscustomobject]@{
            SessionId = [string]$record.payload.session_id; Cwd = [string]$record.payload.cwd
            CreatedAt = if ($record.payload.timestamp) { [datetime]$record.payload.timestamp } else { (Get-Item $FilePath).CreationTime }
        }
    } catch { return $null }
}

function Normalize-PathText { param([string]$Path) return ($Path.TrimEnd('\').ToLowerInvariant()) }

function Discover-PendingSessions {
    $pending = @($script:Launches.Values | Where-Object { -not $_.SessionId })
    if (-not $pending.Count) { return }
    $earliest = ($pending | Sort-Object StartedAt | Select-Object -First 1).StartedAt.AddSeconds(-5)
    $files = Get-ChildItem -LiteralPath $SessionRoot -Recurse -File -Filter "rollout-*.jsonl" -ErrorAction SilentlyContinue |
        Where-Object { $_.CreationTime -ge $earliest } | Sort-Object CreationTime

    foreach ($file in $files) {
        $meta = Get-SessionMeta $file.FullName
        if (-not $meta -or $script:Sessions.ContainsKey($meta.SessionId)) { continue }
        $match = $pending | Where-Object {
            (Normalize-PathText $_.Cwd) -eq (Normalize-PathText $meta.Cwd) -and $meta.CreatedAt -ge $_.StartedAt.AddSeconds(-5)
        } | Sort-Object { [math]::Abs(($meta.CreatedAt - $_.StartedAt).TotalMilliseconds) } | Select-Object -First 1
        if (-not $match) { continue }

        $match.SessionId = $meta.SessionId
        $match.FilePath = $file.FullName
        $script:Sessions[$meta.SessionId] = New-SessionState $meta.SessionId $meta.Cwd $file.FullName $match.LaunchId $meta.CreatedAt
        Write-Log ("bound launch " + $match.LaunchId + " to session " + $meta.SessionId + " cwd=" + $meta.Cwd)
        Save-Registry
        $pending = @($pending | Where-Object { $_.LaunchId -ne $match.LaunchId })
    }
}

function Update-State {
    if (((Get-Date) - $script:LastDiscovery).TotalMilliseconds -ge 750) {
        Discover-PendingSessions
        $script:LastDiscovery = Get-Date
    }
    foreach ($session in @($script:Sessions.Values)) { Read-SessionIncrement $session }
}

function Get-SessionSummary {
    param($Session)
    $folderName = Split-Path -Leaf $Session.Cwd
    if (-not $folderName) { $folderName = $Session.Cwd }
    $age = ((Get-Date) - $Session.LastWriteTime).TotalMinutes
    $status = if (-not (Test-Path -LiteralPath $Session.FilePath)) { "error" } elseif ($age -le 2) { "active" } else { "idle" }
    return [ordered]@{
        sessionId=$Session.SessionId; launchId=$Session.LaunchId; cwd=$Session.Cwd; folderName=$folderName
        filePath=$Session.FilePath; createdAt=$Session.CreatedAt.ToString("o"); updatedAt=$Session.LastWriteTime.ToString("o")
        eventCount=$Session.Events.Count; parseErrors=$Session.ParseErrors; status=$status
    }
}

function Read-RequestJson {
    param($Request)
    $reader = [IO.StreamReader]::new($Request.InputStream, $Request.ContentEncoding)
    try { $body = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ([string]::IsNullOrWhiteSpace($body)) { return $null }
    return $body | ConvertFrom-Json
}

function Send-Bytes {
    param($Context, [byte[]]$Bytes, [string]$ContentType, [int]$Status = 200)
    $Context.Response.StatusCode = $Status
    $Context.Response.ContentType = $ContentType
    $Context.Response.ContentLength64 = $Bytes.Length
    $Context.Response.Headers["Cache-Control"] = "no-store"
    $Context.Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    $Context.Response.OutputStream.Close()
}

function Send-Json {
    param($Context, $Value, [int]$Status = 200)
    $json = $Value | ConvertTo-Json -Depth 40 -Compress
    Send-Bytes $Context ([Text.Encoding]::UTF8.GetBytes($json)) "application/json; charset=utf-8" $Status
}

function Test-Token { param($Request) return ($Request.Headers["X-CodexVision-Token"] -eq $Token) }

New-Item -ItemType Directory -Path $StateDirectory -Force | Out-Null
Load-Registry
$listener.Start()
[IO.File]::WriteAllText($stateFile, ([ordered]@{pid=$PID;port=$Port;startedAt=(Get-Date).ToString("o");version=2;token=$Token;projectRoot=$PSScriptRoot} | ConvertTo-Json), [Text.Encoding]::UTF8)
Write-Log ("server started pid=" + $PID + " port=" + $Port)

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        try {
            $request = $context.Request
            $path = $request.Url.AbsolutePath
            if ($path -ne "/api/health") { Update-State }

            if ($request.HttpMethod -eq "GET" -and $path -eq "/api/health") {
                Send-Json $context ([ordered]@{ok=$true;pid=$PID;port=$Port;version=2})
            } elseif ($request.HttpMethod -eq "GET" -and $path -eq "/api/status") {
                Send-Json $context ([ordered]@{ok=$true;pid=$PID;port=$Port;sessions=$script:Sessions.Count;launches=$script:Launches.Count})
            } elseif ($request.HttpMethod -eq "POST" -and $path -eq "/api/launch/register") {
                if (-not (Test-Token $request)) { Send-Json $context @{error="forbidden"} 403; continue }
                $body = Read-RequestJson $request
                $launch = [pscustomobject]@{ LaunchId=[string]$body.launchId; Cwd=[string]$body.cwd; StartedAt=[datetime]$body.startedAt; LauncherPid=[int]$body.launcherPid; SessionId=""; FilePath="" }
                $script:Launches[$launch.LaunchId] = $launch
                Save-Registry
                Send-Json $context ([ordered]@{ok=$true;launchId=$launch.LaunchId})
            } elseif ($request.HttpMethod -eq "GET" -and $path -match '^/api/launch/([^/]+)$') {
                $launchId = $matches[1]
                if (-not $script:Launches.ContainsKey($launchId)) { Send-Json $context @{error="not found"} 404; continue }
                $launch = $script:Launches[$launchId]
                Send-Json $context ([ordered]@{launchId=$launch.LaunchId;cwd=$launch.Cwd;sessionId=$launch.SessionId;waiting=(-not [bool]$launch.SessionId)})
            } elseif ($request.HttpMethod -eq "GET" -and $path -eq "/api/sessions") {
                $items = @($script:Sessions.Values | Sort-Object LastWriteTime -Descending | ForEach-Object { Get-SessionSummary $_ })
                Send-Json $context ([ordered]@{sessions=$items})
            } elseif ($request.HttpMethod -eq "GET" -and $path -match '^/api/sessions/([^/]+)/events$') {
                $sessionId = $matches[1]
                if (-not $script:Sessions.ContainsKey($sessionId)) { Send-Json $context @{error="not found"} 404; continue }
                $after = 0
                [void][int]::TryParse($request.QueryString["after"], [ref]$after)
                $session = $script:Sessions[$sessionId]
                $events = @($session.Events | Where-Object { $_.index -gt $after })
                Send-Json $context ([ordered]@{session=Get-SessionSummary $session;events=$events;lastIndex=$session.Events.Count})
            } elseif ($request.HttpMethod -eq "POST" -and $path -eq "/api/shutdown") {
                if (-not (Test-Token $request)) { Send-Json $context @{error="forbidden"} 403; continue }
                Send-Json $context @{ok=$true}
                break
            } elseif ($request.HttpMethod -eq "GET" -and ($path -eq "/" -or $path -eq "/index.html")) {
                Send-Bytes $context ([IO.File]::ReadAllBytes((Join-Path $WebRoot "codexvision-dashboard.html"))) "text/html; charset=utf-8"
            } else {
                Send-Json $context @{error="not found"} 404
            }
        } catch {
            Write-Log ("request failed: " + $_.Exception.Message)
            try { Send-Json $context @{error=$_.Exception.Message} 500 } catch { }
        }
    }
} finally {
    $listener.Stop(); $listener.Close()
    Remove-Item -LiteralPath $stateFile -Force -ErrorAction SilentlyContinue
    Write-Log "server stopped"
}

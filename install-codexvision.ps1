[CmdletBinding()]
param([string]$InstallDirectory = "$env:APPDATA\npm")

$ErrorActionPreference = "Stop"
$source = Join-Path $PSScriptRoot "codexvision.ps1"
$target = Join-Path $InstallDirectory "codexvision.ps1"
New-Item -ItemType Directory -Path $InstallDirectory -Force | Out-Null
$escaped = $source.Replace("'", "''")
$content = "& '$escaped' @args`r`nexit `$LASTEXITCODE`r`n"
[IO.File]::WriteAllText($target, $content, [Text.Encoding]::ASCII)
Write-Host "Installed: $target" -ForegroundColor Green
Write-Host "Open a new terminal, then run: codexvision status"

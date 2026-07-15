[CmdletBinding()]
param([string]$InstallDirectory = "$env:APPDATA\npm")

$ErrorActionPreference = "Stop"
$command = Join-Path $PSScriptRoot "codexvision.ps1"
& $command stop
$target = Join-Path $InstallDirectory "codexvision.ps1"
Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
Write-Host "Removed: $target"

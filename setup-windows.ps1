#Requires -Version 5.1
<#
.SYNOPSIS
  One-time Ghostgram setup for NeyJealous/ggram.
.DESCRIPTION
  Makes the repository private, uploads signing assets to encrypted GitHub
  Actions secrets, sets Telegram API credentials and optionally starts a build.
  Run locally as the GitHub account owner. Never commit P12 or profiles.
.EXAMPLE
  .\setup-windows.ps1 -P12Path "C:\path\certificate.p12" -ProfilePath "C:\path\profile.mobileprovision" -RunWorkflow
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)] [string]$P12Path,
    [Parameter(Mandatory=$true)] [string]$ProfilePath,
    [switch]$RunWorkflow
)
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$repo = "NeyJealous/ggram"

function Assert-LastExit([string]$activity) {
    if ($LASTEXITCODE -ne 0) { throw "$activity failed (exit code $LASTEXITCODE)." }
}
function Store-Secret([string]$name, [string]$value) {
    # gh encrypts the secret for the repository before storing it.
    & gh secret set $name -R $repo --body $value
    Assert-LastExit "Uploading $name"
}
function SecureToText([Security.SecureString]$secure) {
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
}

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
    throw "Install GitHub CLI from https://cli.github.com/ then run: gh auth login"
}
& gh auth status
Assert-LastExit "GitHub authorization"
$p12 = (Resolve-Path -LiteralPath $P12Path).Path
$profile = (Resolve-Path -LiteralPath $ProfilePath).Path
if (-not [IO.File]::Exists($p12) -or -not [IO.File]::Exists($profile)) {
    throw "P12 or mobileprovision is not a file."
}
Write-Host "Switching $repo to PRIVATE before uploading any signing material..." -ForegroundColor Cyan
$private = (& gh api "repos/$repo" --jq '.private' | Out-String).Trim()
Assert-LastExit "Reading repository visibility"
if ($private -ne "true") {
    & gh repo edit $repo --visibility private --accept-visibility-change-consequences
    Assert-LastExit "Changing repository visibility"
}
$private = (& gh api "repos/$repo" --jq '.private' | Out-String).Trim()
Assert-LastExit "Confirming repository visibility"
if ($private -ne "true") { throw "Repository is NOT private. Aborting before secrets upload." }

$apiId = Read-Host "Telegram api_id (number from https://my.telegram.org/apps)"
if ($apiId -notmatch '^[1-9][0-9]*$') { throw "api_id should contain only digits." }
$apiHash = SecureToText (Read-Host "Telegram api_hash (32 hex characters)" -AsSecureString)
if ($apiHash -notmatch '^[a-fA-F0-9]{32}$') { throw "Invalid api_hash format." }
$password = SecureToText (Read-Host "Password for your P12" -AsSecureString)
if ([string]::IsNullOrEmpty($password)) { throw "Empty P12 password." }

# Store binary files as base64 directly in repository secrets; do not create
# a temporary local base64 file or add sensitive files to git history.
Write-Host "Uploading encrypted Actions secrets..." -ForegroundColor Cyan
Store-Secret "P12_BASE64" ([Convert]::ToBase64String([IO.File]::ReadAllBytes($p12)))
Store-Secret "MAIN_PROFILE_BASE64" ([Convert]::ToBase64String([IO.File]::ReadAllBytes($profile)))
Store-Secret "P12_PASSWORD" $password
Store-Secret "TG_API_HASH" $apiHash
& gh variable set TG_API_ID -R $repo --body $apiId
Assert-LastExit "Uploading TG_API_ID variable"
Remove-Variable password,apiHash -ErrorAction SilentlyContinue
Write-Host "Repository PRIVATE; 4 secrets and 1 variable uploaded." -ForegroundColor Green

if ($RunWorkflow) {
    & gh workflow run personal-ipa.yml -R $repo --ref main
    Assert-LastExit "Starting Ghostgram build"
    Write-Host "Workflow requested. See https://github.com/$repo/actions" -ForegroundColor Green
} else {
    Write-Host "Run workflow at https://github.com/$repo/actions/workflows/personal-ipa.yml"
}

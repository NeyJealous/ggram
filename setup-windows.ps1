#Requires -Version 5.1
<#
.SYNOPSIS
  One-time Ghostgram setup for NeyJealous/ggram.
.DESCRIPTION
  Checks the repository and owner, uploads signing assets to encrypted GitHub
  Actions secrets, optionally sets Telegram API credentials and optionally starts a build.
  Run locally as the GitHub account owner. Never commit P12 or profiles.
.EXAMPLE
  .\setup-windows.ps1 -P12Path "C:\path\certificate.p12" -ProfilePath "C:\path\profile.mobileprovision" -RunWorkflow
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)] [string]$P12Path,
    [Parameter(Mandatory=$true)] [string]$ProfilePath,
    [switch]$SetTelegramApi,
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
    $OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $value | & gh secret set $name -R $repo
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
$owner = (& gh api user --jq '.login' | Out-String).Trim()
Assert-LastExit "Reading account"
$remote = (& gh api "repos/$repo" --jq '.full_name' | Out-String).Trim()
Assert-LastExit "Reading repository"
if ($owner -ne "NeyJealous" -or $remote -ne $repo) { throw "Unexpected account or repository." }

if ($SetTelegramApi) {
    $apiId = Read-Host "Telegram api_id (number from https://my.telegram.org/apps)"
    if ($apiId -notmatch '^[1-9][0-9]*$') { throw "api_id should contain only digits." }
    $apiHash = SecureToText (Read-Host "Telegram api_hash (32 hex characters)" -AsSecureString)
    if ($apiHash -notmatch '^[a-fA-F0-9]{32}$') { throw "Invalid api_hash format." }
}
$password = SecureToText (Read-Host "Password for your P12" -AsSecureString)
if ($password.Length -lt 16) { throw "Use a rewrapped P12 with a strong random password before updating public CI." }

# Store binary files as base64 directly in repository secrets; do not create
# a temporary local base64 file or add sensitive files to git history.
Write-Host "Uploading encrypted Actions secrets..." -ForegroundColor Cyan
Store-Secret "GG_P12_BASE64" ([Convert]::ToBase64String([IO.File]::ReadAllBytes($p12)))
Store-Secret "MAIN_PROFILE_BASE64" ([Convert]::ToBase64String([IO.File]::ReadAllBytes($profile)))
Store-Secret "GG_P12_PASSWORD" $password
if ($SetTelegramApi) {
    Store-Secret "TG_API_ID" $apiId
    Store-Secret "TG_API_HASH" $apiHash
}
Remove-Variable password,apiHash -ErrorAction SilentlyContinue
Write-Host "Personal Actions secrets updated." -ForegroundColor Green

if ($RunWorkflow) {
    & gh workflow run personal-ipa-v2.yml -R $repo --ref push-beta
    Assert-LastExit "Starting Ghostgram build"
    Write-Host "Workflow requested. See https://github.com/$repo/actions" -ForegroundColor Green
} else {
    Write-Host "Run workflow at https://github.com/$repo/actions/workflows/personal-ipa-v2.yml"
}

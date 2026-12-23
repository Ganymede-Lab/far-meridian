<#
.SYNOPSIS
  One-command build, SSH upload, install & optional launch for Far Meridian on Steam Deck (SteamOS Linux x86_64).

.EXAMPLES
  .\deploy_steamdeck.ps1 -HostAddr 192.168.68.XX         # First time: saves IP, uploads & installs
  .\deploy_steamdeck.ps1 -SetupKey                       # Install SSH key once -> passwordless deploys forever!
  .\deploy_steamdeck.ps1                                 # Upload current dist/steamdeck build & chmod +x
  .\deploy_steamdeck.ps1 -Build                          # Re-export from Godot 4.7.2, then upload & install
  .\deploy_steamdeck.ps1 -Logs                           # View the last 60 lines of far_meridian.log from Steam Deck
#>
param(
    [string]$HostAddr = "",
    [string]$User = "deck",
    [string]$RemoteGameDir = "/home/deck/Games/FarMeridian",
    [switch]$Build,
    [switch]$Launch,
    [switch]$SetupKey,
    [switch]$Logs
)

$ErrorActionPreference = "Stop"
$RepoRoot   = $PSScriptRoot
$ConfigPath = Join-Path $RepoRoot ".steamdeck_target.json"
$DistDir    = Join-Path $RepoRoot "dist\steamdeck"
$BinPath    = Join-Path $DistDir  "FarMeridian.x86_64"
$ShPath     = Join-Path $DistDir  "FarMeridian.sh"
$GodotExe   = "C:\Users\Kevin\OneDrive\Desktop\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe"
$ClientDir  = Join-Path $RepoRoot "client"

# 1. Load or save target Steam Deck host IP/hostname
if ([string]::IsNullOrWhiteSpace($HostAddr)) {
    if (Test-Path $ConfigPath) {
        $cfg = Get-Content $ConfigPath -Raw | ConvertFrom-Json
        $HostAddr = [string]$cfg.host
        if (-not [string]::IsNullOrWhiteSpace([string]$cfg.user)) {
            $User = [string]$cfg.user
        }
    }
}
if ([string]::IsNullOrWhiteSpace($HostAddr)) {
    $HostAddr = Read-Host "Enter your Steam Deck IP or hostname (e.g. 192.168.68.XX or steamdeck.local)"
    $HostAddr = $HostAddr.Trim()
}
if ([string]::IsNullOrWhiteSpace($HostAddr)) {
    throw "No Steam Deck host address provided."
}

@{ host = $HostAddr; user = $User } | ConvertTo-Json | Set-Content -Path $ConfigPath -Encoding UTF8
$Target = "$User@$HostAddr"
Write-Host ">>> Steam Deck Target: $Target (saved to .steamdeck_target.json)" -ForegroundColor Cyan

# 2. Optional: one-time SSH key setup for passwordless deploys
if ($SetupKey) {
    $sshDir = Join-Path $env:USERPROFILE ".ssh"
    $keyPath = Join-Path $sshDir "id_ed25519"
    $pubPath = "$keyPath.pub"
    if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }
    if (-not (Test-Path $pubPath)) {
        Write-Host ">>> Generating new ed25519 SSH key..." -ForegroundColor Yellow
        & ssh-keygen -t ed25519 -f $keyPath -N '""' -C "far-meridian-steamdeck"
        if ($LASTEXITCODE -ne 0) { throw "ssh-keygen failed." }
    }
    $pubKey = (Get-Content $pubPath -Raw).Trim()
    Write-Host ">>> Installing SSH public key on $Target (enter Steam Deck 'deck' password one last time)..." -ForegroundColor Yellow
    $remoteKeyCmd = "mkdir -p ~/.ssh && chmod 700 ~/.ssh && grep -qxF '$pubKey' ~/.ssh/authorized_keys 2>/dev/null || echo '$pubKey' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && echo SSH_KEY_INSTALLED"
    & ssh $Target $remoteKeyCmd
    if ($LASTEXITCODE -ne 0) { throw "Failed to install SSH key on $Target." }
    Write-Host ">>> Passwordless SSH ready!" -ForegroundColor Green
    if (-not $Build -and -not $Launch -and -not $Logs) { return }
}

# 3. Optional: pull recent launch log from Steam Deck
if ($Logs) {
    Write-Host ">>> Fetching far_meridian.log from $Target..." -ForegroundColor Cyan
    & ssh $Target "tail -n 60 '$RemoteGameDir/far_meridian.log' 2>/dev/null || echo 'No log file found yet.'"
    return
}

# 4. Optional: fresh headless Godot Linux x86_64 export before upload
if ($Build) {
    if (-not (Test-Path $GodotExe)) {
        $GodotExe = "C:\Users\Kevin\OneDrive\Desktop\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe"
    }
    if (-not (Test-Path $GodotExe)) {
        throw "Godot 4.7.2 console binary not found."
    }
    Write-Host ">>> Exporting fresh Linux / Steam Deck (x86_64) build..." -ForegroundColor Yellow
    New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
    & $GodotExe --headless --path $ClientDir --export-release "Linux / Steam Deck" $BinPath
    if ($LASTEXITCODE -ne 0) { throw "Godot Linux x86_64 export failed (exit $LASTEXITCODE)." }
    Write-Host ">>> Export succeeded!" -ForegroundColor Green
}

# 5. Sanity-check local build files & LF endings on FarMeridian.sh
if (-not (Test-Path $BinPath)) { throw "Missing x86_64 binary: $BinPath (run with -Build first)" }
if (-not (Test-Path $ShPath))  { throw "Missing launcher script: $ShPath" }

$shBytes = [System.IO.File]::ReadAllBytes($ShPath)
if ($shBytes -contains 13) {
    Write-Host ">>> Normalizing FarMeridian.sh to Unix LF line endings..." -ForegroundColor Yellow
    $lfText = ([System.Text.Encoding]::UTF8.GetString($shBytes) -replace "`r`n", "`n")
    [System.IO.File]::WriteAllBytes($ShPath, [System.Text.Encoding]::UTF8.GetBytes($lfText))
}

# 6. Single-connection compressed binary upload + chmod
$binSizeMB = [math]::Round((Get-Item $BinPath).Length / 1MB, 1)
Write-Host ">>> Streaming FarMeridian.sh + FarMeridian.x86_64 ($binSizeMB MB, gzip-compressed) to ${Target}:${RemoteGameDir}..." -ForegroundColor Cyan

$remoteInstall = "mkdir -p '$RemoteGameDir' && tar -xzf - -C '$RemoteGameDir' && chmod +x '$RemoteGameDir/FarMeridian.sh' '$RemoteGameDir/FarMeridian.x86_64' && ls -lh '$RemoteGameDir/FarMeridian.sh' '$RemoteGameDir/FarMeridian.x86_64'"
$cmdLine = "tar -C `"$DistDir`" -czf - FarMeridian.sh FarMeridian.x86_64 | ssh `"$Target`" `"$remoteInstall`""
& cmd.exe /c $cmdLine
if ($LASTEXITCODE -ne 0) {
    throw "Deploy failed (exit $LASTEXITCODE). Ensure SSH (sshd) is enabled on Steam Deck and check IP ($HostAddr)."
}

Write-Host ">>> Deployed & permissions set cleanly on $Target!" -ForegroundColor Green
Write-Host ">>> Tip: Add $RemoteGameDir/FarMeridian.sh as a Non-Steam Game in Desktop Mode once -- future runs update in-place!" -ForegroundColor DarkCyan

# 7. Optional: test-launch directly on Steam Deck display
if ($Launch) {
    Write-Host ">>> Launching Far Meridian on Steam Deck (Ctrl+C to detach SSH)..." -ForegroundColor Yellow
    & ssh -t $Target "DISPLAY=:0 '$RemoteGameDir/FarMeridian.sh'"
}

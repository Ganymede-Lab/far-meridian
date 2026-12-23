<#
.SYNOPSIS
  One-command build, upload, install & optional launch for Far Meridian on ROCKNIX (Retroid Pocket 6).

.EXAMPLES
  .\deploy_rocknix.ps1 -HostAddr 192.168.68.XX           # First time: saves IP, uploads & installs
  .\deploy_rocknix.ps1 -SetupKey                         # Install SSH key once -> passwordless deploys forever!
  .\deploy_rocknix.ps1                                   # Upload current dist/rocknix build & chmod +x
  .\deploy_rocknix.ps1 -Build                            # Re-export from Godot 4.7.2 Mono, then upload & install
  .\deploy_rocknix.ps1 -Build -Launch                    # Build, upload, install, AND test-launch on Retroid screen!
  .\deploy_rocknix.ps1 -Logs                             # View the last 40 lines of far_meridian.log from ROCKNIX
#>
param(
    [string]$HostAddr = "",
    [string]$User = "root",
    [string]$RemotePortsDir = "/storage/roms/ports",
    [switch]$Build,
    [switch]$Launch,
    [switch]$SetupKey,
    [switch]$Logs
)

$ErrorActionPreference = "Stop"
$RepoRoot   = $PSScriptRoot
$ConfigPath = Join-Path $RepoRoot ".rocknix_target.json"
$DistDir    = Join-Path $RepoRoot "dist\rocknix"
$BinPath    = Join-Path $DistDir  "far_meridian\FarMeridian.arm64"
$ShPath     = Join-Path $DistDir  "FarMeridian.sh"
$GodotExe   = "C:\Users\Kevin\OneDrive\Desktop\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe"
$ClientDir  = Join-Path $RepoRoot "client"

# 1. Load or save target ROCKNIX host IP/hostname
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
    $HostAddr = Read-Host "Enter your Retroid Pocket 6 ROCKNIX IP or hostname (e.g. 192.168.68.XX or rocknix.local)"
    $HostAddr = $HostAddr.Trim()
}
if ([string]::IsNullOrWhiteSpace($HostAddr)) {
    throw "No ROCKNIX host address provided."
}

@{ host = $HostAddr; user = $User } | ConvertTo-Json | Set-Content -Path $ConfigPath -Encoding UTF8
$Target = "$User@$HostAddr"
Write-Host ">>> ROCKNIX Target: $Target (saved to .rocknix_target.json)" -ForegroundColor Cyan

# 2. Optional: one-time SSH key setup for passwordless deploys
if ($SetupKey) {
    $sshDir = Join-Path $env:USERPROFILE ".ssh"
    $keyPath = Join-Path $sshDir "id_ed25519"
    $pubPath = "$keyPath.pub"
    if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }
    if (-not (Test-Path $pubPath)) {
        Write-Host ">>> Generating new ed25519 SSH key..." -ForegroundColor Yellow
        & ssh-keygen -t ed25519 -f $keyPath -N '""' -C "far-meridian-rocknix"
        if ($LASTEXITCODE -ne 0) { throw "ssh-keygen failed." }
    }
    $pubKey = (Get-Content $pubPath -Raw).Trim()
    Write-Host ">>> Installing SSH public key on $Target (enter ROCKNIX password one last time)..." -ForegroundColor Yellow
    $remoteKeyCmd = "mkdir -p /storage/.ssh && chmod 700 /storage/.ssh && grep -qxF '$pubKey' /storage/.ssh/authorized_keys 2>/dev/null || echo '$pubKey' >> /storage/.ssh/authorized_keys && chmod 600 /storage/.ssh/authorized_keys && echo SSH_KEY_INSTALLED"
    & ssh $Target $remoteKeyCmd
    if ($LASTEXITCODE -ne 0) { throw "Failed to install SSH key on $Target." }
    Write-Host ">>> Passwordless SSH ready!" -ForegroundColor Green
    if (-not $Build -and -not $Launch -and -not $Logs) { return }
}

# 3. Optional: just pull recent launch log from ROCKNIX
if ($Logs) {
    Write-Host ">>> Fetching far_meridian.log from $Target..." -ForegroundColor Cyan
    & ssh $Target "tail -n 60 '$RemotePortsDir/far_meridian/far_meridian.log' 2>/dev/null || echo 'No log file found yet.'"
    return
}

# 4. Optional: fresh headless Godot ARM64 export before upload
if ($Build) {
    if (-not (Test-Path $GodotExe)) {
        throw "Godot 4.7.2 Mono console binary not found at: $GodotExe"
    }
    Write-Host ">>> Exporting fresh ROCKNIX / Linux ARM64 build..." -ForegroundColor Yellow
    New-Item -ItemType Directory -Force -Path (Split-Path $BinPath -Parent) | Out-Null
    & $GodotExe --headless --path $ClientDir --export-release "ROCKNIX / Linux ARM64" $BinPath
    if ($LASTEXITCODE -ne 0) { throw "Godot ARM64 export failed (exit $LASTEXITCODE)." }
    Write-Host ">>> Export succeeded!" -ForegroundColor Green
}

# 5. Sanity-check local build files & LF endings on FarMeridian.sh
if (-not (Test-Path $BinPath)) { throw "Missing ARM64 binary: $BinPath (run with -Build first)" }
if (-not (Test-Path $ShPath))  { throw "Missing launcher script: $ShPath" }

$shBytes = [System.IO.File]::ReadAllBytes($ShPath)
if ($shBytes -contains 13) {
    Write-Host ">>> Normalizing FarMeridian.sh to Unix LF line endings..." -ForegroundColor Yellow
    $lfText = ([System.Text.Encoding]::UTF8.GetString($shBytes) -replace "`r`n", "`n")
    [System.IO.File]::WriteAllBytes($ShPath, [System.Text.Encoding]::UTF8.GetBytes($lfText))
}

# 6. Single-connection compressed binary upload + chmod + cleanup (NO zip/README clutter!)
$binSizeMB = [math]::Round((Get-Item $BinPath).Length / 1MB, 1)
Write-Host ">>> Streaming FarMeridian.sh + FarMeridian.arm64 ($binSizeMB MB, gzip-compressed) to ${Target}:${RemotePortsDir}..." -ForegroundColor Cyan

$remoteInstall = "mkdir -p '$RemotePortsDir/far_meridian' && tar -xzf - -C '$RemotePortsDir' && chmod +x '$RemotePortsDir/FarMeridian.sh' '$RemotePortsDir/far_meridian/FarMeridian.arm64' && rm -f '$RemotePortsDir/FarMeridian_ROCKNIX_ARM64.zip' '$RemotePortsDir/README_ROCKNIX.txt' && ls -lh '$RemotePortsDir/FarMeridian.sh' '$RemotePortsDir/far_meridian/FarMeridian.arm64'"

# Use cmd.exe pipe so Windows PowerShell 5.1 does not corrupt binary gzip stdout!
$cmdLine = "tar -C `"$DistDir`" -czf - FarMeridian.sh far_meridian/FarMeridian.arm64 | ssh `"$Target`" `"$remoteInstall`""
& cmd.exe /c $cmdLine
if ($LASTEXITCODE -ne 0) {
    throw "Deploy failed (exit $LASTEXITCODE). Check Wi-Fi, ROCKNIX SSH enabled, and IP ($HostAddr)."
}

Write-Host ">>> Deployed & permissions set cleanly on $Target!" -ForegroundColor Green

# 7. Optional: test-launch directly on the Retroid Pocket 6 Wayland display
if ($Launch) {
    Write-Host ">>> Launching Far Meridian on Retroid Pocket 6 display (Ctrl+C to detach SSH)..." -ForegroundColor Yellow
    $remoteLaunch = "export XDG_RUNTIME_DIR=/run/0-runtime-dir; export WAYLAND_DISPLAY=`$(ls /run/0-runtime-dir 2>/dev/null | grep -E '^wayland-[0-9]+$' | head -n 1); [ -z `"`$WAYLAND_DISPLAY`" ] && export WAYLAND_DISPLAY=wayland-1; echo `"Using WAYLAND_DISPLAY=`$WAYLAND_DISPLAY`"; '$RemotePortsDir/FarMeridian.sh'"
    & ssh -t $Target $remoteLaunch
}

param(
    # Report only; never fail. start-fastapi.ps1 uses this so a warning cannot block development.
    [switch]$WarnOnly,
    [int]$WarnFreeGB = 100,
    [int]$CriticalFreeGB = 30,
    [int]$BackupMaxAgeDays = 7,
    [string]$MirrorDir = $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AcademyLearningOps\backups' } else { '' })
)
# Three checks that guard against the 2026-12-19 Docker data-disk loss
# (docs/troubleshooting/docker-data-disk-corruption-2026-12.md):
#   1. free space on the drive that holds Docker's data disk (docker_data.vhdx grows as it is written;
#      on a full host drive the writes inside it can be lost and the ext4 inside corrupts)
#   2. age of the newest development database dump in data/backups/
#   3. mirror copy of the newest dump in the secondary backup folder ($MirrorDir)
# Read-only: it changes nothing and prints no secrets.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$level = 0   # 0 ok, 1 warn, 2 critical

function Report([string]$tag, [string]$text) { Write-Host ('[{0}] {1}' -f $tag, $text) }

# --- 1. Docker data drive
$dataDir = $null
try {
    $settings = Join-Path $env:APPDATA 'Docker\settings-store.json'
    if (Test-Path -LiteralPath $settings) { $dataDir = (Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json).CustomWslDistroDir }
} catch { }
if (-not $dataDir) { $dataDir = Join-Path $env:LOCALAPPDATA 'Docker\wsl' }   # Docker Desktop's default
$letter = (Split-Path -Qualifier $dataDir).TrimEnd(':')
$drive = Get-PSDrive -Name $letter -ErrorAction SilentlyContinue
if (-not $drive) {
    Report 'WARN' "Docker data folder $dataDir is on a drive that is not connected."
    $level = [Math]::Max($level, 1)
}
else {
    $freeGB = [math]::Round($drive.Free / 1GB, 1)
    $vhdx = Get-ChildItem -LiteralPath $dataDir -Recurse -File -Filter 'docker_data*.vhdx' -ErrorAction SilentlyContinue | Select-Object -First 1
    $vhdxText = if ($vhdx) { ', docker_data.vhdx {0} GB' -f [math]::Round($vhdx.Length / 1GB, 1) } else { '' }
    if ($freeGB -lt $CriticalFreeGB) {
        Report 'CRITICAL' ("{0}: has {1} GB free (< {2} GB){3}. Free space before using Docker: a full drive can corrupt its data disk." -f $letter, $freeGB, $CriticalFreeGB, $vhdxText)
        $level = 2
    }
    elseif ($freeGB -lt $WarnFreeGB) {
        Report 'WARN' ("{0}: has {1} GB free (< {2} GB){3}." -f $letter, $freeGB, $WarnFreeGB, $vhdxText)
        $level = [Math]::Max($level, 1)
    }
    else {
        Report 'OK' ("{0}: has {1} GB free{2}." -f $letter, $freeGB, $vhdxText)
    }
}

# --- 2. Newest development database dump
$backupDir = Join-Path $root 'data\backups'
$newest = Get-ChildItem -LiteralPath $backupDir -File -Filter 'academy_learningops_dev_*.dump' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if (-not $newest) {
    Report 'WARN' 'No development database dump found in data/backups/. Run .\scripts\backup-dev-db.ps1'
    $level = [Math]::Max($level, 1)
}
else {
    $age = [math]::Floor(((Get-Date) - $newest.LastWriteTime).TotalDays)
    if ($age -gt $BackupMaxAgeDays) {
        Report 'WARN' ("Newest dev DB dump is {0} days old (> {1}): {2}. Run .\scripts\backup-dev-db.ps1" -f $age, $BackupMaxAgeDays, $newest.Name)
        $level = [Math]::Max($level, 1)
    }
    else {
        Report 'OK' ("Newest dev DB dump is {0} day(s) old: {1}" -f $age, $newest.Name)
    }
}

# --- 3. Mirror copy of newest development database dump
if (-not $newest) {
    Report 'WARN' 'Cannot verify backup mirror: no development database dump in data/backups/.'
    $level = [Math]::Max($level, 1)
}
elseif ([string]::IsNullOrWhiteSpace($MirrorDir) -or -not (Test-Path -LiteralPath $MirrorDir)) {
    Report 'WARN' ("Backup mirror folder does not exist (missing copy of {0}). Run .\scripts\backup-dev-db.ps1" -f $newest.Name)
    $level = [Math]::Max($level, 1)
}
elseif (Test-Path -LiteralPath (Join-Path $MirrorDir $newest.Name)) {
    Report 'OK' ("Backup mirror has copy of newest dump: {0}" -f $newest.Name)
}
else {
    Report 'WARN' ("Backup mirror is missing newest dump: {0}. Run .\scripts\backup-dev-db.ps1" -f $newest.Name)
    $level = [Math]::Max($level, 1)
}

if (-not $WarnOnly -and $level -ge 2) { exit 2 }

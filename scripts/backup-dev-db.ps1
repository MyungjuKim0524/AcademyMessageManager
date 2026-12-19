param(
    # Part of the file name: academy_learningops_dev_<Label>_<timestamp>.dump
    [ValidatePattern('^[A-Za-z0-9_]+$')]
    [string]$Label = 'auto',
    # Only dumps labelled `auto` are rotated; every other label (before_migration, manual, ...) is kept.
    [int]$KeepAuto = 8
)
# Dumps the DEVELOPMENT database to data/backups/ (Git-ignored) and verifies the dump. Lesson of the
# 2026-12-19 Docker data-disk loss (docs/troubleshooting/docker-data-disk-corruption-2026-12.md): the
# dev database lived only in one Docker volume and the newest dump was four weeks old.
#
# Same container identity checks as migrate-dev-db.ps1; the password is never used or printed
# (pg_dump runs inside the container over its local socket).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$container = 'academy-learningops-postgres-dev'
$backupDir = Join-Path $root 'data\backups'

$inspectJson = cmd /c "docker inspect $container 2>&1"
if ($LASTEXITCODE -ne 0) { throw 'Development PostgreSQL container is unavailable (is Docker Desktop running?).' }
$inspect = (($inspectJson -join "`n") | ConvertFrom-Json)[0]
$binding = $inspect.HostConfig.PortBindings.'5432/tcp' | Select-Object -First 1
if ($inspect.Config.Labels.'academy.environment' -ne 'isolated-development' -or
    $inspect.State.Status -ne 'running' -or
    $binding.HostIp -ne '127.0.0.1' -or $binding.HostPort -ne '55431') {
    throw 'Development PostgreSQL container identity does not match the allowlist.'
}

New-Item -ItemType Directory -Force $backupDir | Out-Null
$name = 'academy_learningops_dev_{0}_{1}.dump' -f $Label, (Get-Date -Format 'yyyyMMdd-HHmmss')
$inContainer = "/tmp/$name"
$destination = Join-Path $backupDir $name

try {
    $out = cmd /c "docker exec $container pg_dump -U academy_dev -d academy_learningops_dev -Fc -f $inContainer 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "pg_dump failed: $($out -join ' ')" }

    $out = cmd /c "docker cp ${container}:$inContainer ""$destination"" 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "docker cp failed: $($out -join ' ')" }

    # Verify: the copy is byte-identical to what was dumped, and the archive is readable and holds data.
    $remoteHash = ((cmd /c "docker exec $container sha256sum $inContainer 2>&1") -split '\s+')[0]
    $localHash = (Get-FileHash $destination -Algorithm SHA256).Hash.ToLower()
    if ($remoteHash -ne $localHash) { throw 'Backup verification failed: copied file differs from the dump.' }

    $toc = cmd /c "docker exec $container pg_restore --list $inContainer 2>&1"
    if ($LASTEXITCODE -ne 0) { throw 'Backup verification failed: pg_restore cannot read the archive.' }
    $tables = @($toc | Select-String -SimpleMatch 'TABLE DATA').Count
    if ($tables -lt 1) { throw 'Backup verification failed: the archive contains no table data.' }
}
catch {
    Remove-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue  # never leave a bad backup behind
    throw
}
finally {
    cmd /c "docker exec $container rm -f $inContainer" | Out-Null
}

Write-Host ("Backup OK: {0} ({1:N0} bytes, {2} tables, sha256 {3}...)" -f $destination, (Get-Item $destination).Length, $tables, $localHash.Substring(0, 12))

if ($Label -eq 'auto') {
    $old = Get-ChildItem $backupDir -File -Filter 'academy_learningops_dev_auto_*.dump' |
        Sort-Object Name -Descending | Select-Object -Skip $KeepAuto
    foreach ($f in $old) { Remove-Item -LiteralPath $f.FullName -Force; Write-Host "Rotated out: $($f.Name)" }
}

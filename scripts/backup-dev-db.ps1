param(
    # Part of the file name: academy_learningops_dev_<Label>_<timestamp>.dump
    [ValidatePattern('^[A-Za-z0-9_]+$')]
    [string]$Label = 'auto',
    # Only dumps labelled `auto` are rotated; every other label (before_migration, manual, ...) is kept.
    [int]$KeepAuto = 8,
    # Secondary mirror directory on another physical drive (default: %LOCALAPPDATA%\AcademyLearningOps\backups).
    [string]$MirrorDir = $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AcademyLearningOps\backups' } else { '' }),
    [switch]$NoMirror
)
# Dumps the DEVELOPMENT database to data/backups/ (Git-ignored), verifies the dump, writes a content
# fingerprint manifest next to it, and mirrors both files to another drive. Lesson of the 2026-12-19
# Docker data-disk loss (docs/troubleshooting/docker-data-disk-corruption-2026-12.md): the dev database
# lived only in one Docker volume and the newest dump was four weeks old.
#
# Same container identity checks as migrate-dev-db.ps1; the password is never used or printed
# (pg_dump and psql run inside the container over its local socket).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$container = 'academy-learningops-postgres-dev'
$backupDir = Join-Path $root 'data\backups'
$fingerprintLib = Join-Path $PSScriptRoot 'db-fingerprint-lib.ps1'
$fingerprintSql = Join-Path $PSScriptRoot 'db-fingerprint.sql'

if (-not (Test-Path -LiteralPath $fingerprintLib)) { throw 'Missing scripts/db-fingerprint-lib.ps1.' }
if (-not (Test-Path -LiteralPath $fingerprintSql)) { throw 'Missing scripts/db-fingerprint.sql.' }
. $fingerprintLib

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
$manifestName = "$name.manifest.json"
$inContainer = "/tmp/$name"
$inContainerSql = "/tmp/$name.fingerprint.sql"
$destination = Join-Path $backupDir $name
$manifestDestination = Join-Path $backupDir $manifestName

try {
    $out = cmd /c "docker exec $container pg_dump -U academy_dev -d academy_learningops_dev -Fc -f $inContainer 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "pg_dump failed: $($out -join ' ')" }

    $out = cmd /c "docker cp ${container}:$inContainer ""$destination"" 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "docker cp failed: $($out -join ' ')" }

    # Verify: the copy is byte-identical to what was dumped, and the archive is readable and holds data.
    $remoteHash = ((cmd /c "docker exec $container sha256sum $inContainer 2>&1") -split '\s+')[0]
    $localHash = (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash.ToLower()
    if ($remoteHash -ne $localHash) { throw 'Backup verification failed: copied file differs from the dump.' }

    $toc = cmd /c "docker exec $container pg_restore --list $inContainer 2>&1"
    if ($LASTEXITCODE -ne 0) { throw 'Backup verification failed: pg_restore cannot read the archive.' }
    $tables = @($toc | Select-String -SimpleMatch 'TABLE DATA').Count
    if ($tables -lt 1) { throw 'Backup verification failed: the archive contains no table data.' }

    # Generate content fingerprint manifest (mandatory; failure invalidates the backup).
    $out = cmd /c "docker cp ""$fingerprintSql"" ${container}:$inContainerSql 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "Manifest generation failed (docker cp sql): $($out -join ' ')" }

    $fpOut = cmd /c "docker exec $container psql -U academy_dev -d academy_learningops_dev -At -v ON_ERROR_STOP=1 -f $inContainerSql 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "Manifest generation failed (psql): $($fpOut -join ' ')" }

    $fp = ConvertFrom-FingerprintLines -Lines $fpOut
    if ([string]::IsNullOrWhiteSpace($fp.server)) {
        throw 'Manifest generation failed: server_version is missing from fingerprint output.'
    }

    $orderedTables = [ordered]@{}
    foreach ($k in ($fp.tables.Keys | Sort-Object)) {
        $orderedTables[$k] = [int64]$fp.tables[$k]
    }
    $orderedConstraints = [ordered]@{}
    foreach ($k in ($fp.constraints.Keys | Sort-Object)) {
        $orderedConstraints[$k] = [int64]$fp.constraints[$k]
    }

    $dumpBytes = [int64](Get-Item -LiteralPath $destination).Length
    $manifestObj = [ordered]@{
        format_version  = 1
        created_utc     = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        dump_file       = $name
        dump_bytes      = $dumpBytes
        sha256          = $localHash
        server_version  = $fp.server
        alembic_version = $fp.alembic
        tables          = $orderedTables
        constraints     = $orderedConstraints
        extensions      = @($fp.extensions)
    }
    $manifestJson = $manifestObj | ConvertTo-Json -Depth 5
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($manifestDestination, ($manifestJson + "`n"), $utf8NoBom)
}
catch {
    Remove-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue  # never leave a bad backup behind
    Remove-Item -LiteralPath $manifestDestination -Force -ErrorAction SilentlyContinue
    throw
}
finally {
    cmd /c "docker exec $container rm -f $inContainer $inContainerSql" | Out-Null
}

# Mirror dump and manifest to secondary drive (non-fatal: warning only so pre-migration backup is not blocked).
$mirrorStatus = 'Mirror skipped (-NoMirror)'
if (-not $NoMirror) {
    if ([string]::IsNullOrWhiteSpace($MirrorDir)) {
        Write-Warning 'LOCALAPPDATA is empty; skipping backup mirror copy.'
        $mirrorStatus = 'MIRROR FAILED: LOCALAPPDATA is empty'
    }
    else {
        $mirrorDump = Join-Path $MirrorDir $name
        $mirrorManifest = Join-Path $MirrorDir $manifestName
        try {
            New-Item -ItemType Directory -Force -Path $MirrorDir | Out-Null
            Copy-Item -LiteralPath $destination -Destination $mirrorDump -Force
            Copy-Item -LiteralPath $manifestDestination -Destination $mirrorManifest -Force

            $mirrorDumpHash = (Get-FileHash -LiteralPath $mirrorDump -Algorithm SHA256).Hash.ToLower()
            if ($mirrorDumpHash -ne $localHash) {
                throw 'Mirror dump SHA-256 does not match the primary dump.'
            }
            $origManifestHash = (Get-FileHash -LiteralPath $manifestDestination -Algorithm SHA256).Hash.ToLower()
            $mirrorManifestHash = (Get-FileHash -LiteralPath $mirrorManifest -Algorithm SHA256).Hash.ToLower()
            if ($mirrorManifestHash -ne $origManifestHash) {
                throw 'Mirror manifest SHA-256 does not match the primary manifest.'
            }
            $mirrorStatus = "Mirror OK: $name"
        }
        catch {
            Remove-Item -LiteralPath $mirrorDump -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $mirrorManifest -Force -ErrorAction SilentlyContinue
            $reason = $_.Exception.Message
            Write-Warning "Backup mirror failed: $reason"
            $mirrorStatus = "MIRROR FAILED: $reason"
        }
    }
}

if ($Label -eq 'auto') {
    $old = Get-ChildItem -LiteralPath $backupDir -File -Filter 'academy_learningops_dev_auto_*.dump' |
        Sort-Object Name -Descending | Select-Object -Skip $KeepAuto
    foreach ($f in $old) {
        Remove-Item -LiteralPath $f.FullName -Force
        $pairManifest = "$($f.FullName).manifest.json"
        if (Test-Path -LiteralPath $pairManifest) {
            Remove-Item -LiteralPath $pairManifest -Force
        }
        Write-Host "Rotated out: $($f.Name)"
    }

    if (-not $NoMirror -and -not [string]::IsNullOrWhiteSpace($MirrorDir) -and (Test-Path -LiteralPath $MirrorDir)) {
        try {
            $oldMirror = Get-ChildItem -LiteralPath $MirrorDir -File -Filter 'academy_learningops_dev_auto_*.dump' |
                Sort-Object Name -Descending | Select-Object -Skip $KeepAuto
            foreach ($f in $oldMirror) {
                Remove-Item -LiteralPath $f.FullName -Force
                $pairManifest = "$($f.FullName).manifest.json"
                if (Test-Path -LiteralPath $pairManifest) {
                    Remove-Item -LiteralPath $pairManifest -Force
                }
                Write-Host "Rotated out (mirror): $($f.Name)"
            }
        }
        catch {
            Write-Warning "Mirror rotation failed: $($_.Exception.Message)"
        }
    }
}

Write-Host ("Backup OK: {0} ({1:N0} bytes, {2} tables, sha256 {3}...)" -f $destination, $dumpBytes, $tables, $localHash.Substring(0, 12))
Write-Host ("Manifest OK: {0} ({1} tables, alembic {2})" -f $manifestName, $fp.tables.Count, $fp.alembic)
Write-Host $mirrorStatus

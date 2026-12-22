param(
    [string]$DumpPath = '',
    [string]$ManifestPath = '',
    [string]$MirrorDir = $(if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'AcademyLearningOps\backups' } else { '' }),
    [string]$ReportPath = ''
)
# Restores a development DB dump into a disposable, unexposed PostgreSQL container (tmpfs only),
# verifies schema, fingerprint manifest, hash integrity, and Docker isolation (P1-P6), then stops
# the disposable container. Never touches dev (55431) or test (55432) containers or volumes.
#
# Exit codes:
#   0 = all checks passed (PASS)
#   1 = restore error or one or more checks failed (FAIL)
#   2 = precondition error; restore was not attempted
#   3 = restored, no check failed, but manifest was missing/unreadable (INCOMPLETE)
$ErrorActionPreference = 'Stop'

$totalSw = [System.Diagnostics.Stopwatch]::StartNew()
$root = Split-Path -Parent $PSScriptRoot
$backendDir = Join-Path $root 'backend'
$fingerprintLib = Join-Path $PSScriptRoot 'db-fingerprint-lib.ps1'
$fingerprintSql = Join-Path $PSScriptRoot 'db-fingerprint.sql'
$pythonExe = Join-Path $backendDir '.venv\Scripts\python.exe'
$alembicExe = Join-Path $backendDir '.venv\Scripts\alembic.exe'
$pgImage = 'postgres:17.6-alpine'

function Exit-Precondition([string]$Message) {
    Write-Host "PRECONDITION ERROR: $Message"
    exit 2
}

# --- 1. Preconditions: check dump file BEFORE any Docker invocation
if ([string]::IsNullOrWhiteSpace($DumpPath)) {
    if ([string]::IsNullOrWhiteSpace($MirrorDir) -or -not (Test-Path -LiteralPath $MirrorDir -PathType Container)) {
        Exit-Precondition 'No -DumpPath provided and mirror backup folder does not exist.'
    }
    $newestMirror = Get-ChildItem -LiteralPath $MirrorDir -File -Filter 'academy_learningops_dev_*.dump' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime, Name -Descending | Select-Object -First 1
    if (-not $newestMirror) {
        Exit-Precondition 'No academy_learningops_dev_*.dump found in mirror backup folder.'
    }
    $DumpPath = $newestMirror.FullName
}

if (-not (Test-Path -LiteralPath $DumpPath -PathType Leaf)) {
    Exit-Precondition 'Dump file does not exist.'
}
$dumpItem = Get-Item -LiteralPath $DumpPath
if ($dumpItem.Extension.ToLowerInvariant() -ne '.dump') {
    Exit-Precondition ("Dump file must have .dump extension (got '{0}')." -f $dumpItem.Extension)
}
if ($dumpItem.Length -le 0) {
    Exit-Precondition 'Dump file is empty (0 bytes).'
}

if (-not (Test-Path -LiteralPath $fingerprintLib -PathType Leaf)) {
    Exit-Precondition 'Missing scripts/db-fingerprint-lib.ps1.'
}
if (-not (Test-Path -LiteralPath $fingerprintSql -PathType Leaf)) {
    Exit-Precondition 'Missing scripts/db-fingerprint.sql.'
}
if (-not (Test-Path -LiteralPath $pythonExe -PathType Leaf)) {
    Exit-Precondition 'Missing backend/.venv/Scripts/python.exe.'
}
if (-not (Test-Path -LiteralPath $alembicExe -PathType Leaf)) {
    Exit-Precondition 'Missing backend/.venv/Scripts/alembic.exe.'
}

# Docker preconditions (never pull images)
$dockerInfoOut = cmd /c "docker info --format ""{{.ServerVersion}}"" 2>&1"
if ($LASTEXITCODE -ne 0) {
    Exit-Precondition ("Docker daemon is unavailable: {0}" -f (($dockerInfoOut -join ' ').Trim()))
}
$imageOut = cmd /c "docker image inspect --format ""{{.Id}}"" $pgImage 2>&1"
if ($LASTEXITCODE -ne 0) {
    Exit-Precondition ("Required Docker image '{0}' is not present locally (pulling is forbidden)." -f $pgImage)
}

. $fingerprintLib

$dumpFileName = $dumpItem.Name
$dumpBytes = [int64]$dumpItem.Length
$resolvedDumpPath = $dumpItem.FullName

if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
    $ManifestPath = "$resolvedDumpPath.manifest.json"
}
if ([string]::IsNullOrWhiteSpace($ReportPath)) {
    # data/backups/ is Git-ignored; not .dev-data/, which agents must not read (AGENTS.md section 1).
    $reportDirDefault = Join-Path $root 'data\backups\restore-drill'
    $ReportPath = Join-Path $reportDirDefault ("drill-{0}.json" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
}

# Read manifest if present (missing or unreadable is NOT a precondition error; leads to NOT_COMPARED / exit 3)
$manifest = $null
$manifestIssue = ''
if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
    $manifestIssue = 'manifest file not found'
}
else {
    try {
        $rawManifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8
        $parsedManifest = $rawManifest | ConvertFrom-Json
        $missingFields = @()
        foreach ($reqField in @('sha256', 'alembic_version', 'tables', 'constraints', 'extensions')) {
            if ($null -eq $parsedManifest.PSObject.Properties[$reqField]) {
                $missingFields += $reqField
            }
        }
        if ($missingFields.Count -gt 0) {
            $manifestIssue = 'manifest missing required fields: ' + ($missingFields -join ', ')
        }
        elseif ([string]::IsNullOrWhiteSpace([string]$parsedManifest.alembic_version) -or
                [string]::IsNullOrWhiteSpace([string]$parsedManifest.sha256)) {
            $manifestIssue = 'manifest has empty sha256 or alembic_version'
        }
        else {
            $manifest = $parsedManifest
        }
    }
    catch {
        $manifestIssue = 'manifest unreadable: ' + $_.Exception.Message
    }
}

function Get-DockerSnapshot {
    $devOut = cmd /c "docker inspect --format ""{{.Id}}|{{.State.Status}}|{{.State.StartedAt}}"" academy-learningops-postgres-dev 2>&1"
    $devInfo = if ($LASTEXITCODE -eq 0) { ($devOut -join '').Trim() } else { 'absent' }

    $testOut = cmd /c "docker inspect --format ""{{.Id}}|{{.State.Status}}|{{.State.StartedAt}}"" academy-learningops-postgres-test 2>&1"
    $testInfo = if ($LASTEXITCODE -eq 0) { ($testOut -join '').Trim() } else { 'absent' }

    $volOut = cmd /c "docker volume ls --format ""{{.Name}}"" 2>&1"
    if ($LASTEXITCODE -ne 0) { throw ("docker volume ls failed: {0}" -f ($volOut -join ' ')) }
    $volumes = @($volOut | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' } | Sort-Object)

    $psOut = cmd /c "docker ps -a --format ""{{.Names}}"" 2>&1"
    if ($LASTEXITCODE -ne 0) { throw ("docker ps -a failed: {0}" -f ($psOut -join ' ')) }
    $allNames = @($psOut | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' })
    $otherContainers = @($allNames | Where-Object { $_ -notlike 'academy-restore-drill-*' } | Sort-Object)
    $drillContainers = @($allNames | Where-Object { $_ -like 'academy-restore-drill-*' } | Sort-Object)

    return @{
        dev             = $devInfo
        test            = $testInfo
        volumes         = $volumes
        containers      = $otherContainers
        drillContainers = $drillContainers
    }
}

# --- 2. Pre-snapshot (read-only)
$preSnapshot = Get-DockerSnapshot

# Prepare check results map
$checkMap = [ordered]@{
    P1 = [ordered]@{ id = 'P1'; status = 'FAIL'; detail = 'Not evaluated (FAIL)' }
    P2 = [ordered]@{ id = 'P2'; status = 'FAIL'; detail = 'Not evaluated (FAIL)' }
    P3 = [ordered]@{ id = 'P3'; status = 'FAIL'; detail = 'Not evaluated (FAIL)' }
    P4 = [ordered]@{ id = 'P4'; status = 'FAIL'; detail = 'Not evaluated (FAIL)' }
    P5 = [ordered]@{ id = 'P5'; status = 'FAIL'; detail = 'Not evaluated (FAIL)' }
    P6 = [ordered]@{ id = 'P6'; status = 'FAIL'; detail = 'Not evaluated (FAIL)' }
}

function Set-Check([string]$Id, [string]$Status, [string]$Detail) {
    $checkMap[$Id].status = $Status
    $checkMap[$Id].detail = $Detail
}

$drillContainer = 'academy-restore-drill-' + (Get-Date -Format 'yyyyMMddHHmmss')
$containerStarted = $false
$restoreOk = $false
$fatalError = ''
$pgRestoreSeconds = $null
$repoHead = ''
$headRelation = 'UNKNOWN'
$inContainerDump = "/tmp/$dumpFileName"
$inContainerSql = '/tmp/db-fingerprint.sql'

# Generate random per-run password (never printed or saved)
$rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
$pwBytes = New-Object byte[] 24
$rng.GetBytes($pwBytes)
$rng.Dispose()
$drillPassword = [System.BitConverter]::ToString($pwBytes).Replace('-', '').ToLowerInvariant()

try {
    # --- 3. Launch disposable container (no published port, tmpfs data dir)
    $env:POSTGRES_PASSWORD = $drillPassword
    try {
        $runOut = cmd /c "docker run -d --rm --name $drillContainer --label academy.environment=restore-drill -e POSTGRES_USER=academy_dev -e POSTGRES_DB=academy_learningops_dev -e POSTGRES_PASSWORD --tmpfs /var/lib/postgresql/data $pgImage 2>&1"
        $runExit = $LASTEXITCODE
    }
    finally {
        Remove-Item Env:POSTGRES_PASSWORD -ErrorAction SilentlyContinue
        $drillPassword = $null
        $pwBytes = $null
    }
    if ($runExit -ne 0) {
        throw ("Failed to start disposable container: {0}" -f (($runOut -join ' ').Trim()))
    }
    $containerStarted = $true

    # Wait for init completion, then pg_isready + SELECT 1 (max 60s)
    $readySw = [System.Diagnostics.Stopwatch]::StartNew()
    $initDone = $false
    $dbReady = $false
    while ($readySw.Elapsed.TotalSeconds -lt 60) {
        if (-not $initDone) {
            $logOut = cmd /c "docker logs $drillContainer 2>&1"
            if (($logOut -join "`n") -match 'PostgreSQL init process complete') {
                $initDone = $true
            }
        }
        if ($initDone) {
            $null = cmd /c "docker exec $drillContainer pg_isready -U academy_dev -d academy_learningops_dev 2>&1"
            if ($LASTEXITCODE -eq 0) {
                $selOut = cmd /c "docker exec $drillContainer psql -U academy_dev -d academy_learningops_dev -At -c ""SELECT 1"" 2>&1"
                if ($LASTEXITCODE -eq 0 -and (($selOut -join '').Trim() -eq '1')) {
                    $dbReady = $true
                    break
                }
            }
        }
        Start-Sleep -Milliseconds 500
    }
    $readySw.Stop()
    if (-not $dbReady) {
        throw 'Disposable PostgreSQL container did not become ready within 60 seconds.'
    }

    # --- 4. Copy dump into container and verify SHA-256 (P5)
    $hostHash = (Get-FileHash -LiteralPath $resolvedDumpPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $cpOut = cmd /c "docker cp ""$resolvedDumpPath"" ${drillContainer}:$inContainerDump 2>&1"
    if ($LASTEXITCODE -ne 0) {
        Set-Check 'P5' 'FAIL' ("docker cp dump failed: {0}" -f (($cpOut -join ' ').Trim()))
        throw ("docker cp dump failed: {0}" -f (($cpOut -join ' ').Trim()))
    }

    $remoteHashOut = cmd /c "docker exec $drillContainer sha256sum $inContainerDump 2>&1"
    if ($LASTEXITCODE -ne 0) {
        Set-Check 'P5' 'FAIL' ("sha256sum in container failed: {0}" -f (($remoteHashOut -join ' ').Trim()))
        throw ("sha256sum in container failed: {0}" -f (($remoteHashOut -join ' ').Trim()))
    }
    $remoteHash = ((($remoteHashOut -join ' ').Trim()) -split '\s+')[0].ToLowerInvariant()
    if ($hostHash -cne $remoteHash) {
        Set-Check 'P5' 'FAIL' ("host sha256 ({0}...) != container sha256 ({1}...)" -f $hostHash.Substring(0, 12), $remoteHash.Substring(0, [Math]::Min(12, $remoteHash.Length)))
    }
    elseif ($null -ne $manifest) {
        $manifestHash = ([string]$manifest.sha256).Trim().ToLowerInvariant()
        if ($hostHash -cne $manifestHash) {
            Set-Check 'P5' 'FAIL' ("dump sha256 ({0}...) != manifest sha256 ({1}...)" -f $hostHash.Substring(0, 12), $manifestHash.Substring(0, [Math]::Min(12, $manifestHash.Length)))
        }
        else {
            Set-Check 'P5' 'PASS' ("sha256 {0}... matches host, container, and manifest" -f $hostHash.Substring(0, 12))
        }
    }
    else {
        Set-Check 'P5' 'PASS' ("sha256 {0}... matches host and container (no manifest)" -f $hostHash.Substring(0, 12))
    }

    # --- 5. pg_restore (timed)
    $restoreSw = [System.Diagnostics.Stopwatch]::StartNew()
    $restoreOut = cmd /c "docker exec $drillContainer pg_restore -U academy_dev -d academy_learningops_dev --exit-on-error $inContainerDump 2>&1"
    $restoreExit = $LASTEXITCODE
    $restoreSw.Stop()
    $pgRestoreSeconds = [math]::Round($restoreSw.Elapsed.TotalSeconds, 3)

    if ($restoreExit -ne 0) {
        $restoreErr = (($restoreOut -join ' ').Trim())
        if ($restoreErr.Length -gt 240) { $restoreErr = $restoreErr.Substring(0, 240) + '...' }
        $failDetail = "Not evaluated (FAIL): pg_restore failed (exit $restoreExit): $restoreErr"
        Set-Check 'P1' 'FAIL' $failDetail
        Set-Check 'P2' 'FAIL' $failDetail
        Set-Check 'P3' 'FAIL' $failDetail
        Set-Check 'P4' 'FAIL' $failDetail
        $fatalError = "pg_restore failed with exit code $restoreExit"
    }
    else {
        $restoreOk = $true

        # --- 6. Fingerprint measurement
        $cpSqlOut = cmd /c "docker cp ""$fingerprintSql"" ${drillContainer}:$inContainerSql 2>&1"
        if ($LASTEXITCODE -ne 0) {
            throw ("docker cp db-fingerprint.sql failed: {0}" -f (($cpSqlOut -join ' ').Trim()))
        }
        $fpOut = cmd /c "docker exec $drillContainer psql -U academy_dev -d academy_learningops_dev -At -v ON_ERROR_STOP=1 -f $inContainerSql 2>&1"
        if ($LASTEXITCODE -ne 0) {
            throw ("Fingerprint psql query failed: {0}" -f (($fpOut -join ' ').Trim()))
        }
        $actualFp = ConvertFrom-FingerprintLines -Lines $fpOut

        # Read repo alembic head and EXPECTED_TABLES from backend/.venv
        $expectedTablesOk = $false
        $expectedTables = @()
        $expectedTablesErr = ''
        Push-Location $backendDir
        try {
            $headsOut = cmd /c ".venv\Scripts\alembic.exe heads 2>&1"
            if ($LASTEXITCODE -eq 0) {
                $firstHeadLine = ($headsOut | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' } | Select-Object -First 1)
                if ($firstHeadLine) {
                    $repoHead = ($firstHeadLine -split '\s+')[0]
                }
            }

            $pyOut = cmd /c ".venv\Scripts\python.exe -c ""from app.db.schema import EXPECTED_TABLES; print('\n'.join(sorted(EXPECTED_TABLES)))"" 2>&1"
            if ($LASTEXITCODE -eq 0) {
                $expectedTables = @($pyOut | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -ne '' } | Sort-Object)
                if ($expectedTables.Count -gt 0) {
                    $expectedTablesOk = $true
                }
                else {
                    $expectedTablesErr = 'EXPECTED_TABLES returned empty list'
                }
            }
            else {
                $expectedTablesErr = ($pyOut -join ' ').Trim()
            }
        }
        finally {
            Pop-Location
        }

        if (-not [string]::IsNullOrWhiteSpace($repoHead)) {
            $headRelation = if ($actualFp.alembic -ceq $repoHead) { 'AT_HEAD' } else { 'BEHIND' }
        }

        # --- 7. Evaluate P1..P4
        $cmp = $null
        if ($null -ne $manifest) {
            $cmp = Compare-Fingerprint -Expected $manifest -Actual $actualFp
        }

        # P1: alembic version
        if ($null -eq $manifest) {
            Set-Check 'P1' 'NOT_COMPARED' ("No manifest ({0}); restored alembic={1} (repo_head={2}, {3})" -f $manifestIssue, $actualFp.alembic, $repoHead, $headRelation)
        }
        elseif ($actualFp.alembic -ceq ([string]$manifest.alembic_version)) {
            Set-Check 'P1' 'PASS' ("alembic={0} matches manifest (repo_head={1}, {2})" -f $actualFp.alembic, $repoHead, $headRelation)
        }
        else {
            Set-Check 'P1' 'FAIL' ("alembic expected {0}, actual {1} (repo_head={2}, {3})" -f $manifest.alembic_version, $actualFp.alembic, $repoHead, $headRelation)
        }

        # P2: public tables minus alembic_version == EXPECTED_TABLES
        if (-not $expectedTablesOk) {
            Set-Check 'P2' 'FAIL' ("Could not load EXPECTED_TABLES: {0}" -f $expectedTablesErr)
        }
        else {
            $actualPublicTables = @($actualFp.tables.Keys | Where-Object { $_ -cne 'alembic_version' } | Sort-Object)
            $missingTables = @($expectedTables | Where-Object { $actualPublicTables -notcontains $_ })
            $extraTables = @($actualPublicTables | Where-Object { $expectedTables -notcontains $_ })
            if ($missingTables.Count -eq 0 -and $extraTables.Count -eq 0) {
                Set-Check 'P2' 'PASS' ("{0} public tables match EXPECTED_TABLES" -f $actualPublicTables.Count)
            }
            else {
                $parts = @()
                if ($missingTables.Count -gt 0) { $parts += ('missing=' + ($missingTables -join ',')) }
                if ($extraTables.Count -gt 0) { $parts += ('unexpected=' + ($extraTables -join ',')) }
                Set-Check 'P2' 'FAIL' ($parts -join '; ')
            }
        }

        # P3: table row counts
        if ($null -eq $manifest) {
            Set-Check 'P3' 'NOT_COMPARED' ("No manifest ({0}); {1} tables present" -f $manifestIssue, $actualFp.tables.Count)
        }
        else {
            $tableDiffs = @($cmp.differences | Where-Object { $_ -like 'table *' })
            if ($tableDiffs.Count -eq 0) {
                Set-Check 'P3' 'PASS' ("All {0} table row counts match manifest" -f $actualFp.tables.Count)
            }
            else {
                Set-Check 'P3' 'FAIL' ($tableDiffs -join '; ')
            }
        }

        # P4: constraint counts + btree_gist extension
        $hasBtreeGist = ($actualFp.extensions -contains 'btree_gist')
        if ($null -eq $manifest) {
            if (-not $hasBtreeGist) {
                Set-Check 'P4' 'FAIL' ("btree_gist extension is missing (no manifest: {0})" -f $manifestIssue)
            }
            else {
                Set-Check 'P4' 'NOT_COMPARED' ("No manifest ({0}); btree_gist extension present" -f $manifestIssue)
            }
        }
        else {
            $p4Issues = @()
            $constraintDiffs = @($cmp.differences | Where-Object { $_ -like 'constraint *' })
            $extensionDiffs = @($cmp.differences | Where-Object { $_ -like 'extension *' })
            if ($constraintDiffs.Count -gt 0) { $p4Issues += $constraintDiffs }
            if ($extensionDiffs.Count -gt 0) { $p4Issues += $extensionDiffs }
            if (-not $hasBtreeGist) { $p4Issues += 'extension btree_gist: missing' }
            if ($p4Issues.Count -eq 0) {
                Set-Check 'P4' 'PASS' 'Constraint counts and extensions match manifest; btree_gist present'
            }
            else {
                Set-Check 'P4' 'FAIL' ($p4Issues -join '; ')
            }
        }
    }
}
catch {
    $fatalError = $_.Exception.Message
    foreach ($id in @('P1', 'P2', 'P3', 'P4', 'P5')) {
        if ($checkMap[$id].detail -eq 'Not evaluated (FAIL)') {
            Set-Check $id 'FAIL' ("Not evaluated (FAIL): {0}" -f $fatalError)
        }
    }
}
finally {
    Remove-Item Env:POSTGRES_PASSWORD -ErrorAction SilentlyContinue
    $drillPassword = $null

    # --- 8. Cleanup: docker stop only (--rm removes the container automatically)
    if ($containerStarted) {
        $null = cmd /c "docker stop $drillContainer 2>&1"
    }

    # Wait briefly for --rm auto-removal to complete
    $remDrill = @()
    for ($i = 0; $i -lt 20; $i++) {
        $remOut = cmd /c "docker ps -a --filter ""name=academy-restore-drill"" --format ""{{.Names}}"" 2>&1"
        if ($LASTEXITCODE -eq 0) {
            $remDrill = @($remOut | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -like 'academy-restore-drill-*' })
            if ($remDrill.Count -eq 0) { break }
        }
        Start-Sleep -Milliseconds 500
    }

    if ($remDrill.Count -gt 0) {
        Write-Host '================================================================'
        Write-Host 'WARNING: DISPOSABLE RESTORE DRILL CONTAINER STILL EXISTS!'
        foreach ($remName in $remDrill) {
            Write-Host ("CONTAINER NAME : {0}" -f $remName)
            Write-Host ("MANUAL CLEANUP : docker stop {0}" -f $remName)
        }
        Write-Host '================================================================'
    }
}

# --- Evaluate P6 after cleanup
try {
    $postSnapshot = Get-DockerSnapshot
    $p6Diffs = @()
    if ($preSnapshot.dev -cne $postSnapshot.dev) {
        $p6Diffs += ("dev container changed: '{0}' -> '{1}'" -f $preSnapshot.dev, $postSnapshot.dev)
    }
    if ($preSnapshot.test -cne $postSnapshot.test) {
        $p6Diffs += ("test container changed: '{0}' -> '{1}'" -f $preSnapshot.test, $postSnapshot.test)
    }
    if (($preSnapshot.volumes -join "`n") -cne ($postSnapshot.volumes -join "`n")) {
        $p6Diffs += 'docker volume list changed'
    }
    if (($preSnapshot.containers -join "`n") -cne ($postSnapshot.containers -join "`n")) {
        $p6Diffs += 'docker container list changed'
    }
    if ($postSnapshot.drillContainers.Count -gt 0) {
        $p6Diffs += ('remaining drill containers: ' + ($postSnapshot.drillContainers -join ', '))
    }

    if ($p6Diffs.Count -eq 0) {
        Set-Check 'P6' 'PASS' 'Dev/test containers, volumes, and container list unchanged; no drill containers remain'
    }
    else {
        Set-Check 'P6' 'FAIL' ($p6Diffs -join '; ')
    }
}
catch {
    Set-Check 'P6' 'FAIL' ("Post-cleanup Docker snapshot failed: {0}" -f $_.Exception.Message)
}

$totalSw.Stop()
$totalSeconds = [math]::Round($totalSw.Elapsed.TotalSeconds, 3)

# --- 9. Determine result, write JSON report, and print summary
$checkList = @($checkMap.Values)
$hasFail = (@($checkList | Where-Object { $_.status -eq 'FAIL' }).Count -gt 0) -or (-not $restoreOk) -or (-not [string]::IsNullOrWhiteSpace($fatalError))
$hasNotCompared = (@($checkList | Where-Object { $_.status -eq 'NOT_COMPARED' }).Count -gt 0)

if ($hasFail) {
    $overallResult = 'FAIL'
    $exitCode = 1
}
elseif ($hasNotCompared) {
    $overallResult = 'INCOMPLETE'
    $exitCode = 3
}
else {
    $overallResult = 'PASS'
    $exitCode = 0
}

$reportObj = [ordered]@{
    format_version   = 1
    executed_utc     = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    dump_file        = $dumpFileName
    manifest_present = ($null -ne $manifest)
    result           = $overallResult
    exit_code        = $exitCode
    measurements     = [ordered]@{
        dump_bytes         = $dumpBytes
        pg_restore_seconds = $pgRestoreSeconds
        total_seconds      = $totalSeconds
    }
    repo_head        = $repoHead
    head_relation    = $headRelation
    checks           = $checkList
}

$reportParent = Split-Path -Parent $ReportPath
if (-not [string]::IsNullOrWhiteSpace($reportParent)) {
    New-Item -ItemType Directory -Force -Path $reportParent | Out-Null
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$reportJson = $reportObj | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText($ReportPath, ($reportJson + "`n"), $utf8NoBom)

Write-Host 'ID | RESULT | DETAIL'
foreach ($c in $checkList) {
    Write-Host ("{0} | {1} | {2}" -f $c.id, $c.status, $c.detail)
}
$pgRestoreDisplay = if ($null -ne $pgRestoreSeconds) { $pgRestoreSeconds } else { 'n/a' }
Write-Host ("Measurements: dump_bytes={0}, pg_restore_seconds={1}, total_seconds={2}" -f $dumpBytes, $pgRestoreDisplay, $totalSeconds)
$reportDisplay = if ($ReportPath.StartsWith($root + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
    $ReportPath.Substring($root.Length + 1)
} else {
    [System.IO.Path]::GetFileName($ReportPath)
}
Write-Host ("Report: {0}" -f $reportDisplay)
Write-Host ("RESULT: {0}" -f $overallResult)

exit $exitCode

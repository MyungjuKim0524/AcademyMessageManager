param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('api', 'seed-e2e', 'seed-benchmark', 'check-benchmark')]
    [string]$Task,
    # seed-benchmark / check-benchmark only: plan size (docs/BENCHMARK.md section 10). 0 = default 60 / 5.
    [int]$Students = 0,
    [int]$Classes = 0
)
# Runs one backend task against the ISOLATED TEST database (127.0.0.1:55432) for the observability
# experiment. Like scripts/start-fastapi.ps1 it reads the database credential from the running
# container, so no secret is written anywhere; unlike it, it targets the test container and
# refuses anything else.
#
#   api              uvicorn, one worker, 127.0.0.1:8000, ACADEMY_METRICS_ENABLED=1
#   seed-e2e         migrate + TRUNCATE every table + synthetic staff/classes/lessons (needs ACADEMY_E2E_PASSWORD)
#   seed-benchmark   the 60 benchmark students (the five classes must exist: prepare-benchmark-classes.js)
#   check-benchmark  read-only verification of the above
#   (both: -Students N -Classes C for a larger plan; those classes must exist too)
$ErrorActionPreference = 'Stop'
$planArgs = @()
if ($Students -gt 0) { $planArgs += @('--students', $Students) }
if ($Classes -gt 0) { $planArgs += @('--classes', $Classes) }
$root = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $root 'backend'
$container = 'academy-learningops-postgres-test'

# Fail closed, as in scripts/run-postgres-integration.ps1: the container must be exactly the test one.
$inspectJson = docker inspect $container
if ($LASTEXITCODE -ne 0 -or -not $inspectJson) { throw "'docker inspect $container' failed; is the test database running?" }
$inspected = @(($inspectJson -join "`n") | ConvertFrom-Json)
if ($inspected.Count -ne 1 -or $inspected[0].Name -ne "/$container") { throw "docker inspect did not return exactly $container." }
$labels = $inspected[0].Config.Labels
$binding = @($inspected[0].HostConfig.PortBindings.'5432/tcp')
$bindingText = ($binding | ForEach-Object { "$($_.HostIp):$($_.HostPort)" }) -join ','
if ($labels.'academy.environment' -cne 'isolated-test' -or $labels.'academy.destructive-tests' -cne 'allowed' -or
    $bindingText -ne '127.0.0.1:55432' -or $inspected[0].State.Status -ne 'running') {
    throw "Refusing: $container is not the running isolated test database (port [$bindingText])."
}
# The password the integration tests use (scripts/run-postgres-integration.ps1) wins. The container's
# own POSTGRES_PASSWORD is only the fallback: it is the password the data directory was FIRST created
# with, so it no longer matches if the container was recreated with another ACADEMY_TEST_DB_PASSWORD.
$databasePassword = $env:ACADEMY_TEST_DB_PASSWORD
if (-not $databasePassword) {
    $passwordEntry = $inspected[0].Config.Env | Where-Object { $_ -like 'POSTGRES_PASSWORD=*' } | Select-Object -First 1
    if (-not $passwordEntry) { throw 'Test database credential is unavailable; set ACADEMY_TEST_DB_PASSWORD.' }
    $databasePassword = $passwordEntry.Substring('POSTGRES_PASSWORD='.Length)
}
$encodedPassword = [uri]::EscapeDataString($databasePassword)

$env:ACADEMY_ENABLE_DB_APIS = '1'
$env:ACADEMY_API_HOST = '127.0.0.1'
$env:ACADEMY_DB_MODE = 'test'
$env:ACADEMY_DB_TEST_MODE = '1'
$env:ACADEMY_DATABASE_URL = "postgresql+psycopg://academy_test:$encodedPassword@127.0.0.1:55432/academy_learningops_test"
$python = Join-Path $backend '.venv\Scripts\python.exe'

Push-Location $backend
try {
    switch ($Task) {
        'api' {
            $env:ACADEMY_METRICS_ENABLED = '1'   # /metrics + request metrics; refused in production mode
            # Same flags as start-fastapi.ps1: the app decides which X-Forwarded-For to trust, and
            # its own request log carries no query strings. One worker: the metrics are per process.
            & $python -m uvicorn app.main:app --host 127.0.0.1 --port 8000 --workers 1 --no-proxy-headers --no-access-log
        }
        'seed-e2e' {
            if (-not $env:ACADEMY_E2E_PASSWORD -or $env:ACADEMY_E2E_PASSWORD.Length -lt 12) {
                throw 'Set ACADEMY_E2E_PASSWORD (at least 12 characters) in this shell first.'
            }
            Write-Host 'This TRUNCATES every table of the isolated test database, then seeds synthetic data.'
            & $python scripts\seed_e2e.py
        }
        'seed-benchmark' {
            $env:ACADEMY_SEED_BENCHMARK = '1'
            $env:ACADEMY_SEED_TARGET_HOST = '127.0.0.1'
            & $python scripts\seed_benchmark.py @planArgs
        }
        'check-benchmark' {
            $env:ACADEMY_SEED_TARGET_HOST = '127.0.0.1'
            & $python scripts\seed_benchmark.py --check @planArgs
        }
    }
    if ($LASTEXITCODE -ne 0) { throw "Task '$Task' failed (exit $LASTEXITCODE)." }
}
finally {
    Remove-Item Env:ACADEMY_DATABASE_URL -ErrorAction SilentlyContinue
    $encodedPassword = $null
    $databasePassword = $null
    $passwordEntry = $null
    Pop-Location
}

param(
    [int]$StopAfterSeconds = 120,   # plan section 7: the outage starts at minute 2
    [int]$DownSeconds = 60,         # ... and lasts one minute
    [int]$SetupGraceSeconds = 8     # k6 logs in and discovers lessons before the load starts
)
# S3 driver: starts the k6 outage scenario, then stops and restarts the ISOLATED TEST PostgreSQL
# at the planned times. Only `docker stop` / `docker start` of academy-learningops-postgres-test are
# used: the container, its volume and its data are never removed. Start the API first
# (observability\with-test-db.ps1 -Task api) and have LOAD_EMAIL / LOAD_PASSWORD set.
#
# The UTC times it prints are what to compare with the dashboard and the request_complete logs.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$compose = Join-Path $root 'compose.observability.yml'
$container = 'academy-learningops-postgres-test'

if (-not $env:LOAD_EMAIL -or -not $env:LOAD_PASSWORD) { throw 'Set LOAD_EMAIL and LOAD_PASSWORD in this shell first.' }

$inspected = @((docker inspect $container | Out-String | ConvertFrom-Json))
$binding = @($inspected[0].HostConfig.PortBindings.'5432/tcp')
$bindingText = ($binding | ForEach-Object { "$($_.HostIp):$($_.HostPort)" }) -join ','
if ($inspected.Count -ne 1 -or $inspected[0].Config.Labels.'academy.environment' -cne 'isolated-test' -or $bindingText -ne '127.0.0.1:55432') {
    throw "Refusing: $container is not the isolated test database."
}

function Stamp { (Get-Date).ToUniversalTime().ToString('HH:mm:ss') + 'Z' }

# Build first (scripts are copied into the image) so build time cannot shift the outage times.
docker compose -f $compose --profile k6 build k6
if ($LASTEXITCODE -ne 0) { throw 'k6 image build failed.' }

$k6 = Start-Process -FilePath docker -PassThru -NoNewWindow -ArgumentList @(
    'compose', '-f', $compose, '--profile', 'k6', 'run', '--rm', 'k6', 'run', '/scripts/s3-db-outage.js')
$null = $k6.Handle  # without this, Windows PowerShell 5.1 reports ExitCode as empty after WaitForExit
Write-Host "[$(Stamp)] k6 started (pid $($k6.Id))"

Start-Sleep -Seconds ($SetupGraceSeconds + $StopAfterSeconds)
try {
    Write-Host "[$(Stamp)] docker stop $container"
    docker stop $container | Out-Null
    Start-Sleep -Seconds $DownSeconds
}
finally {
    # Always bring the database back, even if the wait above is interrupted.
    Write-Host "[$(Stamp)] docker start $container"
    docker start $container | Out-Null
}
for ($i = 0; $i -lt 30; $i++) {
    $health = ((docker inspect $container | Out-String | ConvertFrom-Json))[0].State.Health.Status
    if ($health -eq 'healthy') { break }
    Start-Sleep -Seconds 2
}
Write-Host "[$(Stamp)] database health: $health"

$k6.WaitForExit()
Write-Host "[$(Stamp)] k6 finished (exit $($k6.ExitCode))"

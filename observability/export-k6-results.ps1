param(
    [string]$Volume = 'academy_observability_k6_results',
    # Default: <repo>\.dev-data\k6-results\<timestamp> (Git-ignored, on the project drive)
    [string]$Destination
)
# Copies the k6 result files out of the Docker named volume onto the host. Lesson of the 2026-12-19
# Docker data-disk loss (docs/troubleshooting/docker-data-disk-corruption-2026-12.md): the day-3
# measurement results lived only in this volume and were lost with it. Run it after EVERY k6 run, then
# write the numbers into docs/experiments/observability-results.md.
#
# Read-only for the volume (mounted :ro). Uses one short-lived helper container that is removed
# afterwards; no existing container or volume is touched.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Destination) { $Destination = Join-Path $root ('.dev-data\k6-results\' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }

cmd /c "docker volume inspect $Volume >nul 2>&1"
if ($LASTEXITCODE -ne 0) { throw "Docker volume '$Volume' does not exist: nothing to export." }

New-Item -ItemType Directory -Force $Destination | Out-Null
$helper = 'obs-export-' + (Get-Date -Format 'HHmmss')
try {
    $out = cmd /c "docker create --name $helper -v ${Volume}:/r:ro alpine:3.20 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "docker create failed: $($out -join ' ')" }
    $out = cmd /c "docker cp ${helper}:/r/. ""$Destination"" 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "docker cp failed: $($out -join ' ')" }
}
finally {
    cmd /c "docker rm -f $helper >nul 2>&1"
}

$files = @(Get-ChildItem $Destination -Recurse -File)
Write-Host ("Exported {0} file(s) to {1}" -f $files.Count, $Destination)
$files | ForEach-Object { Write-Host ("  {0}  {1:N0} bytes" -f $_.Name, $_.Length) }
if ($files.Count -eq 0) { Write-Host 'The volume is empty: no k6 run has written a summary yet.' }

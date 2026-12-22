# Shared fingerprint parser and comparator for backup-dev-db.ps1 and restore-drill.ps1.
# Dot-source this file; it defines functions only and has no side effects.

function ConvertFrom-FingerprintLines {
    param(
        [AllowEmptyCollection()]
        [AllowNull()]
        [object[]]$Lines
    )

    $tables = @{}
    $constraints = @{}
    $extensions = New-Object System.Collections.Generic.List[string]
    $alembicList = New-Object System.Collections.Generic.List[string]
    $serverList = New-Object System.Collections.Generic.List[string]

    if ($null -ne $Lines) {
        foreach ($raw in $Lines) {
            if ($null -eq $raw) { continue }
            $line = ([string]$raw).Trim()
            if ($line.Length -eq 0) { continue }

            $parts = $line -split '\|'
            if ($parts.Count -ne 3) {
                throw "Invalid fingerprint line format (expected kind|name|value): $line"
            }

            $kind = $parts[0]
            $name = $parts[1]
            $value = $parts[2]

            if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($value)) {
                throw "Invalid fingerprint line (empty name or value): $line"
            }

            switch -CaseSensitive ($kind) {
                'table' {
                    if ($value -notmatch '^\d+$') {
                        throw "Non-numeric row count for table '$name': $value"
                    }
                    [int64]$parsedCount = 0
                    if (-not [int64]::TryParse($value, [ref]$parsedCount)) {
                        throw "Row count out of range for table '$name': $value"
                    }
                    if ($tables.ContainsKey($name)) {
                        throw "Duplicate table entry in fingerprint: $name"
                    }
                    $tables[$name] = $parsedCount
                }
                'constraint' {
                    if ($value -notmatch '^\d+$') {
                        throw "Non-numeric count for constraint '$name': $value"
                    }
                    [int64]$parsedCount = 0
                    if (-not [int64]::TryParse($value, [ref]$parsedCount)) {
                        throw "Constraint count out of range for '$name': $value"
                    }
                    if ($constraints.ContainsKey($name)) {
                        throw "Duplicate constraint entry in fingerprint: $name"
                    }
                    $constraints[$name] = $parsedCount
                }
                'extension' {
                    if ($value -ne '1') {
                        throw "Invalid extension marker for '$name': $value"
                    }
                    if ($extensions.Contains($name)) {
                        throw "Duplicate extension entry in fingerprint: $name"
                    }
                    $extensions.Add($name)
                }
                'alembic' {
                    if ($name -cne 'version') {
                        throw "Invalid alembic key '$name' in line: $line"
                    }
                    $alembicList.Add($value)
                }
                'server' {
                    if ($name -cne 'version') {
                        throw "Invalid server key '$name' in line: $line"
                    }
                    $serverList.Add($value)
                }
                default {
                    throw "Unknown fingerprint kind '$kind' in line: $line"
                }
            }
        }
    }

    if ($alembicList.Count -ne 1) {
        throw ("Expected exactly 1 alembic version line, got {0}." -f $alembicList.Count)
    }
    if ($serverList.Count -gt 1) {
        throw ("Expected at most 1 server version line, got {0}." -f $serverList.Count)
    }

    $sortedExtensions = @($extensions | Sort-Object)
    $serverValue = if ($serverList.Count -eq 1) { $serverList[0] } else { '' }

    return @{
        tables      = $tables
        constraints = $constraints
        extensions  = $sortedExtensions
        alembic     = $alembicList[0]
        server      = $serverValue
    }
}

function ConvertTo-FingerprintIntMap {
    param(
        [object]$Source,
        [string]$Label
    )

    $map = @{}
    if ($null -eq $Source) { return $map }

    if ($Source -is [System.Collections.IDictionary]) {
        foreach ($key in $Source.Keys) {
            $rawVal = $Source[$key]
            $strVal = [string]$rawVal
            [int64]$num = 0
            if ($strVal -notmatch '^\d+$' -or -not [int64]::TryParse($strVal, [ref]$num)) {
                throw "Non-numeric value for $Label '$key': $strVal"
            }
            $map[[string]$key] = $num
        }
        return $map
    }

    foreach ($prop in $Source.PSObject.Properties) {
        $strVal = [string]$prop.Value
        [int64]$num = 0
        if ($strVal -notmatch '^\d+$' -or -not [int64]::TryParse($strVal, [ref]$num)) {
            throw "Non-numeric value for $Label '$($prop.Name)': $strVal"
        }
        $map[[string]$prop.Name] = $num
    }
    return $map
}

function Get-FingerprintField {
    param(
        [object]$Fingerprint,
        [string[]]$Names
    )

    if ($null -eq $Fingerprint) { return $null }
    if ($Fingerprint -is [System.Collections.IDictionary]) {
        foreach ($n in $Names) {
            if ($Fingerprint.Contains($n)) { return $Fingerprint[$n] }
        }
        return $null
    }
    foreach ($n in $Names) {
        $prop = $Fingerprint.PSObject.Properties[$n]
        if ($null -ne $prop) { return $prop.Value }
    }
    return $null
}

function Compare-Fingerprint {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Expected,
        [Parameter(Mandatory = $true)]
        [object]$Actual
    )

    $differences = New-Object System.Collections.Generic.List[string]

    $expAlembic = [string](Get-FingerprintField -Fingerprint $Expected -Names @('alembic', 'alembic_version'))
    $actAlembic = [string](Get-FingerprintField -Fingerprint $Actual -Names @('alembic', 'alembic_version'))
    if ($expAlembic -cne $actAlembic) {
        $differences.Add(("alembic: expected {0}, actual {1}" -f $expAlembic, $actAlembic))
    }

    $expTables = ConvertTo-FingerprintIntMap -Source (Get-FingerprintField -Fingerprint $Expected -Names @('tables')) -Label 'expected table'
    $actTables = ConvertTo-FingerprintIntMap -Source (Get-FingerprintField -Fingerprint $Actual -Names @('tables')) -Label 'actual table'
    $allTables = @(@($expTables.Keys) + @($actTables.Keys) | Sort-Object -Unique)
    foreach ($t in $allTables) {
        if ($null -eq $t) { continue }
        $inExp = $expTables.ContainsKey($t)
        $inAct = $actTables.ContainsKey($t)
        if ($inExp -and -not $inAct) {
            $differences.Add(("table {0}: expected {1}, actual missing" -f $t, $expTables[$t]))
        }
        elseif (-not $inExp -and $inAct) {
            $differences.Add(("table {0}: expected missing, actual {1}" -f $t, $actTables[$t]))
        }
        elseif ($expTables[$t] -ne $actTables[$t]) {
            $differences.Add(("table {0}: expected {1}, actual {2}" -f $t, $expTables[$t], $actTables[$t]))
        }
    }

    $expConstraints = ConvertTo-FingerprintIntMap -Source (Get-FingerprintField -Fingerprint $Expected -Names @('constraints')) -Label 'expected constraint'
    $actConstraints = ConvertTo-FingerprintIntMap -Source (Get-FingerprintField -Fingerprint $Actual -Names @('constraints')) -Label 'actual constraint'
    $allConstraints = @(@($expConstraints.Keys) + @($actConstraints.Keys) | Sort-Object -Unique)
    foreach ($c in $allConstraints) {
        if ($null -eq $c) { continue }
        $ev = if ($expConstraints.ContainsKey($c)) { $expConstraints[$c] } else { [int64]0 }
        $av = if ($actConstraints.ContainsKey($c)) { $actConstraints[$c] } else { [int64]0 }
        if ($ev -ne $av) {
            $differences.Add(("constraint {0}: expected {1}, actual {2}" -f $c, $ev, $av))
        }
    }

    $expExtRaw = Get-FingerprintField -Fingerprint $Expected -Names @('extensions')
    $actExtRaw = Get-FingerprintField -Fingerprint $Actual -Names @('extensions')
    $expExt = @($expExtRaw | Where-Object { $null -ne $_ -and ([string]$_).Length -gt 0 } | ForEach-Object { [string]$_ } | Sort-Object -Unique)
    $actExt = @($actExtRaw | Where-Object { $null -ne $_ -and ([string]$_).Length -gt 0 } | ForEach-Object { [string]$_ } | Sort-Object -Unique)
    foreach ($e in $expExt) {
        if ($actExt -notcontains $e) {
            $differences.Add(("extension {0}: expected present, actual missing" -f $e))
        }
    }
    foreach ($e in $actExt) {
        if ($expExt -notcontains $e) {
            $differences.Add(("extension {0}: expected missing, actual present" -f $e))
        }
    }

    return @{
        ok          = ($differences.Count -eq 0)
        differences = @($differences)
    }
}

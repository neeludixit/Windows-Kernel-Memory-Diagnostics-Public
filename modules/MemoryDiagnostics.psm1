#Requires -Version 5.1

$memoryCounters = @('AvailableBytes', 'PoolPagedBytes', 'PoolNonpagedBytes', 'CommittedBytes', 'CommitLimit')
$memoryMetrics = @('TotalUsablePhysicalBytes', 'AvailablePhysicalBytes', 'RamUtilizationPercent',
    'PoolPagedBytes', 'PoolNonpagedBytes', 'CommittedBytes', 'CommitLimitBytes')

function ConvertTo-UnsignedCounter {
    param($Value, [string]$Label)

    $number = [uint64]0
    if (-not [uint64]::TryParse([string]$Value, [Globalization.NumberStyles]::None,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) {
        throw "Missing or invalid counter: $Label."
    }
    $number
}

function ConvertTo-NonnegativeNumber {
    param($Value, [string]$Label)

    $number = [decimal]0
    if (-not [decimal]::TryParse([string]$Value, [Globalization.NumberStyles]::AllowDecimalPoint,
            [Globalization.CultureInfo]::InvariantCulture, [ref]$number) -or $number -lt 0) {
        throw "Invalid numeric value: $Label."
    }
    $number
}

function Get-MemoryDiagnosticCapture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Before', 'After', 'Control')]
        [string]$Phase,
        [ValidateRange(1, 3600)][int]$Samples = 30,
        [ValidateRange(1, 3600)][int]$IntervalSeconds = 10
    )

    $culture = [Globalization.CultureInfo]::InvariantCulture
    $captureId = [guid]::NewGuid().ToString('D')
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -Property TotalVisibleMemorySize -ErrorAction Stop
        $total = [uint64]((ConvertTo-UnsignedCounter $os.TotalVisibleMemorySize 'TotalVisibleMemorySize') * 1KB)
        if ($total -eq 0) { throw 'Total usable physical memory is zero.' }
    } catch {
        throw [InvalidOperationException]::new('Unable to read usable physical RAM from local CIM.', $_.Exception)
    }

    $clock = [Diagnostics.Stopwatch]::StartNew()
    $rows = for ($sample = 1; $sample -le $Samples; $sample++) {
        $elapsed = $clock.Elapsed.TotalSeconds
        $utc = [DateTimeOffset]::UtcNow
        try {
            $memory = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_Memory -Property $memoryCounters -ErrorAction Stop
            $system = Get-CimInstance -ClassName Win32_PerfFormattedData_PerfOS_System -Property SystemUpTime -ErrorAction Stop
            $values = @{}
            foreach ($name in $memoryCounters) {
                $values[$name] = ConvertTo-UnsignedCounter $memory.$name $name
            }
            $uptime = ConvertTo-UnsignedCounter $system.SystemUpTime 'SystemUpTime'
            if ($values.AvailableBytes -gt $total) { throw 'Available RAM exceeds usable physical RAM.' }
            if ($values.CommitLimit -eq 0) { throw 'The commit limit counter is zero.' }

            [pscustomobject]@{
                Phase = $Phase
                Sample = $sample
                ElapsedSeconds = $elapsed.ToString('F3', $culture)
                PoolNonpagedBytes = $values.PoolNonpagedBytes
                SchemaVersion = 2
                CaptureId = $captureId
                TimestampUtc = $utc.ToString('o', $culture)
                ExpectedSamples = $Samples
                RequestedIntervalSeconds = $IntervalSeconds
                TotalUsablePhysicalBytes = $total
                AvailablePhysicalBytes = $values.AvailableBytes
                RamUtilizationPercent = [Math]::Round(100 * ([decimal]$total - $values.AvailableBytes) / $total, 4).ToString('F4', $culture)
                PoolPagedBytes = $values.PoolPagedBytes
                CommittedBytes = $values.CommittedBytes
                CommitLimitBytes = $values.CommitLimit
                UptimeSeconds = $uptime
            }
        } catch {
            throw [InvalidOperationException]::new("Capture failed at sample $sample of $Samples. $($_.Exception.Message)", $_.Exception)
        }

        if ($sample -lt $Samples) {
            # Anchor each interval to the previous observation start.
            $remaining = [Math]::Ceiling(1000 * ($elapsed + $IntervalSeconds - $clock.Elapsed.TotalSeconds))
            if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int]$remaining) }
        }
    }
    $rows
}

function Import-DiagnosticRows {
    param([string]$Path)
    # Capture fields are scalar tokens and never require embedded CSV delimiters or quotes.
    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction Stop)
    if ($lines.Count -lt 2) { throw 'Capture CSV has no samples.' }
    $header = @($lines[0].Split(',') | ForEach-Object {
        if ($_ -notmatch '^(?:"[A-Za-z][A-Za-z0-9]*"|[A-Za-z][A-Za-z0-9]*)$') {
            throw 'Capture CSV has a malformed header.'
        }
        $_.Trim('"')
    })
    if (@($header | Group-Object).Count -ne $header.Count) {
        throw 'Capture CSV contains duplicate columns.'
    }
    for ($line = 1; $line -lt $lines.Count; $line++) {
        $fields = $lines[$line].Split(',')
        if ($fields.Count -ne $header.Count -or
            @($fields | Where-Object { $_ -notmatch '^(?:"[^"]*"|[^"]*)$' }).Count) {
            throw "Capture CSV has a malformed record at line $($line + 1)."
        }
    }
    $lines | ConvertFrom-Csv
}

function Read-DiagnosticWindow {
    param([string]$Path, [string]$Phase, [double]$TimingToleranceSeconds)

    $rows = @(Import-DiagnosticRows $Path)
    $first = $rows[0]
    $headers = $first.PSObject.Properties.Name
    $schema = 1
    $expected = $null
    $interval = $null
    $captureId = $null
    $metrics = @('PoolNonpagedBytes')
    $required = @('Phase', 'Sample', 'ElapsedSeconds', 'PoolNonpagedBytes')
    $v2Fields = @('CaptureId', 'TimestampUtc', 'ExpectedSamples', 'RequestedIntervalSeconds', 'UptimeSeconds') + $memoryMetrics
    if ($headers -contains 'SchemaVersion') {
        if ($first.SchemaVersion -ne '2') { throw 'Unsupported capture schema.' }
        $schema = 2
        $metrics = $memoryMetrics
        $required += $v2Fields
        $expected = ConvertTo-UnsignedCounter $first.ExpectedSamples 'ExpectedSamples'
        if ($expected -ne $rows.Count -or $expected -gt 3600) {
            throw "$Phase capture is incomplete or has an invalid expected sample count."
        }
        $interval = ConvertTo-UnsignedCounter $first.RequestedIntervalSeconds 'RequestedIntervalSeconds'
        if ($interval -lt 1 -or $interval -gt 3600) { throw "$Phase capture has an invalid requested interval." }
        $captureId = [guid]::Empty
        if (-not [guid]::TryParseExact($first.CaptureId, 'D', [ref]$captureId) -or $captureId -eq [guid]::Empty) {
            throw "$Phase capture has an invalid capture ID."
        }
    } elseif (@($v2Fields | Where-Object { $_ -ne 'PoolNonpagedBytes' -and $headers -contains $_ }).Count) {
        throw "$Phase capture contains versioned metadata without a schema version."
    }
    foreach ($column in $required) {
        if ($headers -notcontains $column) { throw "$Phase capture is missing column $column." }
    }

    $previousElapsed = $null
    $previousUtc = $null
    $previousUptime = $null
    $gaps = @()
    $parsed = for ($index = 0; $index -lt $rows.Count; $index++) {
        $row = $rows[$index]
        if ($row.Phase -ne $Phase -or $row.Sample -ne [string]($index + 1)) {
            throw "$Phase capture has an invalid phase or sample sequence at row $($index + 1)."
        }
        $elapsed = ConvertTo-NonnegativeNumber $row.ElapsedSeconds 'ElapsedSeconds'
        if ($null -ne $previousElapsed) {
            $gap = [double]($elapsed - $previousElapsed)
            if ($gap -le 0 -or ($schema -eq 2 -and [Math]::Abs($gap - $interval) -gt $TimingToleranceSeconds)) {
                throw "$Phase capture has an invalid sampling interval at sample $($index + 1)."
            }
            $gaps += $gap
        }
        $record = @{ ElapsedSeconds = $elapsed }
        if ($schema -eq 2) {
            if ($row.SchemaVersion -ne '2' -or $row.CaptureId -ne $first.CaptureId -or
                $row.ExpectedSamples -ne $first.ExpectedSamples -or
                $row.RequestedIntervalSeconds -ne $first.RequestedIntervalSeconds -or
                $row.TotalUsablePhysicalBytes -ne $first.TotalUsablePhysicalBytes) {
                throw "$Phase capture has inconsistent metadata."
            }
            $utc = [DateTimeOffset]::MinValue
            if (-not [DateTimeOffset]::TryParseExact($row.TimestampUtc, 'o', [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::None, [ref]$utc) -or $utc.Offset -ne [TimeSpan]::Zero) {
                throw "$Phase capture has an invalid UTC timestamp."
            }
            if ($null -ne $previousUtc -and $utc -le $previousUtc) {
                throw "$Phase capture UTC timestamps are out of order."
            }
            $uptime = ConvertTo-UnsignedCounter $row.UptimeSeconds 'UptimeSeconds'
            if ($null -ne $previousUptime -and $uptime -lt $previousUptime) {
                throw "$Phase capture has decreasing system uptime."
            }
            if ($index -eq 0) {
                $firstUtc = $utc
                $firstElapsed = $elapsed
                $firstUptime = $uptime
            } else {
                $elapsedSpan = [double]($elapsed - $firstElapsed)
                $utcSpan = ($utc - $firstUtc).TotalSeconds
                $uptimeSpan = [double]([decimal]$uptime - [decimal]$firstUptime)
                if ([Math]::Abs($utcSpan - $elapsedSpan) -gt 1) {
                    throw "$Phase capture UTC timestamps disagree with elapsed time at sample $($index + 1)."
                }
                # Whole-second uptime is read after the sample start via a separate CIM query.
                if ([Math]::Abs($uptimeSpan - $elapsedSpan) -gt 3) {
                    throw "$Phase capture system uptime disagrees with elapsed time at sample $($index + 1)."
                }
            }
            $previousUtc = $utc
            $previousUptime = $uptime
        }
        foreach ($metric in $metrics) {
            if ($metric -eq 'RamUtilizationPercent') {
                $record[$metric] = ConvertTo-NonnegativeNumber $row.$metric $metric
            } else {
                $record[$metric] = [decimal](ConvertTo-UnsignedCounter $row.$metric $metric)
            }
        }
        if ($schema -eq 2 -and ($record.TotalUsablePhysicalBytes -eq 0 -or
                $record.AvailablePhysicalBytes -gt $record.TotalUsablePhysicalBytes -or
                $record.RamUtilizationPercent -gt 100 -or $record.CommitLimitBytes -eq 0)) {
            throw "$Phase capture has invalid memory measurements."
        }
        if ($schema -eq 2) {
            $used = $record.TotalUsablePhysicalBytes - $record.AvailablePhysicalBytes
            $utilization = 100 * $used / $record.TotalUsablePhysicalBytes
            if ([Math]::Abs($record.RamUtilizationPercent - $utilization) -gt 0.00005d) {
                throw "$Phase capture RAM utilization disagrees with physical memory at sample $($index + 1)."
            }
        }
        $previousElapsed = $elapsed
        [pscustomobject]$record
    }

    $observedInterval = $null
    if ($gaps.Count) { $observedInterval = ($gaps | Measure-Object -Average).Average }
    [pscustomobject]@{
        Phase = $Phase
        SchemaVersion = $schema
        CaptureId = $captureId
        Completeness = @('UnverifiedLegacy', 'Verified')[$schema - 1]
        Rows = @($parsed)
        Metrics = $metrics
        RequestedIntervalSeconds = $interval
        ObservedIntervalSeconds = $observedInterval
        Gaps = $gaps
        DurationSeconds = [double](@($parsed)[-1].ElapsedSeconds - @($parsed)[0].ElapsedSeconds)
    }
}

function Get-DiagnosticStatistics {
    param($Rows, [string]$Metric)

    $sorted = @($Rows | ForEach-Object { $_.$Metric } | Sort-Object)
    $count = $sorted.Count
    $median = ($sorted[[int][Math]::Floor(($count - 1) / 2)] + $sorted[[int][Math]::Floor($count / 2)]) / 2
    $sum = [decimal]0
    foreach ($value in $sorted) { $sum += $value }
    $mean = $sum / $count
    $squared = 0.0
    foreach ($value in $sorted) {
        $deviation = [double]($value - $mean)
        $squared += $deviation * $deviation
    }
    [pscustomobject]@{
        Minimum = $sorted[0]
        Maximum = $sorted[-1]
        Mean = $mean
        Median = $median
        StandardDeviation = [Math]::Sqrt($squared / $count)
    }
}

function Get-NonpagedTrend {
    param($Rows, [double]$DurationSeconds, [double]$ThresholdBytes)

    if ($Rows.Count -lt 2) {
        return [pscustomobject]@{ Direction = 'InsufficientSamples'; BytesPerSecond = $null; FittedChangeBytes = $null }
    }
    $originTime = $Rows[0].ElapsedSeconds
    $originBytes = $Rows[0].PoolNonpagedBytes
    $times = @($Rows | ForEach-Object { [double]($_.ElapsedSeconds - $originTime) })
    $bytes = @($Rows | ForEach-Object { [double]($_.PoolNonpagedBytes - $originBytes) })
    $meanTime = ($times | Measure-Object -Average).Average
    $meanBytes = ($bytes | Measure-Object -Average).Average
    $covariance = 0.0
    $variance = 0.0
    for ($index = 0; $index -lt $Rows.Count; $index++) {
        $timeDifference = $times[$index] - $meanTime
        $covariance += $timeDifference * ($bytes[$index] - $meanBytes)
        $variance += $timeDifference * $timeDifference
    }
    $slope = $covariance / $variance
    $change = $slope * $DurationSeconds
    $direction = 'Stable'
    if ($change -gt $ThresholdBytes) { $direction = 'Increasing' }
    if ($change -lt -$ThresholdBytes) { $direction = 'Decreasing' }
    [pscustomobject]@{ Direction = $direction; BytesPerSecond = $slope; FittedChangeBytes = $change }
}

function Compare-MemoryDiagnosticCapture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$BeforePath,
        [Parameter(Mandatory)][string]$AfterPath,
        [ValidateSet('After','Control')][string]$ComparisonPhase = 'After',
        [ValidateRange(0, 3600)][double]$TimingToleranceSeconds = 1,
        [ValidateRange(0, 1048576)][double]$TrendThresholdMiB = 1
    )

    $before = Read-DiagnosticWindow $BeforePath Before $TimingToleranceSeconds
    $after = Read-DiagnosticWindow $AfterPath $ComparisonPhase $TimingToleranceSeconds
    $count = $before.Rows.Count
    if ($count -ne $after.Rows.Count) { throw 'Compare windows with equal sample counts.' }
    if ($before.CaptureId -and $before.CaptureId -eq $after.CaptureId) { throw 'Compare independent captures.' }
    if ($before.RequestedIntervalSeconds -and $after.RequestedIntervalSeconds -and
        $before.RequestedIntervalSeconds -ne $after.RequestedIntervalSeconds) { throw 'Requested sampling intervals differ.' }

    if ($count -gt 1) {
        foreach ($window in @($before, $after)) {
            $target = $window.RequestedIntervalSeconds
            if ($null -eq $target) { $target = $window.ObservedIntervalSeconds }
            foreach ($gap in $window.Gaps) {
                if ([Math]::Abs($gap - $target) -gt $TimingToleranceSeconds) {
                    throw "$($window.Phase) capture has irregular sampling intervals."
                }
            }
        }
        if ([Math]::Abs($before.ObservedIntervalSeconds - $after.ObservedIntervalSeconds) -gt $TimingToleranceSeconds) {
            throw 'Observed sampling intervals differ.'
        }
        if ([Math]::Abs($before.DurationSeconds - $after.DurationSeconds) -gt $TimingToleranceSeconds) {
            throw 'Observed capture durations differ.'
        }
    }

    $statistics = [ordered]@{}
    foreach ($metric in $before.Metrics) {
        if ($after.Metrics -notcontains $metric) { continue }
        $statistics[$metric] = [pscustomobject]@{
            Before = Get-DiagnosticStatistics $before.Rows $metric
            Comparison = Get-DiagnosticStatistics $after.Rows $metric
        }
    }
    $pool = $statistics.PoolNonpagedBytes
    $reduction = $pool.Before.Median - $pool.Comparison.Median
    $improvement = $null
    if ($pool.Before.Median -gt 0) {
        $improvement = [Math]::Round(100 * $reduction / $pool.Before.Median, 2)
    }
    $threshold = $TrendThresholdMiB * 1MB
    [pscustomobject]@{
        ComparisonPhase = $ComparisonPhase
        SamplesPerWindow = $count
        BeforeMedianBytes = $pool.Before.Median
        ComparisonMedianBytes = $pool.Comparison.Median
        ReductionBytes = $reduction
        ReductionMiB = [Math]::Round($reduction / 1MB, 2)
        ImprovementPercent = $improvement
        BeforeSchemaVersion = $before.SchemaVersion
        ComparisonSchemaVersion = $after.SchemaVersion
        BeforeCaptureId = $before.CaptureId
        ComparisonCaptureId = $after.CaptureId
        BeforeCompleteness = $before.Completeness
        ComparisonCompleteness = $after.Completeness
        BeforeObservedIntervalSeconds = $before.ObservedIntervalSeconds
        ComparisonObservedIntervalSeconds = $after.ObservedIntervalSeconds
        BeforeDurationSeconds = $before.DurationSeconds
        ComparisonDurationSeconds = $after.DurationSeconds
        Statistics = [pscustomobject]$statistics
        BeforeNonpagedTrend = Get-NonpagedTrend $before.Rows $before.DurationSeconds $threshold
        ComparisonNonpagedTrend = Get-NonpagedTrend $after.Rows $after.DurationSeconds $threshold
        Evidence = [pscustomobject]@{
            Measurement = 'System-wide counter observations and derived window statistics.'
            Inference = 'Trend labels describe fitted direction. Driver attribution and intervention causality require corroboration.'
        }
    }
}

Export-ModuleMember -Function Get-MemoryDiagnosticCapture, Compare-MemoryDiagnosticCapture

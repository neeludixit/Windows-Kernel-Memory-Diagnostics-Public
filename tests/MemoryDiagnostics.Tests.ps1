$repository = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repository 'modules/MemoryDiagnostics.psm1') -Force

Describe 'CIM memory collection' {
    BeforeEach {
        $reader = {
            param($ClassName, $Property, $ErrorAction)
            switch ($ClassName) {
                'Win32_OperatingSystem' { [pscustomobject]@{ TotalVisibleMemorySize = 4096 } }
                'Win32_PerfFormattedData_PerfOS_Memory' {
                    [pscustomobject]@{ AvailableBytes = 1MB; PoolPagedBytes = 1MB; PoolNonpagedBytes = 2MB; CommittedBytes = 3MB; CommitLimit = 8MB }
                }
                'Win32_PerfFormattedData_PerfOS_System' { [pscustomobject]@{ SystemUpTime = 420 } }
            }
        }
        & (Get-Module MemoryDiagnostics) { param($replacement) Set-Item Function:script:Get-CimInstance $replacement } $reader
    }

    AfterEach {
        # Dot-source into the module so removal targets the scope that owns the fixture.
        . (Get-Module MemoryDiagnostics) { Remove-Item Function:Get-CimInstance -ErrorAction Stop }
    }

    It 'emits a complete versioned single sample using usable physical RAM' {
        $sample = @(Get-MemoryDiagnosticCapture -Phase Before -Samples 1)
        if ($sample.Count -ne 1 -or $sample[0].SchemaVersion -ne 2 -or $sample[0].ExpectedSamples -ne 1 -or
            $sample[0].TotalUsablePhysicalBytes -ne 4MB -or $sample[0].AvailablePhysicalBytes -ne 1MB -or
            $sample[0].RamUtilizationPercent -ne '75.0000' -or $sample[0].UptimeSeconds -ne 420 -or
            $sample[0].PoolPagedBytes -ne 1MB -or $sample[0].PoolNonpagedBytes -ne 2MB -or
            $sample[0].CommittedBytes -ne 3MB -or $sample[0].CommitLimitBytes -ne 8MB -or
            [guid]$sample[0].CaptureId -eq [guid]::Empty -or
            ([DateTimeOffset]$sample[0].TimestampUtc).Offset -ne [TimeSpan]::Zero) {
            throw 'Unexpected sample contents.'
        }
    }

    It 'rejects invalid sample count, phase and interval' {
        foreach ($arguments in @(
            @{Phase = 'Before'; Samples = 0},
            @{Phase = 'Unknown'; Samples = 1},
            @{Phase = 'Before'; Samples = 1; IntervalSeconds = 0}
        )) {
            try { Get-MemoryDiagnosticCapture @arguments } catch [Management.Automation.ParameterBindingException] { continue }
            throw 'Invalid parameters were accepted.'
        }
    }

    It 'withholds earlier rows when a later required counter is missing' {
        & (Get-Module MemoryDiagnostics) { $script:testMemoryCall = 0 }
        $reader = {
            param($ClassName, $Property, $ErrorAction)
            switch ($ClassName) {
                'Win32_OperatingSystem' { [pscustomobject]@{ TotalVisibleMemorySize = 4096 } }
                'Win32_PerfFormattedData_PerfOS_Memory' {
                    $script:testMemoryCall++
                    $sample = @{ AvailableBytes = 1MB; PoolPagedBytes = 1MB; CommittedBytes = 3MB; CommitLimit = 8MB }
                    if ($script:testMemoryCall -eq 1) { $sample.PoolNonpagedBytes = 2MB }
                    [pscustomobject]$sample
                }
                'Win32_PerfFormattedData_PerfOS_System' { [pscustomobject]@{ SystemUpTime = 420 } }
            }
        }

        & (Get-Module MemoryDiagnostics) { param($replacement) Set-Item Function:script:Get-CimInstance $replacement } $reader

        $seen = [Collections.Generic.List[object]]::new()
        $failure = $null
        try {
            Get-MemoryDiagnosticCapture -Phase Before -Samples 2 -IntervalSeconds 1 | ForEach-Object { $seen.Add($_) }
        } catch { $failure = $_ }
        if ($failure.Exception.Message -notmatch 'sample 2 of 2.*PoolNonpagedBytes' -or $seen.Count) {
            throw 'Collection failed to reject the missing counter atomically.'
        }
    }
}

Describe 'CIM provider isolation after collection tests' {
    It 'resolves the real CIM cmdlet after the fixtures have been torn down' {
        $reader = & (Get-Module MemoryDiagnostics) { Get-Command Get-CimInstance -ErrorAction Stop }
        if ($reader.CommandType -ne 'Cmdlet' -or $reader.Source -ne 'CimCmdlets') {
            throw 'A collection fixture still shadows the real Get-CimInstance cmdlet.'
        }
    }
}

Describe 'CSV capture comparison' {
    BeforeEach {
        $beforeFile = Join-Path $TestDrive 'before.csv'
        $afterFile = Join-Path $TestDrive 'after.csv'

        function Write-CaptureFixture {
            param($Path, $Phase, [uint64[]]$Values, [int[]]$Times, [int]$Expected = $Values.Count,
                [int]$Interval = 10, [int]$Schema = 2)
            $id = [guid]::NewGuid()
            for ($i = 0; $i -lt $Values.Count; $i++) {
                $row = [ordered]@{ Phase = $Phase; Sample = $i + 1; ElapsedSeconds = $Times[$i]; PoolNonpagedBytes = $Values[$i] }
                if ($Schema -eq 2) {
                    $row.SchemaVersion = 2
                    $row.CaptureId = $id
                    $row.TimestampUtc = [DateTimeOffset]::new(2020, 1, 1, 0, 0, 0, [TimeSpan]::Zero).AddSeconds($Times[$i]).ToString('o')
                    $row.ExpectedSamples = $Expected
                    $row.RequestedIntervalSeconds = $Interval
                    $row.TotalUsablePhysicalBytes = 64MB
                    $row.AvailablePhysicalBytes = 32MB
                    $row.RamUtilizationPercent = '50.0000'
                    $row.PoolPagedBytes = 2MB
                    $row.CommittedBytes = 20MB
                    $row.CommitLimitBytes = 100MB
                    $row.UptimeSeconds = 60 + $Times[$i]
                }
                [pscustomobject]$row
            }
        }

        function Assert-InvalidCapture {
            param([string]$Pattern)
            try {
                Compare-MemoryDiagnosticCapture -BeforePath $beforeFile -AfterPath $afterFile
            } catch {
                if ($_.Exception.Message -match $Pattern) { return }
                throw
            }
            throw "Capture should have failed validation for $Pattern."
        }

        Write-CaptureFixture $beforeFile Before @(2MB, 4MB, 6MB) @(0, 10, 20) |
            Export-Csv -NoTypeInformation -Path $beforeFile
        Write-CaptureFixture $afterFile After @(3MB, 2MB, 1MB) @(0, 10, 20) |
            Export-Csv -NoTypeInformation -Path $afterFile
    }

    It 'compares medians and descriptive statistics and detects increasing and decreasing slopes' {
        $result = Compare-MemoryDiagnosticCapture -BeforePath $beforeFile -AfterPath $afterFile
        $stats = $result.Statistics.PoolNonpagedBytes.Before
        if ($result.ReductionBytes -ne 2MB -or $result.ImprovementPercent -ne 50 -or
            $stats.Minimum -ne 2MB -or $stats.Maximum -ne 6MB -or $stats.Mean -ne 4MB -or $stats.Median -ne 4MB -or
            [Math]::Abs($stats.StandardDeviation - (2MB * [Math]::Sqrt(2.0 / 3))) -gt 0.001 -or
            $result.BeforeNonpagedTrend.Direction -ne 'Increasing' -or
            $result.ComparisonNonpagedTrend.Direction -ne 'Decreasing' -or
            $result.BeforeDurationSeconds -ne 20 -or $result.BeforeCompleteness -ne 'Verified' -or
            $result.Statistics.AvailablePhysicalBytes.Before.Median -ne 32MB) {
            throw 'Unexpected comparison statistics.'
        }
    }

    It 'accepts single-sample captures and represents a zero-baseline percentage as null' {
        Write-CaptureFixture $beforeFile Before @(0) @(0) | Export-Csv -NoTypeInformation -Path $beforeFile
        Write-CaptureFixture $afterFile After @(2MB) @(0) | Export-Csv -NoTypeInformation -Path $afterFile
        $result = Compare-MemoryDiagnosticCapture -BeforePath $beforeFile -AfterPath $afterFile
        if ($result.SamplesPerWindow -ne 1 -or $result.ReductionMiB -ne -2 -or
            $null -ne $result.ImprovementPercent -or $result.BeforeNonpagedTrend.Direction -ne 'InsufficientSamples' -or
            $result.Statistics.PoolNonpagedBytes.Before.StandardDeviation -ne 0) {
            throw 'Unexpected singleton or zero-baseline behavior.'
        }
    }

    It 'keeps a negative improvement and classifies a flat window as stable' {
        Write-CaptureFixture $afterFile After @(6MB, 6MB, 6MB) @(0, 10, 20) | Export-Csv -NoTypeInformation -Path $afterFile
        $result = Compare-MemoryDiagnosticCapture -BeforePath $beforeFile -AfterPath $afterFile
        if ($result.ImprovementPercent -ne -50 -or $result.ComparisonNonpagedTrend.Direction -ne 'Stable') {
            throw 'Unexpected decline or stable trend behavior.'
        }
    }

    It 'compares legacy files while disclosing unverified completeness' {
        Write-CaptureFixture $beforeFile Before @(2MB, 4MB, 6MB) @(0, 10, 20) -Schema 1 |
            Export-Csv -NoTypeInformation -Path $beforeFile
        $result = Compare-MemoryDiagnosticCapture -BeforePath $beforeFile -AfterPath $afterFile
        if ($result.BeforeCompleteness -ne 'UnverifiedLegacy' -or $result.ReductionMiB -ne 2 -or
            @($result.Statistics.PSObject.Properties).Count -ne 1) {
            throw 'Legacy comparison failed.'
        }
    }

    It 'rejects a truncated capture even if both files have the same row count' {
        Write-CaptureFixture $beforeFile Before @(2MB, 4MB, 6MB) @(0, 10, 20) -Expected 4 |
            Export-Csv -NoTypeInformation -Path $beforeFile
        Assert-InvalidCapture 'incomplete'
    }

    It 'rejects valid windows with unequal sample counts' {
        Write-CaptureFixture $afterFile After @(3MB, 2MB) @(0, 10) | Export-Csv -NoTypeInformation -Path $afterFile
        Assert-InvalidCapture 'equal sample counts'
    }

    It 'rejects different requested sampling intervals' {
        Write-CaptureFixture $afterFile After @(3MB, 2MB, 1MB) @(0, 12, 24) -Interval 12 |
            Export-Csv -NoTypeInformation -Path $afterFile
        Assert-InvalidCapture 'Requested sampling intervals differ'
    }

    It 'rejects a valid-sized window with a bad sample gap' {
        Write-CaptureFixture $afterFile After @(3MB, 2MB, 1MB) @(0, 7, 20) | Export-Csv -NoTypeInformation -Path $afterFile
        Assert-InvalidCapture 'invalid sampling interval'
    }

    It 'rejects mismatched durations when individual gaps are within tolerance' {
        Write-CaptureFixture $afterFile After @(3MB, 2MB, 1MB) @(0, 11, 22) | Export-Csv -NoTypeInformation -Path $afterFile
        Assert-InvalidCapture 'durations differ'
    }

    It 'rejects malformed CSV with extra fields or unterminated quotes' {
        foreach ($badRow in @('After,1,0,5,extra', 'After,1,0,"5')) {
            @('Phase,Sample,ElapsedSeconds,PoolNonpagedBytes', $badRow) | Set-Content -LiteralPath $afterFile
            Assert-InvalidCapture 'malformed record'
        }
    }

    It 'rejects a nonnumeric counter' {
        @('Phase,Sample,ElapsedSeconds,PoolNonpagedBytes', 'After,1,0,missing') | Set-Content -LiteralPath $afterFile
        Assert-InvalidCapture 'Missing or invalid counter'
    }

    It 'accepts four-decimal RAM rounding and uptime provider jitter' {
        $rows = @(Import-Csv -LiteralPath $afterFile)
        $rows[1].AvailablePhysicalBytes = '33554433'
        $rows[1].UptimeSeconds = '68'
        $rows | Export-Csv -NoTypeInformation -LiteralPath $afterFile
        $result = Compare-MemoryDiagnosticCapture -BeforePath $beforeFile -AfterPath $afterFile
        if ($result.ComparisonCompleteness -ne 'Verified') { throw 'Valid capture was rejected.' }
    }

    It 'rejects an in-range RAM percentage that disagrees with the byte counters' {
        $rows = @(Import-Csv -LiteralPath $afterFile)
        $rows[1].RamUtilizationPercent = '50.0001'
        $rows | Export-Csv -NoTypeInformation -LiteralPath $afterFile
        Assert-InvalidCapture 'RAM utilization disagrees'
    }

    It 'rejects ordered UTC timestamps that disagree with monotonic elapsed time' {
        $rows = @(Import-Csv -LiteralPath $afterFile)
        $rows[1].TimestampUtc = '2020-01-01T00:00:13.0000000+00:00'
        $rows | Export-Csv -NoTypeInformation -LiteralPath $afterFile
        Assert-InvalidCapture 'UTC timestamps disagree'
    }

    It 'rejects nondecreasing uptime that drifts away from monotonic elapsed time' {
        $rows = @(Import-Csv -LiteralPath $afterFile)
        $rows[2].UptimeSeconds = '75'
        $rows | Export-Csv -NoTypeInformation -LiteralPath $afterFile
        Assert-InvalidCapture 'uptime disagrees'
    }
}

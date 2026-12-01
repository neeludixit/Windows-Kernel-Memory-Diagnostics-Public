#Requires -Version 5.1

<#
.SYNOPSIS
Compares matched Windows memory capture windows.
.DESCRIPTION
Reports nonpaged pool reduction and percent change from the baseline median.
Also reports descriptive statistics for shared memory metrics and fits time-based
nonpaged pool trends. Legacy captures have unverified completeness.
.PARAMETER BeforePath
CSV capture with the Before phase.
.PARAMETER AfterPath
CSV capture with the phase specified by ComparisonPhase.
.PARAMETER ComparisonPhase
Phase of the second capture. Defaults to After.
.PARAMETER TimingToleranceSeconds
Maximum accepted difference in seconds for sample spacing and matched window duration.
.PARAMETER TrendThresholdMiB
A fitted nonpaged change within this magnitude over the window is classified as stable.
.EXAMPLE
.\Compare-NonpagedPool.ps1 .\artifacts\before.csv .\artifacts\after.csv
.EXAMPLE
.\Compare-NonpagedPool.ps1 .\artifacts\before.csv .\artifacts\control.csv -ComparisonPhase Control
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)][string]$BeforePath,
    [Parameter(Mandatory, Position = 1)][string]$AfterPath,
    [ValidateSet('After', 'Control')][string]$ComparisonPhase = 'After',
    [ValidateRange(0, 3600)][double]$TimingToleranceSeconds = 1,
    [ValidateRange(0, 1048576)][double]$TrendThresholdMiB = 1
)

Import-Module (Join-Path $PSScriptRoot 'modules/MemoryDiagnostics.psm1') -ErrorAction Stop
Compare-MemoryDiagnosticCapture @PSBoundParameters

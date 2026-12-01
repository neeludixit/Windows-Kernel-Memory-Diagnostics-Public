#Requires -Version 5.1

<#
.SYNOPSIS
Collects a versioned window of Windows memory counters.
.DESCRIPTION
Reads local CIM data and emits a complete window after the final sample.
If a required counter is unavailable, the command terminates without emitting rows.
.PARAMETER Phase
Label the capture Before, After or Control.
.PARAMETER Samples
Number of observations to collect.
.PARAMETER IntervalSeconds
Requested spacing between observation starts.
.EXAMPLE
.\Measure-NonpagedPool.ps1 -Phase Before -Samples 12 -IntervalSeconds 5 |
    Export-Csv -NoTypeInformation -Path .\artifacts\before.csv
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Before', 'After', 'Control')]
    [string]$Phase,

    [ValidateRange(1, 3600)]
    [int]$Samples = 30,

    [ValidateRange(1, 3600)]
    [int]$IntervalSeconds = 10
)

Import-Module (Join-Path $PSScriptRoot 'modules/MemoryDiagnostics.psm1') -ErrorAction Stop
Get-MemoryDiagnosticCapture @PSBoundParameters

#Requires -Version 5.1

<#
.SYNOPSIS
Runs a no-change live CIM capture and comparison on Windows.
.DESCRIPTION
Run outside the restricted sandbox in an ordinary PowerShell session with
access to local CIM. Two independent three-sample windows are written to
a new local artifacts directory. The result includes the comparison and paths.
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$output = Join-Path $root ('artifacts/live-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $output -Force
$measure = Join-Path $root 'Measure-NonpagedPool.ps1'
$compare = Join-Path $root 'Compare-NonpagedPool.ps1'

$beforePath = Join-Path $output 'before.csv'
$controlPath = Join-Path $output 'control.csv'
$capture = @{ Samples = 3; IntervalSeconds = 3 }
# Initialize the CIM providers before measuring the sampling cadence.
$null = & $measure -Phase Control -Samples 1
& $measure -Phase Before @capture | Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath $beforePath
& $measure -Phase Control @capture | Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath $controlPath

$result = & $compare $beforePath $controlPath -ComparisonPhase Control
if ($result.SamplesPerWindow -ne $capture.Samples -or $result.ComparisonPhase -ne 'Control' -or
    $result.BeforeSchemaVersion -ne 2 -or $result.ComparisonSchemaVersion -ne 2 -or
    $result.BeforeCompleteness -ne 'Verified' -or $result.ComparisonCompleteness -ne 'Verified' -or
    @($result.Statistics.PSObject.Properties).Count -ne 7) {
    throw 'Live comparison did not return two complete schema 2 windows and all seven metrics.'
}

[pscustomobject]@{
    Status = 'Passed'
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    BeforePath = $beforePath
    ControlPath = $controlPath
    Comparison = $result
}

# Windows memory diagnostics toolkit

The toolkit has two independent measurement paths. The PowerShell collector samples the Windows system-wide CIM counters. PoolMon takes a separate snapshot grouped by allocation tag. Neither path changes system configuration, services, drivers, endpoint protection or the registry, or restarts Windows.

## Capture and compare

Create an ignored local folder and run these commands from the project root in Windows PowerShell 5.1 or PowerShell 7 on Windows.

```powershell
New-Item -ItemType Directory -Force artifacts | Out-Null

.\Measure-NonpagedPool.ps1 -Phase Before -Samples 30 -IntervalSeconds 10 |
    Export-Csv -NoTypeInformation -LiteralPath .\artifacts\before.csv

# Capture After under the same workload and after your separately approved change.

.\Measure-NonpagedPool.ps1 -Phase After -Samples 30 -IntervalSeconds 10 |
    Export-Csv -NoTypeInformation -LiteralPath .\artifacts\after.csv

$result = .\Compare-NonpagedPool.ps1 .\artifacts\before.csv .\artifacts\after.csv
$result
$result.Statistics.PoolNonpagedBytes
```

Use new file names for each run. A capture emits rows only after all samples have succeeded. Review the result of the command before using the export. A no-change window uses `-Phase Control`, with `-ComparisonPhase Control` on the comparator.

### Schema 2

| Fields | Source and meaning |
| --- | --- |
| Phase, Sample, SchemaVersion, CaptureId | Phase label, one-based row number, schema number and randomly generated ID shared by all rows in the window |
| TimestampUtc, ElapsedSeconds | UTC timestamp and monotonic elapsed time at the observation start |
| ExpectedSamples, RequestedIntervalSeconds | Requested window size and spacing |
| TotalUsablePhysicalBytes | Windows-visible physical RAM from `Win32_OperatingSystem.TotalVisibleMemorySize`, converted from KiB |
| AvailablePhysicalBytes, RamUtilizationPercent | Available bytes from the CIM memory provider and `100 × (usable − available) / usable` |
| PoolPagedBytes, PoolNonpagedBytes, CommittedBytes, CommitLimitBytes | System-wide byte counters from the CIM memory provider |
| UptimeSeconds | CIM system uptime in seconds |

The collector reads usable RAM once and queries memory and uptime sequentially for each observation. The counters are close in time and may reflect different provider refresh points. The output deliberately contains no host name, user name, addresses, device IDs or system inventory. Review timestamps and capture IDs for correlation risks before sharing.

### Reading the result

- Reduction is the baseline nonpaged median minus the comparison median. A positive reduction means lower system-wide usage. The percentage divides that reduction by the baseline median and is empty when the baseline is zero.
- Each shared memory metric reports minimum, maximum, mean, median and population standard deviation for each window. The statistics use the metric's native unit. A single observation has zero population standard deviation and insufficient samples to fit a trend.
- Nonpaged trend uses an ordinary least-squares slope against monotonic elapsed time. Fitted change is slope multiplied by window duration. Changes within the configurable `-TrendThresholdMiB` band are labelled stable. The default is 1 MiB; the label describes the window and has no statistical significance test.
- Schema 2 checks RAM utilisation against the byte counters within 0.00005 percentage points, the half-unit tolerance for four decimal places.
- Schema 2 checks UTC ordering, nondecreasing uptime and sample spacing. From the first observation, UTC and uptime must track monotonic elapsed time within 1 and 3 seconds respectively. Uptime has whole-second resolution and comes from a separate provider query. Clock corrections, resume from sleep or slow or stale provider reads can invalidate a capture. Single-sample windows have no time differences to check.
- Matched comparisons require equal sample counts and, when available in both captures, equal requested intervals. Observed spacing and durations must agree within `-TimingToleranceSeconds` (default 1 second). The UTC and uptime tolerances are independent of this option.
- Baseline collector CSVs remain readable. Their elapsed times are checked, with completeness marked `UnverifiedLegacy`. A mixed-schema comparison reports only shared statistics.
- The reduction and descriptive statistics are derived from observed system-wide measurements. A causal interpretation requires a matched control, corroborating tag or stack evidence, and review of workload and reboot effects.

## PoolMon tags

```powershell
Import-Module .\modules\PoolMon.psm1
$pool = Get-PoolMonObservation -Tag cxbm, AfdB
$pool.Status
$pool.Rows | Format-Table
```

Discovery prefers standard Windows Kits Tools directories and uses PATH only when no installed candidate is found there. Use `-PoolMonPath` for an installed copy in a custom location. PoolMon is supplied separately with the Windows Driver Kit. Every candidate, including explicit paths, must have Authenticode status `Valid` and the expected full signer subject for Microsoft Corporation or Microsoft Windows Kits Publisher. A rejected candidate ends the request. `UntrustedExecutable` signals an unacceptable signature or signer. `SignatureVerificationFailed` signals an error opening or verifying the candidate.

Verification uses the host's Windows trust configuration. It checks the selected executable's signature and publisher, with no specific WDK build or file hash pinned. Use a protected installation directory with trusted dependencies. The open file handle blocks ordinary writes and deletion during verification and launch. Directory redirection and native dependency loading remain outside the signature check.

The module requests a temporary native snapshot, retains only the selected tag rows in output and attempts to remove the native file on exit. It never requests elevation. If cleanup fails, a warning prompts local review.

Matching is exact and case-sensitive. Include a trailing space for a space-padded tag. Paged and nonpaged entries are separate. Allocation and free counts are cumulative native columns, outstanding allocations come from PoolMon's `Diff` column, and allocated bytes are the current `Bytes` column. `NoMatchingTags` means none of the requested rows appeared. The result also reports `ToolMissing`, `InsufficientPrivileges`, or `Failed` where applicable. A tag observation alone does not establish driver ownership.

[Microsoft Learn PoolMon startup options](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/poolmon-startup-command) · [Microsoft Learn PoolMon display](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/poolmon-display)

## Run checks locally

Run `Invoke-Pester -Script .\tests` from the repository root with Pester 3.4.0 loaded. The tests use synthetic fixtures independently of PoolMon, live CIM and the incident host.

For live validation, open Windows PowerShell 5.1 or PowerShell 7 on Windows with existing access to local CIM. From the repository root outside the restricted sandbox, run:

```powershell
$live = .\tools\Test-LiveDiagnostics.ps1
$live | Select-Object Status, PowerShellVersion, BeforePath, ControlPath
$live.Comparison
```

The script warms up the providers, captures independent three-sample Before and Control windows, exports both CSVs to a new `artifacts` subdirectory and compares all seven memory metrics. A pass confirms the live workflow for that session. If you see a provider access error, record it and rerun on a host or account with existing CIM access. Leave WMI permissions, Windows security policies and the Norton OpenVPN DCO adapter as configured.

```powershell
Get-Help .\Measure-NonpagedPool.ps1 -Full
Get-Help .\Compare-NonpagedPool.ps1 -Full
Get-Help Get-PoolMonObservation -Full
```

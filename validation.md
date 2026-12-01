# v0.2.0-rc.2 release readiness

**Final v0.2.0 release candidate. Independent Windows PowerShell 5.1 sign-off complete. PowerShell 7 compatibility remains unverified for this release.**

The candidate was prepared on `feature/v0.2.0-rc2` from the integrated baseline `d69e8ea`. Local `main` and `origin/main` pointed to that same baseline at the start of work.

## Current toolkit verification

| Check | Windows PowerShell 5.1.26100.9818 | PowerShell 7 |
| --- | --- | --- |
| Pester suite | 29 passed, 0 failed, 0 skipped, 0 pending | Unverified |
| PowerShell parser and live procedure help | Passed | Unverified |
| Installed PoolMon discovery, signature, native snapshot and parsing | Passed with five rows from requested tags. `cxbm` was absent. | Unverified |
| Explicit unsigned fixture using the actual Windows verifier | Returned `UntrustedExecutable` | Unverified |
| Live CIM capture, CSV export and comparison outside sandbox | Independently passed in the same session after Pester. Both schema 2 captures passed completeness validation. | Unverified |

The independent run observed a 3.0275-second Before interval and a 3.014-second Control interval against a requested three-second cadence. After the fixture fix, the development session also passed three consecutive live runs after Pester, each with two three-sample windows and seven metrics. The [toolkit guide](toolkit-guide.md) includes the repeatable procedure.

## CIM test fixture leakage

Running Pester and then live validation in the same session reproduced the reported sample-2 rejection. The collection suite installed a module-scoped `Get-CimInstance` fixture. Cleanup ran in a child scope and left the fixture shadowing the real CIM cmdlet. The final fixture deliberately omitted `PoolNonpagedBytes` on its second read. Temporary instrumentation observed a null value from the fixture at the validation boundary and a `System.UInt64` value from the real cmdlet in a fresh session. Standalone CIM queries resolved the real cmdlet outside the module.

Teardown now removes the fixture directly in the module scope and surfaces cleanup errors. The regression test verifies that the module resolves the real `CimCmdlets` cmdlet after teardown. The test failed before the fix and passed afterward. The temporary instrumentation was removed. Production collection and validation were unchanged by this correction.

The automated suite covers four-decimal RAM rounding, inconsistent RAM and time data, schema 1 and schema 2 compatibility, WDK preference, allowed publishers and rejection before native launch. Real signature verification and a native snapshot were exercised with the installed WDK. Real ARM64 execution, other WDK versions and a live `cxbm` row remain unverified.

## Read-only behavior and package review

The collector reads local CIM and the comparator reads CSVs. The live procedure writes CSVs to a new local artifacts directory. PoolMon runs as the current account, writes a temporary snapshot and attempts to clean it up. Its timeout applies to the child process it launches. Validation made no WMI permission, Windows security policy or Norton OpenVPN DCO adapter changes.

The ZIP uses an explicit source and documentation list. It includes scripts, modules, tests, public references and historical case-study aggregates. Git metadata, local captures, native snapshots, binaries and raw evidence are excluded. The SHA-256 sidecar identifies the exact archive for review.

Run Pester and the live procedure on PowerShell 7 before claiming current compatibility across both editions. Review the candidate and checksum before release. Keep live CSVs local because their timestamps and capture IDs can correlate with host activity.

## Historical incident evidence

The README preserves the reported incident measurements and remediation findings. Candidate testing did not repeat adapter isolation or audit the historical source captures. The following criteria apply to any independent review of that incident.

## Incident acceptance criteria

- Recalculate the reported recovery against the source observations.
- Compare the reduction with the no-change control and confirm sustained pool stability.
- Confirm normal VPN connect, traffic and disconnect behavior.
- Corroborate the driver-level attribution with tag or stack evidence and account for competing changes.

## Sanitisation

Keep source dumps, traces, full adapter inventories, event logs and screenshots outside the repository. Create a fresh excerpt with only relevant values, such as relative time, phase, pool bytes, reviewed tags and relevant build numbers. Remove names, hostnames, account details, device IDs, adapter GUIDs, network addresses, paths, endpoints, credentials and unrelated records. Inspect filenames, visible pixels and metadata before including images. Review the staged diff and file list before committing. Label synthetic inputs explicitly and keep any re-identification notes local.

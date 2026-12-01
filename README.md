
# Windows Kernel Memory Diagnostics

### Root Cause Analysis | Performance Engineering | PowerShell Automation

An evidence-based Windows troubleshooting case study and read-only PowerShell diagnostic toolkit developed to investigate excessive nonpaged kernel memory consumption, identify driver-level dependencies and validate targeted remediation.

## Key Engineering Achievements

These measurements come from the historical Norton OpenVPN DCO investigation. See the [validation report](validation.md) for checks performed on the current release candidate.

| Performance Metric | Before | After |
|---|---:|---:|
| Nonpaged Kernel Memory | 1,432.21 MiB | 274.33 MiB |
| CXBM Pool Allocation | 1,043.31 MiB | 0 MiB |
| Outstanding CXBM Allocations | 40,960 | 0 |
| Available Physical Memory | 1,176.98 MiB | 2,876.47 MiB |
| Physical Memory Utilisation | 85.49% | 64.53% |

The original investigation reported that the `cxbm` pool allocation fell from 1,043.31 MiB (about 1.02 GiB) to zero after adapter isolation. It separately reported that system-wide nonpaged pool usage fell from 1,432.21 MiB before isolation to 274.33 MiB after restart, a reduction of about 80.8%. The original captures were unavailable for independent verification of the measurements and driver attribution during the rc.2 review.

The results are based on diagnostic measurements reported during the investigation. Overall physical memory comparisons include differences in application workload and system uptime.

## Problem Statement

A Windows 11 workstation with 8 GB RAM exhibited high physical memory utilisation, reaching approximately 94% during observed workloads.

Conventional application and startup optimisation revealed a persistent nonpaged kernel memory allocation exceeding 1 GiB.

The objective was to identify the responsible device path and recover the retained memory through controlled, reversible remediation.

## Technical Environment

| Component | Technology |
|---|---|
| Operating System | Windows 11 |
| Hardware | Microsoft Surface Book 2 |
| Physical Memory | 8 GB |
| Automation | PowerShell, CIM |
| Kernel Diagnostics | PoolMon |
| Performance Tracing | WPR, WPA |
| Driver Analysis | WDK, PE Imports, PnP |
| Virtualisation | VMware Workstation |
| Security | Norton 360, VBS, HVCI |
| AI-Assisted Engineering | ChatGPT, Codex |
| Version Control | GitHub |

## Investigation Methodology

```mermaid
flowchart TD
    A["High Memory Utilisation"] --> B["Baseline Benchmarking"]
    B --> C["Application and Service Analysis"]
    C --> D["Kernel Pool Diagnostics"]
    D --> E["Identify CXBM Allocation"]
    E --> F["Driver Dependency Analysis"]
    F --> G["Controlled Isolation Tests"]
    G --> H["Identify OpenVPN DCO Device Path"]
    H --> I["Targeted Device Isolation"]
    I --> J["Memory Recovery Verification"]
    J --> K["Post-Restart Validation"]
```

## Root Cause Analysis

The investigation identified a persistent allocation associated with the `cxbm` nonpaged pool tag.

- Outstanding allocations: 40,960
- Allocated bytes: 1,093,992,448
- Allocating framework: NetAdapterCx.sys
- Responsible device path: Norton OpenVPN Data Channel Offload
- Client driver: nll-ovpn-dco.sys
- Driver version: 2.8.7.53

Changing the VPN protocol from Automatic to WireGuard did not eliminate the allocation.

Controlled isolation of the identified virtual network adapter released all 40,960 outstanding allocations.

The allocation remained absent following a Windows restart and an eleven-sample, five-minute validation.

The exact internal buffer-sizing decision remains undetermined.

## Memory Allocation Architecture

```mermaid
flowchart TD
    A["Norton OpenVPN DCO Adapter"] --> B["nll-ovpn-dco.sys"]
    B --> C["NetAdapterCx.sys"]
    C --> D["Windows Kernel Allocation API"]
    D --> E["CXBM Nonpaged Pool"]
    E --> F["1043.31 MiB Retained"]
```

## Remediation Results

```mermaid
flowchart LR
    A["Before: 1432.21 MiB"] --> B["After Isolation: 373.14 MiB"]
    B --> C["After Restart: 274.33 MiB"]
```

## Engineering Principles

- Evidence-based troubleshooting
- Controlled single-variable testing
- Non-destructive diagnostics
- Reversible remediation
- Baseline and post-change benchmarking
- Driver dependency analysis
- Security-conscious system engineering
- Human approval for configuration changes
- Explicit identification of diagnostic limitations

## Run the Toolkit

The final v0.2.0 release candidate (v0.2.0-rc.2) passed 29 Pester tests on Windows PowerShell 5.1.26100.9818, with zero failures, skips or pending tests. Independent live CIM validation then passed in the same session. Both schema 2 captures passed completeness checks, with observed intervals of 3.0275 seconds (Before) and 3.014 seconds (Control). PowerShell 7 compatibility remains unverified for this release. See the [validation report](validation.md) for the fixture cleanup fix and regression test.

From the repository folder in Windows PowerShell 5.1:

```powershell
New-Item -ItemType Directory -Force artifacts | Out-Null

.\Measure-NonpagedPool.ps1 -Phase Before |
    Export-Csv -NoTypeInformation artifacts\before.csv

# Apply an independently approved intervention.
# Allow the system to settle.

.\Measure-NonpagedPool.ps1 -Phase After |
    Export-Csv -NoTypeInformation artifacts\after.csv

.\Compare-NonpagedPool.ps1 artifacts\before.csv artifacts\after.csv
```

Each capture defaults to 30 samples separated by 10 seconds.

Use a new output file for each run and discard any partial capture after a collection error.

The collector reads the local CIM performance provider and makes no adapter or system configuration changes.

The toolkit also includes on-demand PoolMon tag snapshots with exact, case-sensitive matching and separate paged and nonpaged rows. PoolMon requires a separately installed Windows Driver Kit copy with a valid Authenticode signature from an expected Microsoft publisher.

```powershell
Import-Module .\modules\PoolMon.psm1
Get-PoolMonObservation -Tag cxbm, AfdB
```

## Project Documentation

| Document | Description |
|---|---|
| [Toolkit Guide](toolkit-guide.md) | Capture, comparison, PoolMon and live validation |
| [Changelog](CHANGELOG.md) | Release changes |
| [Root Cause Analysis](root-cause.md) | Technical investigation and driver attribution |
| [Technical Diagrams](diagrams.md) | System architecture and diagnostic workflow |
| [Benchmark Report](benchmark.md) | Performance measurements and repeat-run protocol |
| [Validation Report](validation.md) | Testing, validation and evidence sanitisation |

## Security and Risk Management

Memory Integrity and Virtualisation-Based Security remained enabled throughout the final remediation.

Antivirus and firewall protection were not intentionally disabled. Independent verification of their final protection status and full VMware functionality remained outstanding.

The device isolation is a validated workaround for the investigated configuration, not an officially supported permanent vendor fix.

## AI-Assisted Engineering

ChatGPT and Codex supported diagnostic script development, technical analysis, hypothesis testing, and documentation.

System modifications required human approval, with technical conclusions evaluated against measured diagnostic evidence.

## Future Development

- Continuous kernel pool-tag monitoring
- Driver dependency mapping
- Historical benchmark comparison
- HTML diagnostic dashboards
- Configurable diagnostic thresholds
- Automated regression detection
- Structured engineering audit reports

## Technical Reference

- [Microsoft Memory Pools](https://learn.microsoft.com/en-us/windows/win32/memory/memory-pools)
- [Microsoft NetAdapterCx](https://learn.microsoft.com/en-us/windows-hardware/drivers/netcx)

## Disclaimer

This repository documents an individual engineering investigation for educational and professional portfolio purposes.

Results are specific to the investigated hardware and software configuration. Driver isolation should not be performed on production systems without appropriate authorisation, risk assessment and vendor guidance.

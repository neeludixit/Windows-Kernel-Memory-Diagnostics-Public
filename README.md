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

1. High memory utilisation
2. Baseline benchmarking
3. Application and service analysis
4. Kernel pool diagnostics
5. Identify cxbm allocation
6. Driver dependency analysis
7. Controlled isolation tests
8. Identify OpenVPN DCO device path
9. Targeted device isolation
10. Memory recovery verification
11. Post-restart validation

## Memory Allocation Architecture

This sequence shows the driver and allocation path reported in the historical investigation.

1. Norton OpenVPN DCO Adapter
2. nll-ovpn-dco.sys
3. NetAdapterCx.sys
4. Windows Kernel Allocation API
5. CXBM Nonpaged Pool
6. 1043.31 MiB Retained

## Remediation Results

These are the system-wide nonpaged pool readings reported in the historical investigation.

| Stage | Nonpaged kernel memory |
|---|---:|
| Before isolation | 1,432.21 MiB |
| After isolation | 373.14 MiB |
| After restart | 274.33 MiB |

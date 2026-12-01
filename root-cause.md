# Root-cause analysis

The project owner reports recovering **1,043.31 MiB** of nonpaged kernel memory in an investigation associated with the Norton OpenVPN DCO adapter. The exact intervention, driver build, pool tag, reboot status and source measurements remain unverified.

## Working hypothesis

A DCO-related kernel networking path may have retained allocations across VPN activity or an adapter lifecycle event. The association is provisional. System-wide pool usage can also fall after a reboot, workload change or activity in another driver. The specific allocation path and failure mechanism remain open.

## Attribution plan

1. Establish repeatable system-wide growth under a defined workload.
2. In PoolMon, isolate nonpaged allocations and track tag bytes and outstanding allocation counts over time.
3. Identify which tag accounts for the increase and decrease. Corroborate its mapping with the driver build or an allocation stack because tag mappings can be ambiguous or incomplete.
4. Compare matched runs with and without one intervention. Record reboot effects separately.
5. Check that the pool stays stable and the VPN continues operating as expected.

[Microsoft Learn: Using PoolMon to find a kernel-mode memory leak](https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/using-poolmon-to-find-a-kernel-mode-memory-leak)

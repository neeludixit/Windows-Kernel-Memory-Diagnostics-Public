# Benchmark report

| Metric | Incident record |
| --- | --- |
| Reported recovery | 1,043.31 MiB |
| Source | Project owner's incident summary |
| Absolute before and after measurements | Pending source evidence |
| Workload, intervention and reboot status | Pending source evidence |
| Repeated runs and variability | Pending source evidence |

Underlying measurements are required to calculate exact bytes or percentage reduction.

## Repeat-run protocol

1. Record Windows and driver versions, workload, adapter state and reboot status in local notes.
2. Hold workload, sampling and settling periods steady. Start with 30 samples separated by 10 seconds in each window.
3. Capture a separate no-change control. Capture it with the Control phase and pass its path as the comparator with the parameter `-ComparisonPhase Control`.
4. Record counts and median bytes per window. The comparator subtracts the second median from the first and divides by 1,048,576 for MiB. A negative delta indicates growth.
5. Record each matched pair, the control delta and the range across repeats. Use a comparable reboot-only control when a reboot is required and feasible. Flag changed workloads, incomplete windows and unstable baselines.

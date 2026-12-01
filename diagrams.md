# Technical diagrams

## Measurement and attribution

| Windows nonpaged pool evidence | Analysis |
| --- | --- |
| System-wide CIM samples | Compare matched measurement windows. |
| PoolMon bytes and counts by tag | Corroborate the tag with a driver or call stack. |

Use both analyses to assess memory recovery and driver attribution.

## Proposed repeat-run sequence

1. Run a fixed workload on the Windows host.
2. Capture a baseline with the measurement toolkit.
3. Apply one approved change on the Windows host.
4. Capture a matched post-change window with the toolkit.
5. Use the toolkit to report the median pool reduction.
6. Check VPN function and pool stability on the Windows host.

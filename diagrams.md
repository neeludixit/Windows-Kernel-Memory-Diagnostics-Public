# Technical diagrams

## Measurement and attribution

```mermaid
flowchart LR
    A["Windows nonpaged pool"] --> B["System-wide CIM samples"]
    A --> C["PoolMon bytes and counts by tag"]
    B --> D["Compare matched windows"]
    C --> E["Corroborate tag with driver or stack"]
    D --> F["Assess recovery and attribution"]
    E --> F
```

## Proposed repeat-run sequence

```mermaid
sequenceDiagram
    participant O as Operator
    participant W as Windows host
    participant M as Measurement toolkit
    O->>W: Run fixed workload
    O->>M: Capture baseline
    O->>W: Apply approved single-variable change
    O->>M: Capture matched post-change window
    M-->>O: Report median pool reduction
    O->>W: Check VPN function and pool stability
```

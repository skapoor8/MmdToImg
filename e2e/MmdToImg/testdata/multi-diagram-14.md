# Multi-Diagram Architecture Design Record (14 Diagrams)

## Section 1: Overview

This document mirrors a real 14-diagram architecture spec to verify viewport-windowed placements, active-theme rendering, bounded concurrency, and zero Snacks disk churn.

```mermaid
flowchart LR
  Client1[Client 1] --> Daemon1[Runner Daemon]
  Daemon1 --> Sandbox1[Sandbox 1]
```

Notes for section 1 line 1.
Notes for section 1 line 2.
Notes for section 1 line 3.
Notes for section 1 line 4.
Notes for section 1 line 5.
Notes for section 1 line 6.
Notes for section 1 line 7.
Notes for section 1 line 8.
Notes for section 1 line 9.
Notes for section 1 line 10.
Notes for section 1 line 11.
Notes for section 1 line 12.
Notes for section 1 line 13.
Notes for section 1 line 14.
Notes for section 1 line 15.
Notes for section 1 line 16.
Notes for section 1 line 17.
Notes for section 1 line 18.
Notes for section 1 line 19.
Notes for section 1 line 20.

## Section 2: Control Plane

```mermaid
flowchart LR
  API2[Control API] --> Queue2[Job Queue]
  Queue2 --> Worker2[Worker 2]
```

Notes for section 2 line 1.
Notes for section 2 line 2.
Notes for section 2 line 3.
Notes for section 2 line 4.
Notes for section 2 line 5.
Notes for section 2 line 6.
Notes for section 2 line 7.
Notes for section 2 line 8.
Notes for section 2 line 9.
Notes for section 2 line 10.
Notes for section 2 line 11.
Notes for section 2 line 12.
Notes for section 2 line 13.
Notes for section 2 line 14.
Notes for section 2 line 15.
Notes for section 2 line 16.
Notes for section 2 line 17.
Notes for section 2 line 18.
Notes for section 2 line 19.
Notes for section 2 line 20.

## Section 3: Session Lifecycle

```mermaid
flowchart LR
  Init3[Init] --> Ready3[Ready]
  Ready3 --> Closed3[Closed]
```

Notes for section 3 line 1.
Notes for section 3 line 2.
Notes for section 3 line 3.
Notes for section 3 line 4.
Notes for section 3 line 5.
Notes for section 3 line 6.
Notes for section 3 line 7.
Notes for section 3 line 8.
Notes for section 3 line 9.
Notes for section 3 line 10.
Notes for section 3 line 11.
Notes for section 3 line 12.
Notes for section 3 line 13.
Notes for section 3 line 14.
Notes for section 3 line 15.
Notes for section 3 line 16.
Notes for section 3 line 17.
Notes for section 3 line 18.
Notes for section 3 line 19.
Notes for section 3 line 20.

## Section 4: Process Isolation

```mermaid
flowchart LR
  Host4[Host] --> Cgroup4[Cgroup]
  Cgroup4 --> Proc4[Process 4]
```

Notes for section 4 line 1.
Notes for section 4 line 2.
Notes for section 4 line 3.
Notes for section 4 line 4.
Notes for section 4 line 5.
Notes for section 4 line 6.
Notes for section 4 line 7.
Notes for section 4 line 8.
Notes for section 4 line 9.
Notes for section 4 line 10.
Notes for section 4 line 11.
Notes for section 4 line 12.
Notes for section 4 line 13.
Notes for section 4 line 14.
Notes for section 4 line 15.
Notes for section 4 line 16.
Notes for section 4 line 17.
Notes for section 4 line 18.
Notes for section 4 line 19.
Notes for section 4 line 20.

## Section 5: Mount Strategy

```mermaid
flowchart LR
  Base5[Base FS] --> Overlay5[Overlay]
  Overlay5 --> Work5[Workdir 5]
```

Notes for section 5 line 1.
Notes for section 5 line 2.
Notes for section 5 line 3.
Notes for section 5 line 4.
Notes for section 5 line 5.
Notes for section 5 line 6.
Notes for section 5 line 7.
Notes for section 5 line 8.
Notes for section 5 line 9.
Notes for section 5 line 10.
Notes for section 5 line 11.
Notes for section 5 line 12.
Notes for section 5 line 13.
Notes for section 5 line 14.
Notes for section 5 line 15.
Notes for section 5 line 16.
Notes for section 5 line 17.
Notes for section 5 line 18.
Notes for section 5 line 19.
Notes for section 5 line 20.

## Section 6: Network Policy

```mermaid
flowchart LR
  Egress6[Egress] --> Proxy6[Policy Proxy]
  Proxy6 --> Allow6[Allowlist 6]
```

Notes for section 6 line 1.
Notes for section 6 line 2.
Notes for section 6 line 3.
Notes for section 6 line 4.
Notes for section 6 line 5.
Notes for section 6 line 6.
Notes for section 6 line 7.
Notes for section 6 line 8.
Notes for section 6 line 9.
Notes for section 6 line 10.
Notes for section 6 line 11.
Notes for section 6 line 12.
Notes for section 6 line 13.
Notes for section 6 line 14.
Notes for section 6 line 15.
Notes for section 6 line 16.
Notes for section 6 line 17.
Notes for section 6 line 18.
Notes for section 6 line 19.
Notes for section 6 line 20.

## Section 7: Credential Injection

```mermaid
flowchart LR
  Vault7[Secret Store] --> Broker7[Token Broker]
  Broker7 --> Env7[Scoped Env 7]
```

Notes for section 7 line 1.
Notes for section 7 line 2.
Notes for section 7 line 3.
Notes for section 7 line 4.
Notes for section 7 line 5.
Notes for section 7 line 6.
Notes for section 7 line 7.
Notes for section 7 line 8.
Notes for section 7 line 9.
Notes for section 7 line 10.
Notes for section 7 line 11.
Notes for section 7 line 12.
Notes for section 7 line 13.
Notes for section 7 line 14.
Notes for section 7 line 15.
Notes for section 7 line 16.
Notes for section 7 line 17.
Notes for section 7 line 18.
Notes for section 7 line 19.
Notes for section 7 line 20.

## Section 8: Streaming Logs

```mermaid
flowchart LR
  Stdout8[Stdout] --> Mux8[Log Mux]
  Mux8 --> Sink8[Event Sink 8]
```

Notes for section 8 line 1.
Notes for section 8 line 2.
Notes for section 8 line 3.
Notes for section 8 line 4.
Notes for section 8 line 5.
Notes for section 8 line 6.
Notes for section 8 line 7.
Notes for section 8 line 8.
Notes for section 8 line 9.
Notes for section 8 line 10.
Notes for section 8 line 11.
Notes for section 8 line 12.
Notes for section 8 line 13.
Notes for section 8 line 14.
Notes for section 8 line 15.
Notes for section 8 line 16.
Notes for section 8 line 17.
Notes for section 8 line 18.
Notes for section 8 line 19.
Notes for section 8 line 20.

## Section 9: Resource Limits

```mermaid
flowchart LR
  Quota9[Quota] --> Enforcer9[Enforcer]
  Enforcer9 --> Limits9[CPU/Mem 9]
```

Notes for section 9 line 1.
Notes for section 9 line 2.
Notes for section 9 line 3.
Notes for section 9 line 4.
Notes for section 9 line 5.
Notes for section 9 line 6.
Notes for section 9 line 7.
Notes for section 9 line 8.
Notes for section 9 line 9.
Notes for section 9 line 10.
Notes for section 9 line 11.
Notes for section 9 line 12.
Notes for section 9 line 13.
Notes for section 9 line 14.
Notes for section 9 line 15.
Notes for section 9 line 16.
Notes for section 9 line 17.
Notes for section 9 line 18.
Notes for section 9 line 19.
Notes for section 9 line 20.

## Section 10: Heartbeat & Health

```mermaid
flowchart LR
  Probe10[Health Probe] --> Watch10[Watchdog]
  Watch10 --> State10[Status 10]
```

Notes for section 10 line 1.
Notes for section 10 line 2.
Notes for section 10 line 3.
Notes for section 10 line 4.
Notes for section 10 line 5.
Notes for section 10 line 6.
Notes for section 10 line 7.
Notes for section 10 line 8.
Notes for section 10 line 9.
Notes for section 10 line 10.
Notes for section 10 line 11.
Notes for section 10 line 12.
Notes for section 10 line 13.
Notes for section 10 line 14.
Notes for section 10 line 15.
Notes for section 10 line 16.
Notes for section 10 line 17.
Notes for section 10 line 18.
Notes for section 10 line 19.
Notes for section 10 line 20.

## Section 11: Snapshot Persistence

```mermaid
flowchart LR
  Mem11[State] --> Snap11[Snapshot]
  Snap11 --> Disk11[Archive 11]
```

Notes for section 11 line 1.
Notes for section 11 line 2.
Notes for section 11 line 3.
Notes for section 11 line 4.
Notes for section 11 line 5.
Notes for section 11 line 6.
Notes for section 11 line 7.
Notes for section 11 line 8.
Notes for section 11 line 9.
Notes for section 11 line 10.
Notes for section 11 line 11.
Notes for section 11 line 12.
Notes for section 11 line 13.
Notes for section 11 line 14.
Notes for section 11 line 15.
Notes for section 11 line 16.
Notes for section 11 line 17.
Notes for section 11 line 18.
Notes for section 11 line 19.
Notes for section 11 line 20.

## Section 12: Graceful Shutdown

```mermaid
flowchart LR
  Sig12[SIGTERM] --> Drain12[Drain]
  Drain12 --> Exit12[Exit 12]
```

Notes for section 12 line 1.
Notes for section 12 line 2.
Notes for section 12 line 3.
Notes for section 12 line 4.
Notes for section 12 line 5.
Notes for section 12 line 6.
Notes for section 12 line 7.
Notes for section 12 line 8.
Notes for section 12 line 9.
Notes for section 12 line 10.
Notes for section 12 line 11.
Notes for section 12 line 12.
Notes for section 12 line 13.
Notes for section 12 line 14.
Notes for section 12 line 15.
Notes for section 12 line 16.
Notes for section 12 line 17.
Notes for section 12 line 18.
Notes for section 12 line 19.
Notes for section 12 line 20.

## Section 13: Metrics & Telemetry

```mermaid
flowchart LR
  Emit13[Emitter] --> Agg13[Aggregator]
  Agg13 --> Dash13[Dashboard 13]
```

Notes for section 13 line 1.
Notes for section 13 line 2.
Notes for section 13 line 3.
Notes for section 13 line 4.
Notes for section 13 line 5.
Notes for section 13 line 6.
Notes for section 13 line 7.
Notes for section 13 line 8.
Notes for section 13 line 9.
Notes for section 13 line 10.
Notes for section 13 line 11.
Notes for section 13 line 12.
Notes for section 13 line 13.
Notes for section 13 line 14.
Notes for section 13 line 15.
Notes for section 13 line 16.
Notes for section 13 line 17.
Notes for section 13 line 18.
Notes for section 13 line 19.
Notes for section 13 line 20.

## Section 14: Recovery Path

```mermaid
flowchart LR
  Crash14[Crash] --> Restart14[Restart]
  Restart14 --> Healthy14[Healthy 14]
```

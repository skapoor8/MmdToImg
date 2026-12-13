# Wide Wrapped Diagram Test

Intro paragraph before a diagram containing very long source lines that wrap when `wrap` is enabled.

```mermaid
flowchart LR
  Gateway["API Gateway Service Handling Authentication Rate Limiting Request Validation Routing Telemetry And Distributed Tracing Across Regions"] --> Core["Core Processing Pipeline Executing Schema Normalization Policy Evaluation Enrichments And Durable Event Publication"]
  Core --> Store["Primary Replicated Storage Cluster Persisting Versioned Snapshots Audit Trails And Materialized Query Indexes For Low Latency Reads"]
  Store --> Notify["Downstream Notification Dispatcher Delivering Webhook Payloads Metrics Summaries And Real Time Status Updates To Connected Clients"]
```

Closing line immediately after the Mermaid block.

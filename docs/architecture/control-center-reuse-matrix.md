# Wazir Fleet Intelligence Studio Reuse Matrix

This document outlines the reuse matrix for the Wazir Fleet Intelligence Studio architecture, detailing how core components and data structures are shared across the system.

## Component Reuse Matrix

| Source Component | Reused As | Description |
|------------------|-----------|-------------|
| `ControlCenterStore` (`packages/core/src/controlCenter/controlCenterStore.ts`) | Canonical SQLite ledger | `~/.wazir/control-center.sqlite`, reused for all machines, endpoints, models, runs, stages, events, topology |
| `FleetLedgerService` (`packages/core/src/controlCenter/fleetLedgerService.ts`) | Distributed ledger ingestion | Ingests distributed `*-telemetry.jsonl` ledgers into `ControlCenterStore` |
| `ControlCenterIntelligenceEngine` (`packages/core/src/controlCenter/intelligenceEngine.ts`) | Analytics engine | 6-lens Sankey, Execution Accounting, Agent Graph, Replay Timeline, Studio Graph Validation |
| `BRAND_AUTHORITY` & `FLEET_STUDIO_TOKENS` (`packages/design-tokens/src/tokens.ts`) | Shared design system | Shared dark/light palette across all UI components |
| `WazirStudioOrchestrator` (`packages/core/src/studio/index.ts`) | Workflow execution | Workflow node kinds and orchestration logic |
| `ControlPlaneClient` (`apps/control-center-macos/Sources/WazirControlCenterCore/ControlPlaneClient.swift`) | macOS API client | Canonical macOS API client for control plane interactions |

## Key Architecture Principles

- **Zero Duplication**: No duplicate schedulers, registries, or telemetry databases are deployed
- **Single Source of Truth**: All data flows through the canonical `ControlCenterStore` 
- **Cross-Platform Consistency**: Shared design tokens and core logic ensure consistent experience across platforms
- **Distributed Telemetry Aggregation**: FleetLedgerService aggregates telemetry from distributed sources into unified ledger

## Data Flow Architecture

1. Distributed telemetry is collected in `*-telemetry.jsonl` files
2. `FleetLedgerService` ingests these into the canonical SQLite store
3. `ControlCenterIntelligenceEngine` processes the unified data for analytics
4. All UI components consume shared design tokens and core logic
5. macOS-specific API interactions are handled by `ControlPlaneClient`

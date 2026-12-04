# ADR-009: Fleet Intelligence Studio v0.7.0 Visual & Canonical Architecture

- **Status**: Accepted
- **Date**: 2026-12-03

## Context
Wazir Control Center (`v0.6.x`) was connected to the canonical backend but suffered from flat database lists, unmerged duplicate machine records (`15 raw -> 10 canonical`), collapsed Fleet Universe layout, and unattributed project flows.

## Decision
1. **Canonical Identity & Data Quality Layer (`CanonicalIdentityService`, `ModelCatalogService`, `EndpointObservatoryService`)**: Reconcile raw machine/endpoint/run records on verified IPs, Tailscale host prefixes, and `llm-fleet.json` hardware specs without double-counting unified memory. Separate non-LLM execution sources (`agy_gemini`, `codex`, `claude`, etc.) from physical hardware.
2. **Native Apple `Charts` + `SwiftUI.Canvas`**: Use Apple `Charts` (`SectorMark`, `AreaMark`, `BarMark`, `PointMark`) for Executive Overview, Model Observatory, Endpoint Latency, and Optimization Pareto views, paired with interactive `SwiftUI.Canvas` for the 5-perspective Sankey, 7-layout Fleet Universe, and 2D SCADA Water-Pipeline Studio.
3. **Adaptive Dark/Light `StudioTheme`**: Use `#080D15`, `#111827`, `#172033`, `#253247` in dark mode and clean macOS light surfaces in light mode.
4. **Instant Snapshot Hydration + 2-Phase Non-Blocking Refresh**: Hydrate `~/.wazir/studio-snapshot.json` and `~/.wazir/studio-setup.json` synchronously on launch, then refresh Phase 1 (`health`, `overview`, `sankey`, `canonical-fleet`, `setup`) and Phase 2 (`model-catalog`, `endpoint-observatory`, `runs/investigation`, `analyst/briefing`, `optimization/analyze`) concurrently.

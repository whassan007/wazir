# ADR-008: Fleet Intelligence Studio Rendering Architecture

## Context

Wazir Fleet Intelligence Studio requires high-performance, responsive visualizations for real-time fleet data visualization. The system must support complex visualizations including fleet tracking, status indicators, and dynamic data visualization across multiple platforms.

## Decision

Wazir Fleet Intelligence Studio employs a dual rendering approach:

1. **Web Platform (`@wazir/web`)**: Custom SVG/Canvas rendering with zero dependencies
2. **macOS Platform (`apps/control-center-macos`)**: Native SwiftUI Canvas

## Decision Rationale

### Web Platform (`@wazir/web`)

**Why SVG/Canvas rendering with zero dependencies:**
- **Performance**: Custom SVG rendering provides optimal performance for complex visualizations
- **Control**: Full control over rendering pipeline for optimal performance tuning
- **Size**: Zero dependencies reduce bundle size and improve load times
- **Customization**: Custom rendering allows for specific performance optimizations and custom visual effects
- **Consistency**: Same rendering logic across all web environments

### macOS Platform (`apps/control-center-macos`)

**Why SwiftUI Canvas:**
- **Native Performance**: SwiftUI Canvas leverages macOS native rendering capabilities
- **Integration**: Seamless integration with macOS native UI components
- **Performance**: Native rendering provides optimal performance for macOS applications
- **Integration**: Seamless integration with macOS native UI components

### Shared Architecture

Both platforms share:
- `FLEET_STUDIO_TOKENS`: Shared visual design tokens
- `ControlCenterIntelligenceEngine`: Shared data processing and processing logic

## Consequences

### Positive
- **Performance**: Optimized rendering for each platform
- **Consistency**: Shared design tokens ensure visual consistency
- **Maintainability**: Shared logic reduces maintenance burden
- **Flexibility**: Platform-specific optimizations while maintaining shared core

### Negative
- **Complexity**: Maintaining two rendering implementations
- **Maintenance**: Need to keep both implementations synchronized
- **Complexity**: Increased complexity in architecture

### Risk Mitigation
- **Shared tokens**: Shared design tokens ensure visual consistency
- **Shared engine**: Shared intelligence engine ensures data consistency
- **Comprehensive testing**: Comprehensive testing across platforms

## Implementation Plan

1. **Web Platform**: Implement custom SVG/Canvas rendering in `@wazir/web`
2. **macOS Platform**: Implement SwiftUI Canvas in `apps/control-center-macos`
3. **Shared**: Share `FLEET_STUDIO_TOKENS` and `ControlCenterIntelligenceEngine`

## References

- [FLEET_STUDIO_TOKENS](../../../packages/web/src/theme/tokens.ts)
- [ControlCenterIntelligenceEngine](../../../packages/control-center/src/engine.ts)
- [Wazir Fleet Intelligence Studio](../../../packages/web/src/components/fleet-studio.tsx)

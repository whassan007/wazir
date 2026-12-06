export * from './types/index.js';
export * from './services/index.js';
export * from './fixtures/deterministicSemanticCorpus.js';
// Platform and text utilities shared with tools and agents, which depend on core but not shared.
export {
  keepEnds,
  isWindows,
  isMacOS,
  isLinux,
  GIT_NULL_DEVICE,
  GIT_NO_HOOKS,
  isPathInside,
  isProcessAlive,
  killProcessTree,
  terminateProcessTree,
  resolveExecutable,
  isExecutableOnPath,
  sanitizeChildEnvironment,
  isBatchScript,
  getSpawnCommand,
  isWindowsReservedName,
  normalizePathForComparison,
  quoteWindowsArg,
  quotePosixArg,
} from '@wazir/shared';

// Qwen-Live-Harness adapted components
export * from './subagents/types.js';
export * from './subagents/ledger.js';
export * from './permissions/adaptorUtils.js';
export * from './permissions/importantOperation.js';
export * from './permissions/permissionBroker.js';
export * from './proactive/toolReceipt.js';
export * from './proactive/taskManager.js';
export * from './resources/index.js';
export * from './metaHarness/index.js';
export * from './fleet/index.js';
export * from './studio/index.js';
export * from './sdk/index.js';
export * from './orchestration/groundedOrchestrator.js';
export * from './v3/index.js';
export * from './controlCenter/index.js';
export * from './services/typecheckPreflightAndRepair.js';
export * from './services/testFailureDiagnosticsService.js';
export * from './services/gateContextPackager.js';
export * from './publishing/index.js';
export * from './qualification/index.js';

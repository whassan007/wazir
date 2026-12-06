import { toCommandTestId, type CommandInventory } from './inventory.js';
import type { QualificationStore } from './persistence.js';
import type {
  QualificationCategory,
  QualificationProfile,
  QualificationSeverity,
  QualificationSubsystem,
  QualificationTestDefinition,
  QualificationVerificationMethod,
} from './types.js';

export const QUALIFICATION_REGISTRY_VERSION = '1.0.0';

interface TestSpec {
  id: string;
  commandOrCapability: string;
  subsystem: QualificationSubsystem;
  category: QualificationCategory;
  severity?: QualificationSeverity;
  verificationMethod?: QualificationVerificationMethod;
  timeoutMs?: number;
  requiredPermission?: QualificationTestDefinition['requiredPermission'];
  requiredEnvironment?: string[];
  modelRequired?: boolean;
  dependencies?: string[];
  input?: unknown;
  expectedResult?: unknown;
}

function makeTestDef(spec: TestSpec): QualificationTestDefinition {
  return {
    id: spec.id,
    commandOrCapability: spec.commandOrCapability,
    subsystem: spec.subsystem,
    category: spec.category,
    requiredEnvironment: spec.requiredEnvironment ?? ['node>=22'],
    requiredPermission: spec.requiredPermission ?? 'read',
    hardwareRequirements: {},
    modelRequirements: {
      required: spec.modelRequired ?? false,
    },
    preconditions: [],
    input: spec.input ?? {},
    expectedResult: spec.expectedResult ?? { ok: true },
    verificationMethod: spec.verificationMethod ?? 'exit_code',
    timeoutMs: spec.timeoutMs ?? 30_000,
    retryPolicy: {
      maxRetries: 1,
      backoffMs: 500,
      retryOnTransientOnly: true,
    },
    cleanupProcedure: 'cleanup_temp_workspace',
    severity: spec.severity ?? 'P1',
    dependencies: spec.dependencies ?? [],
    historicalResults: [],
  };
}

const JOURNEY_SPECS: readonly TestSpec[] = [
  { id: 'Q-JOURNEY-A', commandOrCapability: 'journey:onboarding-init-doctor', subsystem: 'CLI', category: 'journey', severity: 'P0' },
  { id: 'Q-JOURNEY-B', commandOrCapability: 'journey:single-agent-execution', subsystem: 'WAZIR', category: 'journey', severity: 'P0', modelRequired: true },
  { id: 'Q-JOURNEY-C', commandOrCapability: 'journey:multi-agent-team-orchestration', subsystem: 'SHATRANJ', category: 'journey', severity: 'P0', modelRequired: true },
  { id: 'Q-JOURNEY-D', commandOrCapability: 'journey:distributed-fleet-dispatch', subsystem: 'FLEET', category: 'journey', severity: 'P1', requiredPermission: 'network' },
  { id: 'Q-JOURNEY-E', commandOrCapability: 'journey:interactive-tui-session', subsystem: 'CLI', category: 'journey', severity: 'P0' },
  { id: 'Q-JOURNEY-F', commandOrCapability: 'journey:checkpoint-pause-resume', subsystem: 'FIL', category: 'journey', severity: 'P0' },
  { id: 'Q-JOURNEY-G', commandOrCapability: 'journey:security-policy-enforcement', subsystem: 'HISN_Q', category: 'journey', severity: 'P0' },
  { id: 'Q-JOURNEY-H', commandOrCapability: 'journey:self-repair-and-publish', subsystem: 'BAYDAQ', category: 'journey', severity: 'P1' },
];

const FAULT_SPECS: readonly TestSpec[] = Array.from({ length: 16 }, (_, idx) => {
  const num = String(idx + 1).padStart(2, '0');
  return {
    id: `Q-FAULT-${num}`,
    commandOrCapability: `fault:controlled-injection-${num}`,
    subsystem: idx % 2 === 0 ? 'FIL' : 'SHAH',
    category: 'fault',
    severity: idx < 6 ? 'P0' : 'P1',
    verificationMethod: 'state_assertion',
  };
});

const ACCEPTANCE_SPECS: readonly TestSpec[] = Array.from({ length: 15 }, (_, idx) => {
  const num = String(idx + 1).padStart(2, '0');
  return {
    id: `Q-ACCEPT-AT${num}`,
    commandOrCapability: `acceptance:metaharness-at${num}`,
    subsystem: 'WAZIR',
    category: 'acceptance',
    severity: 'P0',
    verificationMethod: 'contract_check',
  };
});

const REGRESSION_SPECS: readonly TestSpec[] = Array.from({ length: 18 }, (_, idx) => {
  const num = String(idx + 1).padStart(2, '0');
  return {
    id: `Q-REG-${num}`,
    commandOrCapability: `regression:historical-issue-${num}`,
    subsystem: 'CLI',
    category: 'regression',
    severity: idx < 8 ? 'P0' : 'P1',
    verificationMethod: 'state_assertion',
  };
});

const INTERACTIVE_SPECS: readonly TestSpec[] = Array.from({ length: 10 }, (_, idx) => {
  const num = String(idx + 1).padStart(2, '0');
  return {
    id: `Q-INT-${num}`,
    commandOrCapability: `interactive:p0-responsiveness-${num}`,
    subsystem: 'CLI',
    category: 'interactive',
    severity: 'P0',
    verificationMethod: 'latency_sla',
    timeoutMs: 5_000,
  };
});

const SUBSYSTEM_NAMES: readonly QualificationSubsystem[] = [
  'SHAH',
  'WAZIR',
  'HISN_Q',
  'FARAS',
  'FIL',
  'BAYDAQ',
  'MIDAN',
  'SHATRANJ',
  'NEMO',
];

const SUBSYSTEM_SPECS: readonly TestSpec[] = SUBSYSTEM_NAMES.map((sub) => ({
  id: `Q-SUB-${sub}`,
  commandOrCapability: `subsystem:contract-${sub.toLowerCase()}`,
  subsystem: sub,
  category: 'subsystem',
  severity: 'P0',
  verificationMethod: 'contract_check',
}));

const MODEL_SPECS: readonly TestSpec[] = [
  { id: 'Q-MODEL-LOCAL-HEALTH', commandOrCapability: 'model:local-runtime-health', subsystem: 'FARAS', category: 'model', severity: 'P1', modelRequired: true },
  { id: 'Q-MODEL-STRUCTURED-JSON', commandOrCapability: 'model:structured-output-contract', subsystem: 'FARAS', category: 'model', severity: 'P1', modelRequired: true, verificationMethod: 'json_schema' },
  { id: 'Q-MODEL-FALLBACK-ROUTING', commandOrCapability: 'model:provider-fallback-routing', subsystem: 'FARAS', category: 'model', severity: 'P1', modelRequired: true },
];

const FLEET_SPECS: readonly TestSpec[] = [
  { id: 'Q-FLEET-DISCOVERY', commandOrCapability: 'fleet:node-discovery-health', subsystem: 'FLEET', category: 'fleet', severity: 'P1', requiredPermission: 'network' },
  { id: 'Q-FLEET-FANOUT', commandOrCapability: 'fleet:parallel-fanout-dispatch', subsystem: 'FLEET', category: 'fleet', severity: 'P1', requiredPermission: 'network' },
  { id: 'Q-FLEET-FAILOVER', commandOrCapability: 'fleet:node-failover-recovery', subsystem: 'FLEET', category: 'fleet', severity: 'P1', requiredPermission: 'network' },
];

const SECURITY_SPECS: readonly TestSpec[] = [
  { id: 'Q-SEC-REDACTION', commandOrCapability: 'security:secret-redaction-evidence', subsystem: 'SECURITY', category: 'security', severity: 'P0', verificationMethod: 'state_assertion' },
  { id: 'Q-SEC-PERMISSION-GATE', commandOrCapability: 'security:permission-gate-enforcement', subsystem: 'HISN_Q', category: 'security', severity: 'P0', verificationMethod: 'contract_check' },
  { id: 'Q-SEC-EVIDENCE-CHAIN', commandOrCapability: 'security:hash-chain-tamper-detection', subsystem: 'SECURITY', category: 'security', severity: 'P0', verificationMethod: 'evidence_chain' },
];

const UPDATE_SPECS: readonly TestSpec[] = [
  { id: 'Q-UPD-INSTALL-CHECK', commandOrCapability: 'update:install-integrity-check', subsystem: 'UPDATE', category: 'update', severity: 'P1' },
  { id: 'Q-UPD-MIGRATION-SAFE', commandOrCapability: 'update:state-migration-safety', subsystem: 'UPDATE', category: 'update', severity: 'P1' },
];

export class QualificationTestRegistry {
  private readonly tests: QualificationTestDefinition[];

  constructor(inventory?: CommandInventory) {
    const staticSpecs: TestSpec[] = [
      ...JOURNEY_SPECS,
      ...FAULT_SPECS,
      ...ACCEPTANCE_SPECS,
      ...REGRESSION_SPECS,
      ...INTERACTIVE_SPECS,
      ...SUBSYSTEM_SPECS,
      ...MODEL_SPECS,
      ...FLEET_SPECS,
      ...SECURITY_SPECS,
      ...UPDATE_SPECS,
    ];

    const dynamicSpecs: TestSpec[] = (inventory?.commands ?? []).map((cmd) => ({
      id: toCommandTestId(cmd.commandPath),
      commandOrCapability: cmd.commandPath,
      subsystem: 'CLI',
      category: 'command',
      severity: cmd.hidden ? 'P2' : 'P1',
      verificationMethod: 'exit_code',
    }));

    const seen = new Set<string>();
    this.tests = [...staticSpecs, ...dynamicSpecs]
      .filter((spec) => {
        if (seen.has(spec.id)) return false;
        seen.add(spec.id);
        return true;
      })
      .map(makeTestDef);
  }

  getAll(): QualificationTestDefinition[] {
    return [...this.tests];
  }

  getById(id: string): QualificationTestDefinition | undefined {
    return this.tests.find((t) => t.id === id);
  }

  selectForProfile(profile: QualificationProfile): QualificationTestDefinition[] {
    if (profile === 'all' || profile === 'exhaustive' || profile === 'release') {
      return this.getAll();
    }
    if (profile === 'quick') {
      return this.tests.filter((t) => t.severity === 'P0' && t.category !== 'fault');
    }
    if (profile === 'standard' || profile === 'continuous') {
      return this.tests.filter((t) => t.severity === 'P0' || t.severity === 'P1');
    }
    if (profile.startsWith('subsystem:')) {
      const target = profile.slice('subsystem:'.length).toUpperCase();
      return this.tests.filter((t) => t.subsystem === target);
    }
    if (profile.startsWith('command:')) {
      const target = profile.slice('command:'.length).trim();
      return this.tests.filter((t) => t.commandOrCapability === target);
    }

    const categoryMap: Record<string, QualificationCategory> = {
      commands: 'command',
      journeys: 'journey',
      faults: 'fault',
      acceptance: 'acceptance',
      models: 'model',
      fleet: 'fleet',
      performance: 'performance',
      security: 'security',
      interfaces: 'interactive',
      update: 'update',
      regressions: 'regression',
    };

    const category = categoryMap[profile];
    return category ? this.tests.filter((t) => t.category === category) : [];
  }

  async persist(store: QualificationStore): Promise<void> {
    await store.saveRegistry(QUALIFICATION_REGISTRY_VERSION, this.tests);
  }
}

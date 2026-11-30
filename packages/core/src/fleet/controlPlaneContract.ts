import type {
  OrchestrationStageSnapshot,
  PreFlightCheckResult,
  RunCounterSnapshot,
} from '../orchestration/groundedOrchestrator.js';

export const CONTROL_PLANE_WIRE_VERSION = 2;

export type FleetSurfaceClient =
  | 'macos-swiftui'
  | 'ios-swiftui'
  | 'windows-tauri-web'
  | 'linux-web'
  | 'android-grapheneos';

export interface ControlPlaneHostDTO {
  id: string;
  name: string;
  os: string;
  arch: string;
  online: boolean;
  address?: string;
  latencyMS?: number;
  loadedModels: string[];
  installedModels: string[];
  availableRamGB?: number;
  availableVramGB?: number;
  supportsTailscaleWake?: boolean;
}

export interface ControlPlaneFlowRunDTO {
  runId: string;
  projectId: string;
  goal: string;
  status: 'planned' | 'running' | 'completed' | 'failed';
  createdAt: string;
  updatedAt: string;
  stages: OrchestrationStageSnapshot[];
  counters: RunCounterSnapshot;
  appliedDirectives: string[];
}

export interface ControlPlaneLearningSummaryDTO {
  governanceLevel: 0 | 1 | 2 | 3;
  governanceMode: string;
  activePolicyVersion: number;
  observationCount: number;
  infrastructureEventCount: number;
  promotedLessonCount: number;
  totalLessonCount: number;
}

export interface ControlPlaneSnapshotV2 {
  wireVersion: number;
  generatedAt: string;
  source: string;
  surfaces: FleetSurfaceClient[];
  hosts: ControlPlaneHostDTO[];
  activeRuns: ControlPlaneFlowRunDTO[];
  pendingApprovals: Array<{
    id: string;
    runId: string;
    title: string;
    hostId: string;
    requestedAt: string;
  }>;
  learning: ControlPlaneLearningSummaryDTO;
}

export interface ControlPlanePlanRequest {
  input: string;
  projectId?: string;
  preferredHostId?: string;
  preferredModelId?: string;
  localOnly?: boolean;
  dryRun?: boolean;
  gitBranch?: string;
  usesWorktree?: boolean;
}

export interface ControlPlanePlanResponse {
  wireVersion: number;
  dryRun: boolean;
  input: string;
  projectId: string;
  selectedHostId: string;
  selectedModelId: string;
  preFlight: {
    valid: boolean;
    checks: PreFlightCheckResult[];
    blockers: string[];
  };
  steps: Array<{
    stepIndex: number;
    description: string;
    hostId: string;
    transport: 'http' | 'ssh' | 'local';
    commandPreview: string;
  }>;
}

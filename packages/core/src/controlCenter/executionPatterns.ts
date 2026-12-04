export const EXECUTION_PATTERNS = [
  'sequential',
  'fan_out_fan_in',
  'planner_executor_reviewer',
  'evaluator_optimizer',
  'model_competition',
  'hierarchical_agents',
  'independent_peer_review',
  'adaptive_routing',
  'dag',
  'meta_optimization'
] as const;

export type ExecutionPatternId = (typeof EXECUTION_PATTERNS)[number];

export interface ExecutionPatternSpec {
  id: ExecutionPatternId;
  label: string;
  description: string;
  supportsLoopback: boolean;
  defaultStages: string[];
}

export const PATTERN_CATALOG: Record<ExecutionPatternId, ExecutionPatternSpec> = {
  sequential: {
    id: 'sequential',
    label: 'Sequential',
    description: 'Stages execute one after another in order',
    supportsLoopback: false,
    defaultStages: ['stage_1', 'stage_2', 'stage_3']
  },
  fan_out_fan_in: {
    id: 'fan_out_fan_in',
    label: 'Fan Out/Fan In',
    description: 'Multiple parallel stages followed by a merge stage',
    supportsLoopback: false,
    defaultStages: ['parallel_1', 'parallel_2', 'merge']
  },
  planner_executor_reviewer: {
    id: 'planner_executor_reviewer',
    label: 'Planner/Executor/Reviewer',
    description: 'Three-stage pattern with planning, execution, and review',
    supportsLoopback: true,
    defaultStages: ['plan', 'execute', 'review']
  },
  evaluator_optimizer: {
    id: 'evaluator_optimizer',
    label: 'Evaluator/Optimizer',
    description: 'Evaluation followed by optimization iterations',
    supportsLoopback: true,
    defaultStages: ['evaluate', 'optimize']
  },
  model_competition: {
    id: 'model_competition',
    label: 'Model Competition',
    description: 'Multiple models compete against each other',
    supportsLoopback: false,
    defaultStages: ['model_a', 'model_b', 'winner']
  },
  hierarchical_agents: {
    id: 'hierarchical_agents',
    label: 'Hierarchical Agents',
    description: 'Agent hierarchy with parent-child relationships',
    supportsLoopback: true,
    defaultStages: ['agent_1', 'agent_2', 'agent_3']
  },
  independent_peer_review: {
    id: 'independent_peer_review',
    label: 'Independent Peer Review',
    description: 'Multiple independent agents review each other',
    supportsLoopback: false,
    defaultStages: ['peer_1', 'peer_2', 'reviewer']
  },
  adaptive_routing: {
    id: 'adaptive_routing',
    label: 'Adaptive Routing',
    description: 'Dynamic routing based on intermediate results',
    supportsLoopback: true,
    defaultStages: ['route', 'process', 'adjust']
  },
  dag: {
    id: 'dag',
    label: 'Directed Acyclic Graph',
    description: 'Flexible stage dependencies with no cycles',
    supportsLoopback: false,
    defaultStages: ['start', 'process', 'end']
  },
  meta_optimization: {
    id: 'meta_optimization',
    label: 'Meta Optimization',
    description: 'Optimization of optimization processes',
    supportsLoopback: true,
    defaultStages: ['optimize_process', 'meta_evaluate', 'refine']
  }
};

export function validatePatternGraph(
  pattern: ExecutionPatternId,
  stages: Array<{ id: string; dependsOn: string[]; maxIterations?: number; budgetLimitUsd?: number }>
): { valid: boolean; errors: string[] } {
  const errors: string[] = [];
  
  // Check for cycles in DAG patterns
  if (pattern === 'dag') {
    const visited = new Set<string>();
    const recStack = new Set<string>();
    
    const hasCycle = (stageId: string): boolean => {
      if (!visited.has(stageId)) {
        visited.add(stageId);
        recStack.add(stageId);
        
        const stage = stages.find(s => s.id === stageId);
        if (stage) {
          for (const dep of stage.dependsOn) {
            if (!visited.has(dep) && hasCycle(dep)) {
              return true;
            } else if (recStack.has(dep)) {
              return true;
            }
          }
        }
      }
      recStack.delete(stageId);
      return false;
    };
    
    for (const stage of stages) {
      if (!visited.has(stage.id) && hasCycle(stage.id)) {
        errors.push(`Cycle detected in stage dependencies involving '${stage.id}'`);
        break;
      }
    }
  }
  
  // Check loopback requirements
  const patternSpec = PATTERN_CATALOG[pattern];
  if (patternSpec.supportsLoopback) {
    for (const stage of stages) {
      // Check if any dependency points to itself (loopback)
      if (stage.dependsOn.includes(stage.id)) {
        if (stage.maxIterations === undefined || stage.budgetLimitUsd === undefined) {
          errors.push(
            `Stage '${stage.id}' has loopback dependency but is missing required maxIterations or budgetLimitUsd`
          );
        }
      }
    }
  }
  
  return {
    valid: errors.length === 0,
    errors
  };
}

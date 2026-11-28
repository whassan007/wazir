import Foundation

/// Synthetic reference extension #1: Robotics telemetry & control-loop optimization.
public struct SyntheticRoboticsExtension: FleetExtensionPlugin {
    public let manifest = FleetExtensionManifest(
        id: "synthetic.robotics",
        name: "Synthetic Robotics Telemetry & Control",
        version: "1.0.0",
        permissions: [.registerOntology, .registerPolicy, .registerEvaluator, .registerWorkflow, .registerCommand]
    )

    public init() {}

    public func registerWorkflows() -> [WorkflowSpecification] {
        [
            WorkflowSpecification(
                id: "robotics.control-loop.optimize",
                objective: "Optimize PID control loop latency while preserving safety envelope",
                inputs: ["sensorTelemetry", "safetyEnvelope"],
                outputs: ["tunedParameters", "simulationReport"],
                stages: [
                    WorkflowStage(id: "baseline", title: "Measure Control Latency", promptTemplate: "Measure baseline loop jitter"),
                    WorkflowStage(id: "tune", title: "Tune Parameters", promptTemplate: "Propose PID gains", dependsOn: ["baseline"]),
                    WorkflowStage(id: "verify", title: "Verify Safety Envelope", promptTemplate: "Check overshoot <= 5%", dependsOn: ["tune"])
                ],
                rubricID: "robotics.safety.rubric"
            )
        ]
    }

    public func registerRubrics() -> [EvaluationRubric] {
        [
            EvaluationRubric(
                id: "robotics.safety.rubric",
                title: "Robotics Control Loop Safety & Latency",
                criteria: [
                    RubricCriterion(id: "latency_ms", name: "Control Loop Latency", weight: 0.5, minimumPassingScore: 0.8),
                    RubricCriterion(id: "safety_envelope", name: "Safety Envelope Compliance", weight: 0.5, minimumPassingScore: 1.0, isNonNegotiableGate: true)
                ]
            )
        ]
    }

    public func registerCustomCommands() -> [String] { ["sim-tune"] }
}

/// Synthetic reference extension #2: Data engineering pipeline & schema-drift repair.
public struct SyntheticDataEngineeringExtension: FleetExtensionPlugin {
    public let manifest = FleetExtensionManifest(
        id: "synthetic.data-engineering",
        name: "Synthetic Data Pipeline & Schema Guard",
        version: "1.0.0",
        permissions: [.registerOntology, .registerPolicy, .registerEvaluator, .registerWorkflow, .registerCommand]
    )

    public init() {}

    public func registerWorkflows() -> [WorkflowSpecification] {
        [
            WorkflowSpecification(
                id: "data.pipeline.repair",
                objective: "Detect and repair upstream schema drift in ETL transform jobs",
                inputs: ["datasetSchema", "transformJob"],
                outputs: ["repairedTransform", "rowValidationReport"],
                stages: [
                    WorkflowStage(id: "inspect", title: "Inspect Schema Drift", promptTemplate: "Diff incoming schema"),
                    WorkflowStage(id: "repair", title: "Repair Transform", promptTemplate: "Update mapping", dependsOn: ["inspect"])
                ],
                rubricID: "data.quality.rubric"
            )
        ]
    }

    public func registerRubrics() -> [EvaluationRubric] {
        [
            EvaluationRubric(
                id: "data.quality.rubric",
                title: "ETL Pipeline Quality & Schema Integrity",
                criteria: [
                    RubricCriterion(id: "schema_match", name: "Schema Compatibility", weight: 0.6, minimumPassingScore: 1.0, isNonNegotiableGate: true),
                    RubricCriterion(id: "row_completeness", name: "Row Completeness", weight: 0.4, minimumPassingScore: 0.95)
                ]
            )
        ]
    }

    public func registerCustomCommands() -> [String] { ["etl-repair"] }
}

/// Generic reference extension demonstrating the complete 12-interface Fleet Core extension lifecycle (Section 20).
public struct GenericDomainReferenceExtension: FleetExtensionPlugin {
    public let manifest = FleetExtensionManifest(
        id: "reference.generic-domain",
        name: "Generic Domain Reference Extension",
        version: "1.0.0",
        permissions: Set(ExtensionPermission.allCases)
    )

    public init() {}

    public func registerWorkflows() -> [WorkflowSpecification] {
        [
            WorkflowSpecification(
                id: "reference.domain.verify",
                objective: "Generic domain verification workflow",
                inputs: ["domainArtifact"],
                outputs: ["validationReport"],
                stages: [
                    WorkflowStage(id: "classify", title: "Classify Domain Artifact", promptTemplate: "Classify input"),
                    WorkflowStage(id: "evaluate", title: "Evaluate Criteria", promptTemplate: "Score against rubric", dependsOn: ["classify"])
                ],
                rubricID: "reference.domain.rubric"
            )
        ]
    }

    public func registerRubrics() -> [EvaluationRubric] {
        [
            EvaluationRubric(
                id: "reference.domain.rubric",
                title: "Generic Domain Quality Rubric",
                criteria: [
                    RubricCriterion(id: "completeness", name: "Completeness", weight: 0.5, minimumPassingScore: 0.8),
                    RubricCriterion(id: "safety_gate", name: "Safety Compliance", weight: 0.5, minimumPassingScore: 1.0, isNonNegotiableGate: true)
                ]
            )
        ]
    }

    public func registerCustomCommands() -> [String] { ["domain-verify"] }
    public func registerTaskCategories() -> [String] { ["domain_classification", "domain_audit"] }
    public func registerModelProviderIDs() -> [String] { ["reference_local_provider"] }
    public func registerWorkerAdapterIDs() -> [String] { ["reference_worker_adapter"] }
    public func registerOrchestrationPatterns() -> [ComposableWorkflowGraph] { [PatternRegistry.defaultGraph(for: .plannerExecutorReviewer)] }
    public func registerImprovementStrategies() -> [String] { ["domain_targeted_repair"] }
    public func registerKnowledgeSources() -> [String] { ["domain_specification_kb"] }
    public func registerArtifactTypes() -> [String] { ["domain_validation_report"] }
    public func registerVisualizationPanels() -> [String] { ["DomainQualityMatrixPanel"] }
    public func registerProjectPolicies() -> [PolicyRule] {
        [PolicyRule(id: "reference.domain.policy", scope: .project, category: .evaluation, title: "Require domain rubric pass", mandatory: true)]
    }
    public func registerEventTriggers() -> [String] { ["on_domain_artifact_updated"] }
    public func registerReleaseGates() -> [String] { ["domain_safety_release_gate"] }
}

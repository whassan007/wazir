import Foundation

public struct RemediationIncidentDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { incidentId }
    public let incidentId: String
    public let category: String
    public let title: String
    public let severity: String
    public let diagnosisConfidence: String
    public let projectId: String
    public let targetMachineId: String
    public let targetModelId: String
    public let failureCount: Int
    public let shareOfFailures: Double
    public let historicalFailedTokens: Int
    public let estimatedTimeImpactMs: Double
    public let sampleErrors: [String]
    public let latestRunIds: [String]
    public let remediationId: String?
    public let remediationState: String
    public let measurementBadge: String
}

public struct RemediationIncidentsResponse: Codable, Sendable, Equatable {
    public let incidents: [RemediationIncidentDTO]
}

public struct IncidentEvidenceRunDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { runId }
    public let runId: String
    public let workPackageId: String?
    public let attemptId: String?
    public let projectId: String
    public let machineId: String
    public let modelId: String
    public let status: String
    public let timestamp: String
    public let baseCommit: String?
    public let command: String?
    public let sanitizedError: String
}

public struct IncidentEvidenceBaselineDTO: Codable, Sendable, Equatable {
    public let badge: String
    public let failureCount: Int
    public let totalRunsInScope: Int
    public let historicalFailedTokens: Int
    public let measurementPeriod: String
}

public struct IncidentEvidenceDetailDTO: Codable, Sendable, Equatable {
    public let incidentId: String
    public let category: String
    public let title: String
    public let diagnosisConfidence: String
    public let measuredBaseline: IncidentEvidenceBaselineDTO
    public let estimatedBenefitNote: String
    public let evidenceRuns: [IncidentEvidenceRunDTO]
}

public struct ExecutableOperationDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { operationId }
    public let operationId: String
    public let type: String
    public let label: String
    public let executable: String?
    public let arguments: [String]?
    public let workingDirectory: String?
    public let targetMachineId: String
    public let timeoutSeconds: Int
    public let risk: String
    public let commandPreviewPosix: String?
    public let commandPreviewPowerShell: String?
}

public struct RemediationExecutionResultDTO: Codable, Sendable, Equatable {
    public let jobId: String
    public let status: String
    public let exitCode: Int?
    public let stdout: String
    public let stderr: String
    public let startedAt: String
    public let finishedAt: String?
}

public struct RemediationVerificationResultDTO: Codable, Sendable, Equatable {
    public let passed: Bool
    public let verifiedAt: String
    public let summary: String
}

public struct RemediationRollbackResultDTO: Codable, Sendable, Equatable {
    public let rolledBack: Bool
    public let rolledBackAt: String
    public let detail: String
}

public struct RemediationTransitionDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(fromState)->\(toState)@\(timestamp)" }
    public let fromState: String
    public let toState: String
    public let timestamp: String
    public let reason: String?
    public let actor: String?
}

public struct RemediationComparisonDTO: Codable, Sendable, Equatable {
    public let remediationId: String
    public let beforeFailureRate: Double?
    public let candidateFailureRate: Double?
    public let verifiedFailureRate: Double?
    public let beforeTokens: Int?
    public let candidateTokens: Int?
    public let verifiedTokens: Int?
    public let summary: String?
    public let improved: Bool?
}

public struct RemediationControlDescriptorDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { action }
    public let action: String
    public let label: String
    public let enabled: Bool
    public let style: String?
    public let reason: String?
}

public struct RemediationPlanDTO: Codable, Sendable, Equatable, Identifiable {
    public var id: String { remediationId }
    public let remediationId: String
    public let incidentId: String
    public let projectId: String
    public let targetMachineId: String
    public let rootCauseClassification: String
    public let diagnosisConfidence: String
    public let repairType: String
    public let title: String
    public let humanExplanation: String
    public let executableOperations: [ExecutableOperationDTO]
    public let workingDirectory: String?
    public let riskLevel: String
    public let state: String
    public let configPatch: String?
    public let codingTask: String?
    public let verificationPlan: String?
    public let rollbackPlan: String?
    public let transitions: [RemediationTransitionDTO]?
    public let controls: [RemediationControlDescriptorDTO]?
    public let comparison: RemediationComparisonDTO?
    public let executionResult: RemediationExecutionResultDTO?
    public let verificationResult: RemediationVerificationResultDTO?
    public let rollbackResult: RemediationRollbackResultDTO?
    public let createdAt: String
    public let updatedAt: String
}

public struct RemediationPipelineDTO: Codable, Sendable, Equatable {
    public let counts: [String: Int]
    public let totalPlans: Int
}

public struct ComponentCompatibilityDTO: Codable, Sendable, Equatable {
    public let compatible: Bool
    public let checkedAt: String
    public let canonicalVersion: String
    public let apiSchemaVersion: String
    public let protocolVersion: String
    public let mismatches: [String]
}

public enum RemediationClipboardFormatter {
    public static func validatedCopyText(for command: String?) -> String? {
        guard let raw = command?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        // Reject multiline text
        if raw.contains("\n") || raw.contains("\r") {
            return nil
        }
        // Reject NBSP
        if raw.contains("\u{00A0}") {
            return nil
        }
        // Reject # comments
        if raw.hasPrefix("#") || raw.contains(" #") {
            return nil
        }
        // Reject Markdown
        if raw.contains("```") || raw.contains("**") || raw.hasPrefix("- ") || raw.hasPrefix("* ") {
            return nil
        }
        // Reject prompt prefixes
        if raw.hasPrefix("$ ") || raw.hasPrefix("> ") || raw.hasPrefix("% ") {
            return nil
        }
        // Reject trailing &
        if raw.hasSuffix("&") {
            return nil
        }
        // Reject unresolved placeholders: <...>, ${...}, {{...}}
        let placeholderPatterns = [
            #"<[^>\s]+>"#,
            #"\$\{[^}]+\}"#,
            #"\{\{[^}]+\}\}"#
        ]
        for pattern in placeholderPatterns {
            if raw.range(of: pattern, options: .regularExpression) != nil {
                return nil
            }
        }
        return raw
    }
}

extension ControlPlaneClient {
    public func getCompatibility() async throws -> ComponentCompatibilityDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["compatibility"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func listRemediationIncidents() async throws -> RemediationIncidentsResponse {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "incidents"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func getIncidentEvidence(incidentId: String) async throws -> IncidentEvidenceDetailDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "incidents", incidentId, "evidence"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func diagnoseIncident(incidentId: String, projectId: String? = nil) async throws -> RemediationPlanDTO {
        struct Body: Encodable { let projectId: String? }
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "incidents", incidentId, "diagnose"])
        let body = try JSONEncoder().encode(Body(projectId: projectId))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func createRemediationPlan(incidentId: String, projectId: String?) async throws -> RemediationPlanDTO {
        struct Body: Encodable { let incidentId: String; let projectId: String? }
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans"])
        let body = try JSONEncoder().encode(Body(incidentId: incidentId, projectId: projectId))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func getRemediationPlan(remediationId: String) async throws -> RemediationPlanDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func preflightRemediationPlan(remediationId: String) async throws -> RemediationPlanDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "preflight"])
        return try await performRequest(url: url, method: "POST", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func approveRemediationPlan(remediationId: String, reason: String) async throws -> RemediationPlanDTO {
        struct Body: Encodable { let reason: String }
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "approve"])
        let body = try JSONEncoder().encode(Body(reason: reason))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func rejectRemediationPlan(remediationId: String, reason: String) async throws -> RemediationPlanDTO {
        struct Body: Encodable { let reason: String }
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "reject"])
        let body = try JSONEncoder().encode(Body(reason: reason))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func cancelRemediationPlan(remediationId: String, reason: String? = nil) async throws -> RemediationPlanDTO {
        struct Body: Encodable { let reason: String? }
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "cancel"])
        let body = try JSONEncoder().encode(Body(reason: reason))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func executeRemediationPlan(remediationId: String) async throws -> RemediationPlanDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "execute"])
        return try await performRequest(url: url, method: "POST", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func verifyRemediationPlan(remediationId: String) async throws -> RemediationPlanDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "verify"])
        return try await performRequest(url: url, method: "POST", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func rollbackRemediationPlan(remediationId: String, reason: String) async throws -> RemediationPlanDTO {
        struct Body: Encodable { let reason: String }
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "rollback"])
        let body = try JSONEncoder().encode(Body(reason: reason))
        return try await performRequest(url: url, method: "POST", body: body, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func compareRemediationPlan(remediationId: String) async throws -> RemediationComparisonDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "plans", remediationId, "compare"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }

    public func getRemediationPipeline() async throws -> RemediationPipelineDTO {
        let url = try configuration.controlCenterURL(pathSegments: ["remediation", "pipeline"])
        return try await performRequest(url: url, method: "GET", body: nil, requiresAuth: true, timeout: configuration.requestTimeout)
    }
}

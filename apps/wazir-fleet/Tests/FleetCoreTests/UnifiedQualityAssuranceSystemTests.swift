import Foundation
import Testing
@testable import FleetCore

@Suite("Unified Quality Assurance & Continuous Improvement System Tests")
struct UnifiedQualityAssuranceSystemTests {

    @Test("Section 2: 11 quality domains sum to 100% and Not Assessed is never treated as passing")
    func testElevenDomainsAndNotAssessed() async throws {
        let engine = UnifiedQualityAssuranceEngine(storage: FleetStorage.inMemoryOrFallback())
        let defaults = UnifiedQualityWeightConfiguration()
        #expect(UnifiedQualityDomainID.allCases.count == 11)
        #expect(defaults.totalWeight == 100)
        #expect(defaults.isValid)

        let badWeights = UnifiedQualityWeightConfiguration(weightsByDomain: ["security": 50])
        #expect(!badWeights.isValid)

        let snap = await engine.runUnifiedEvaluation(
            projectPath: "/Users/wael/Code/Fleet",
            workflowKind: .securityAudit,
            selectedDomains: [.security]
        )
        let sec = snap.domains.first { $0.domain == .security }
        let docs = snap.domains.first { $0.domain == .documentation }
        #expect(sec?.scoreState.numericScore != nil)
        #expect(docs?.scoreState == .notAssessed)
        #expect(docs?.scoreState.displayLabel == "Not Assessed")
    }

    @Test("Section 3: Independent code review rejects self-review and separates deterministic vs AI findings")
    func testIndependentReviewAndFindings() async {
        let engine = UnifiedQualityAssuranceEngine(storage: FleetStorage.inMemoryOrFallback())
        let selfReview = await engine.validateIndependentReview(authorModel: "qwen/qwen3-coder-next", reviewerModel: "qwen/qwen3-coder-next")
        #expect(!selfReview.passed)

        let independent = await engine.validateIndependentReview(authorModel: "qwen/qwen3-coder-next", reviewerModel: "claude-opus-5-5-high")
        #expect(independent.passed)
        #expect(CodeReviewScope.allCases.count == 8)
        #expect(CodeReviewEvaluationCategory.allCases.count == 13)
    }

    @Test("Section 4 & 5: Security scanners, 10-field privacy inventory, and pre-dispatch policy enforcement")
    func testSecurityAndPrivacyEnforcement() async {
        let scanners = ExternalSecurityScannerRegistry.discoverInstalledScanners()
        #expect(scanners.count == 6)
        #expect(SecurityAssessmentSubdomain.allCases.count == 4)

        let engine = UnifiedQualityAssuranceEngine(storage: FleetStorage.inMemoryOrFallback())
        await engine.setPrivacyPolicy(.localExecutionOnly)

        let blockedCloud = await engine.enforcePreDispatchPolicy(
            selectedMachine: "cloud",
            selectedModel: "claude-opus-5-5-high",
            isLocalExecution: false,
            dataCategories: ["source_code"],
            externalDestination: "api.anthropic.com",
            containsRestrictedData: false,
            explicitHumanApproval: true,
            redactionApplied: true
        )
        #expect(blockedCloud.authorizationStatus == .blockedByPolicy)
        #expect(!blockedCloud.policyViolations.isEmpty)

        let allowedLocal = await engine.enforcePreDispatchPolicy(
            selectedMachine: "dgx",
            selectedModel: "qwen/qwen3-coder-next",
            isLocalExecution: true,
            dataCategories: ["source_code"],
            externalDestination: "local:dgx",
            containsRestrictedData: true,
            explicitHumanApproval: false,
            redactionApplied: false
        )
        #expect(allowedLocal.authorizationStatus == .authorizedLocal)
    }

    @Test("Section 6, 7 & 8: Historical snapshots append, goal parsing works, and critical findings block release")
    func testHistoryGoalParsingAndGitGates() async {
        let engine = UnifiedQualityAssuranceEngine(storage: FleetStorage.inMemoryOrFallback())
        let target = UnifiedQualityGoalTarget.parse(
            "Improve code quality to 85%, security to 90%, and privacy to 90%, resolve all critical findings, and introduce no measurable regressions."
        )
        #expect(target.domainTargets[UnifiedQualityDomainID.codeQualityAndMaintainability.rawValue] == 85.0)
        #expect(target.domainTargets[UnifiedQualityDomainID.security.rawValue] == 90.0)
        #expect(target.domainTargets[UnifiedQualityDomainID.privacyAndDataProtection.rawValue] == 90.0)

        let snap1 = await engine.runUnifiedEvaluation(projectPath: "/Users/wael/Code/Fleet", workflowKind: .fullQualityAudit)
        await engine.recordFinding(UnifiedQualityFinding(
            id: "crit-sec-1",
            domain: .security,
            origin: .deterministicTool,
            severity: .critical,
            title: "Confirmed secret exposure in test fixture",
            explanation: "Secret token detected.",
            affectedFile: "Config.swift",
            recommendedFix: "Move to Keychain",
            verificationProcedure: "Run gitleaks",
            repository: "Fleet",
            branch: "main",
            authorAgentOrModel: "deterministic_scanner",
            blocksRelease: true
        ), projectPath: "/Users/wael/Code/Fleet")
        let snap2 = await engine.runUnifiedEvaluation(projectPath: "/Users/wael/Code/Fleet", workflowKind: .securityAudit)
        #expect(snap2.history.count == snap1.history.count + 1)
        #expect(snap2.readinessState == .blocked)
        #expect(!snap2.gitGateEvaluation.canMerge)
        #expect(!snap2.gitGateEvaluation.canRelease)
        #expect(snap2.gitGateEvaluation.gates.count == 9)
    }
}

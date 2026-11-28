import Foundation
import Testing
@testable import FleetCore

@Suite("Fleet Generic Audit, Assurance & Continuous Engineering Improvement")
struct GenericAuditAndAssuranceTests {

    @Test("1 & 2: Audits persist across restarts and reconcile findings without duplication")
    func testPersistenceAndFindingReconciliation() async throws {
        let storage = try FleetStorage(location: .inMemory)
        let engine1 = GenericAuditAssuranceEngine(storage: storage)

        let finding = AuditFinding(
            canonicalFindingID: AuditFinding.makeCanonicalID(projectID: "proj", controlID: "ARCH-01", title: "Tight coupling", primaryFile: "App.swift"),
            projectID: "proj", title: "Tight coupling", description: "UI calls DB directly",
            severity: .high, confidence: 0.9, state: .confirmed,
            associatedProfileIDs: ["system_architecture"], associatedDomainIDs: ["arch.modularity"],
            controlID: "ARCH-01", affectedFiles: ["App.swift"], reproducibilityInfo: "Inspect App.swift"
        )
        _ = try await engine1.executeAudit(projectID: "proj", repositoryPath: "/tmp", profileID: "system_architecture", discoveredFindings: [finding])
        _ = try await engine1.executeAudit(projectID: "proj", repositoryPath: "/tmp", profileID: "system_architecture", discoveredFindings: [finding])

        // Simulate app restart with a fresh engine on the same FleetStorage
        let engine2 = GenericAuditAssuranceEngine(storage: storage)
        #expect(await engine2.allFindings().count == 1)
        #expect(await engine2.allSnapshots().count == 2)

        // Backup & restore verification
        let backup = try await engine2.exportDatabaseBackupJSON()
        let engine3 = GenericAuditAssuranceEngine()
        try await engine3.restoreFromBackupJSON(backup)
        #expect(await engine3.allFindings().count == 1)
    }

    @Test("3, 4 & 5: Strict verification gate rejects self-approval and docs/scripts, and reopens regressions")
    func testVerificationGateAndRegressionReopen() async throws {
        let engine = GenericAuditAssuranceEngine()
        let cid = AuditFinding.makeCanonicalID(projectID: "proj", controlID: "QUAL-01", title: "Missing test", primaryFile: "Foo.swift")
        let f = AuditFinding(
            canonicalFindingID: cid, projectID: "proj", title: "Missing test", description: "Needs test",
            severity: .high, confidence: 0.95, state: .confirmed,
            associatedProfileIDs: ["software_quality"], associatedDomainIDs: ["qual.tests"],
            controlID: "QUAL-01", affectedFiles: ["Foo.swift"], reproducibilityInfo: "Run swift test"
        )
        _ = try await engine.executeAudit(projectID: "proj", repositoryPath: "/tmp", profileID: "software_quality", discoveredFindings: [f])

        // Reject self-approval by implementer
        let selfVer = VerificationResult(
            findingID: cid, implementerAgentID: "agent-1", verifierAgentID: "agent-1", passed: true,
            evidence: [AuditEvidence(kind: .unitOrIntegrationTest, command: "swift test", exitCode: 0, resultSummary: "ok")],
            summary: "self"
        )
        await #expect(throws: FleetError.self) {
            _ = try await engine.transitionFinding(canonicalID: cid, to: .resolved, actorID: "agent-1", reason: "done", verification: selfVer)
        }

        // Reject generated doc/script or model observation claim
        let docOnlyVer = VerificationResult(
            findingID: cid, implementerAgentID: "agent-1", verifierAgentID: "agent-2", passed: true,
            evidence: [AuditEvidence(kind: .generatedScriptOrDocOrPlan, command: "echo plan", exitCode: 0, resultSummary: "plan written")],
            summary: "doc only"
        )
        await #expect(throws: FleetError.self) {
            _ = try await engine.transitionFinding(canonicalID: cid, to: .resolved, actorID: "agent-2", reason: "done", verification: docOnlyVer)
        }

        // Accept independent deterministic verification
        let validVer = VerificationResult(
            findingID: cid, implementerAgentID: "agent-1", verifierAgentID: "agent-2", passed: true,
            evidence: [AuditEvidence(kind: .unitOrIntegrationTest, command: "swift test", exitCode: 0, resultSummary: "12 passed")],
            summary: "Verified"
        )
        let resolved = try await engine.transitionFinding(canonicalID: cid, to: .resolved, actorID: "agent-2", reason: "verified", verification: validVer)
        #expect(resolved.state == .resolved)

        // Regression in subsequent audit reopens the resolved finding
        _ = try await engine.executeAudit(projectID: "proj", repositoryPath: "/tmp", profileID: "software_quality", discoveredFindings: [f])
        #expect(await engine.allFindings().first?.state == .reopened)
    }

    @Test("6, 7, 8 & 9: Unknown controls stay unknown, mandatory gates override score, and rubric tampering is blocked")
    func testScoringTransparencyUnknownControlsAndGovernance() async throws {
        let engine = GenericAuditAssuranceEngine()
        let fCrit = AuditFinding(
            canonicalFindingID: "FND-CRIT-1", projectID: "proj", title: "Critical leak", description: "Key exposed",
            severity: .critical, confidence: 1.0, state: .confirmed,
            associatedProfileIDs: ["security"], associatedDomainIDs: ["sec.controls"],
            controlID: "SEC-01", affectedFiles: ["Env.swift"], reproducibilityInfo: "grep sk-"
        )
        // Only SEC-02 passed; SEC-01 left unassessed -> must remain .unknown (0 credit)
        let snap1 = try await engine.executeAudit(
            projectID: "proj", repositoryPath: "/tmp", profileID: "security",
            assessments: [ControlAssessment(controlID: "SEC-02", domainID: "sec.controls", status: .passed, weight: 0.5, rationale: "Passed")],
            discoveredFindings: [fCrit]
        )
        #expect(snap1.scoreBreakdown.unknownControlCount == 1)
        #expect(snap1.scoreBreakdown.overallVerifiedScore == 50.0)
        #expect(!snap1.scoreBreakdown.mandatoryGatesPassed)

        // Attempting to change weights without an AuditDecision must throw
        var modifiedProfile = await engine.profile("security")!
        modifiedProfile.domains[0].controls[0].weight = 0.01
        await #expect(throws: FleetError.self) {
            try await engine.registerOrUpdateProfile(modifiedProfile, governanceDecision: nil)
        }

        // Rubric version change marks discontinuity
        var v2 = await engine.profile("security")!
        v2.version = "2.0.0"
        try await engine.registerOrUpdateProfile(v2, governanceDecision: AuditDecision(actorID: "lead", action: "upgrade_rubric", rationale: "v2"))
        let snap2 = try await engine.executeAudit(projectID: "proj", repositoryPath: "/tmp", profileID: "security")
        #expect(!snap2.scoreBreakdown.rubricComparableWithPrevious)
        #expect(snap2.scoreBreakdown.discontinuityReason != nil)
    }

    @Test("10, 11 & 12: Security & Privacy cross-reference, custom non-Swift profile, and secret redaction")
    func testSecurityPrivacyCustomNonSwiftRepoAndRedaction() async throws {
        let engine = GenericAuditAssuranceEngine()

        // Custom Python/Node audit profile on non-Swift repo
        let tempPyRepo = FileManager.default.temporaryDirectory.appendingPathComponent("py-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempPyRepo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPyRepo) }
        try Data("print('hello')\n".utf8).write(to: tempPyRepo.appendingPathComponent("app.py"))

        let customProfile = AuditProfile(
            id: "custom_python", kind: .customUserDefined, title: "Python Service Audit",
            domains: [AuditDomain(id: "py.lint", name: "Python Quality", weight: 1.0, controls: [
                AuditControl(id: "PY-01", domainID: "py.lint", title: "Ruff / Pytest", description: "Check Python code", applicableTechnologies: ["python"], weight: 1.0)
            ])]
        )
        try await engine.registerOrUpdateProfile(customProfile, governanceDecision: nil)

        let rawEvidence = AuditEvidence(kind: .staticAnalysis, command: "ruff check", resultSummary: "Found token sk-1234567890abcdef1234567890 and alice@example.com in /Users/wael/secret")
        let pySnap = try await engine.executeAudit(
            projectID: "py-service", repositoryPath: tempPyRepo.path, profileID: "custom_python",
            assessments: [ControlAssessment(controlID: "PY-01", domainID: "py.lint", status: .passed, weight: 1.0, evidenceIDs: [rawEvidence.id], rationale: "ruff ok")],
            evidence: [rawEvidence]
        )
        #expect(pySnap.scoreBreakdown.overallVerifiedScore == 100.0)

        let exportDir = try await engine.exportPortableArtifacts(to: tempPyRepo.path, publicSanitized: true)
        let findingsJSON = try String(contentsOf: exportDir.appendingPathComponent("findings/findings.json"), encoding: .utf8)
        #expect(!findingsJSON.contains("sk-1234567890abcdef"))
        #expect(!findingsJSON.contains("alice@example.com"))

        // Security & Privacy cross-reference deduplication
        let sharedID = AuditFinding.makeCanonicalID(projectID: "shared", controlID: "SEC-01", title: "Unredacted log", primaryFile: "Log.py")
        _ = try await engine.executeAudit(projectID: "shared", repositoryPath: tempPyRepo.path, profileID: "security", discoveredFindings: [
            AuditFinding(canonicalFindingID: sharedID, projectID: "shared", title: "Unredacted log", description: "Leak", severity: .high, confidence: 0.9, associatedProfileIDs: ["security"], associatedDomainIDs: ["sec.controls"], controlID: "SEC-01", affectedFiles: ["Log.py"], reproducibilityInfo: "run")
        ])
        _ = try await engine.executeAudit(projectID: "shared", repositoryPath: tempPyRepo.path, profileID: "privacy", discoveredFindings: [
            AuditFinding(canonicalFindingID: sharedID, projectID: "shared", title: "Unredacted log", description: "Leak", severity: .high, confidence: 0.9, associatedProfileIDs: ["privacy"], associatedDomainIDs: ["priv.controls"], controlID: "PRIV-01", affectedFiles: ["Log.py"], reproducibilityInfo: "run")
        ])
        let merged = await engine.allFindings().first { $0.canonicalFindingID == sharedID }
        #expect(merged?.associatedProfileIDs == ["security", "privacy"])
    }

    @Test("13 & 15: Bounded improvement loop stops on budget exhaustion & Fleet self-audit pilot runs")
    func testBoundedLoopAndFleetSelfAuditPilot() async throws {
        let engine = GenericAuditAssuranceEngine()
        let obj = ImprovementObjective(projectID: "fleet", profileID: "system_architecture", title: "Reach 85/100", baselineScore: 57.0, targetScore: 85.0, maxIterations: 5, maxCostUSD: 2.0)

        let cycles = try await engine.runBoundedImprovementLoop(objective: obj, repositoryPath: "/tmp") { iter, _ in
            ([ControlAssessment(controlID: "ARCH-01", domainID: "arch.modularity", status: .partial(fraction: 0.5), weight: 0.5, rationale: "partial \(iter)")], [], 1.5, 500)
        }
        // Cycle 1 costs $1.50, Cycle 2 costs $1.50 -> $3.00 >= $2.00 budget -> stops reliably at cycle 2
        #expect(cycles.count == 2)
        #expect(cycles.last?.stopReason?.contains("Cost budget exhausted") == true)

        // Fleet Self-Audit Pilot
        let tempPilot = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-pilot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempPilot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempPilot) }

        let pilotSnaps = try await engine.runFleetSelfAuditPilot(projectPath: tempPilot.path)
        #expect(pilotSnaps.count == 5)
        #expect(pilotSnaps.first { $0.run.profileID == "system_architecture" }?.scoreBreakdown.provisionalBaselineScore == 57.0)
        #expect(pilotSnaps.first { $0.run.profileID == "data_architecture" }?.scoreBreakdown.provisionalBaselineScore == 58.0)
        #expect(FileManager.default.fileExists(atPath: tempPilot.appendingPathComponent("reports/audits/latest/index.html").path))
    }

    @Test("executeAudit handles duplicate controlID assessments without trapping")
    func testExecuteAuditDuplicateControlIDsDoesNotTrap() async throws {
        let engine = GenericAuditAssuranceEngine()
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-dup-ctrl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let dupAssessments = [
            ControlAssessment(controlID: "ARCH-01", domainID: "arch.modularity", status: .failed, weight: 0.5, rationale: "first"),
            ControlAssessment(controlID: "ARCH-01", domainID: "arch.modularity", status: .passed, weight: 0.5, rationale: "latest")
        ]
        let snap = try await engine.executeAudit(
            projectID: "dup-ctrl-test",
            repositoryPath: tempDir.path,
            profileID: "system_architecture",
            assessments: dupAssessments
        )
        #expect(snap.scoreBreakdown.overallVerifiedScore > 0)
    }
}

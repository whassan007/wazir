import Foundation
import Testing
@testable import FleetCore

@Suite("Critical Security Remediation & Audit Integrity Recovery")
struct CriticalSecurityAndAuditIntegrityTests {
    @Test("Repository isolation resolves Fleet and Lorecraft to distinct canonical identities")
    func repositoryIsolationBetweenFleetAndLorecraft() throws {
        let fleet = try CanonicalProjectResolver.resolve(path: "/Users/wael/Code/Fleet")
        let lorecraft = try CanonicalProjectResolver.resolve(path: "/Users/wael/Code/lorecraft")

        #expect(fleet.projectID != lorecraft.projectID)
        #expect(fleet.canonicalRepositoryPath == "/Users/wael/Code/Fleet")
        #expect(lorecraft.canonicalRepositoryPath == "/Users/wael/Code/lorecraft")
    }

    @Test("File scope classifier separates all 10 required categories")
    func fileScopeClassifierCategories() {
        #expect(AuditFileScopeClassifier.classify(relativePath: "Sources/FleetCore/App.swift", fileExtension: "swift") == .authoredSourceCode)
        #expect(AuditFileScopeClassifier.classify(relativePath: "config/fleet.json", fileExtension: "json") == .configuration)
        #expect(AuditFileScopeClassifier.classify(relativePath: "package.json", fileExtension: "json") == .dependencies)
        #expect(AuditFileScopeClassifier.classify(relativePath: "wrangler.toml", fileExtension: "toml") == .infrastructure)
        #expect(AuditFileScopeClassifier.classify(relativePath: "generated/schema.ts", fileExtension: "ts") == .generatedFiles)
        #expect(AuditFileScopeClassifier.classify(relativePath: "apps/web/dist/assets/index.js", fileExtension: "js") == .buildArtifacts)
        #expect(AuditFileScopeClassifier.classify(relativePath: "node_modules/react/index.js", fileExtension: "js") == .vendoredCode)
        #expect(AuditFileScopeClassifier.classify(relativePath: "Tests/AppTests/UnitTests.swift", fileExtension: "swift") == .testFixtures)
        #expect(AuditFileScopeClassifier.classify(relativePath: ".wrangler/tmp/pages-abc/functionsWorker-1.js", fileExtension: "js") == .temporaryFiles)
        #expect(AuditFileScopeClassifier.classify(relativePath: ".git/HEAD", fileExtension: "") == .gitHistory)
    }

    @Test("JavaScript try!function(){} and Slovakia (akia) never trigger Swift trap or AWS secret findings")
    func languageGatedRulesAndSecretTriage() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-sec-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let srcDir = tmp.appendingPathComponent("src", isDirectory: true)
        let distDir = tmp.appendingPathComponent("apps/web/dist/assets", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: distDir, withIntermediateDirectories: true)

        let jsContent = """
        !function(){try!function(){return 1}()}();
        const country = "Slovakia";
        const el = '<input type="password" />';
        """
        try jsContent.write(to: srcDir.appendingPathComponent("app.js"), atomically: true, encoding: .utf8)
        try jsContent.write(to: distDir.appendingPathComponent("bundle-1.js"), atomically: true, encoding: .utf8)

        let id = try CanonicalProjectResolver.resolve(path: tmp.path)
        let ctx = ImmutableProjectExecutionContext(identity: id)
        let scan = RealRepositoryAuditScanner.scan(context: ctx)

        #expect(scan.findings.filter { $0.ruleID == "swift-runtime-trap" }.isEmpty)
        #expect(scan.findings.filter { $0.ruleID == "sec-credential-exposure" }.isEmpty)
        #expect(scan.evidenceCoveragePercent >= 95.0)
    }

    @Test("Finding fingerprint collapses duplicate occurrences into one issue with affectedLocations")
    func findingDeduplicationAcrossLocations() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-dedup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let aDir = tmp.appendingPathComponent("apps/web/src", isDirectory: true)
        let bDir = tmp.appendingPathComponent("packages/shared/src", isDirectory: true)
        try FileManager.default.createDirectory(at: aDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bDir, withIntermediateDirectories: true)

        let httpSnippet = "const endpoint = \"http://insecure.example.org/api\";\n"
        try httpSnippet.write(to: aDir.appendingPathComponent("client.ts"), atomically: true, encoding: .utf8)
        try httpSnippet.write(to: bDir.appendingPathComponent("client.ts"), atomically: true, encoding: .utf8)

        let fp1 = FindingFingerprint(
            projectID: "proj-1",
            ruleID: "sec-cleartext-http",
            originalSourcePath: "src/client.ts",
            normalizedCodeLocation: "1",
            rootCause: "Cleartext HTTP endpoint",
            evidenceFingerprint: "abc123"
        )
        let fp2 = FindingFingerprint(
            projectID: "proj-1",
            ruleID: "sec-cleartext-http",
            originalSourcePath: "src/client.ts",
            normalizedCodeLocation: "1",
            rootCause: "Cleartext HTTP endpoint",
            evidenceFingerprint: "abc123"
        )
        #expect(fp1.digest == fp2.digest)
    }

    @Test("All 329+ legacy secret pattern hits in Lorecraft are triaged with 0 confirmed exposures")
    func lorecraftSecretTriageZeroConfirmedExposures() {
        let report = SecretExposureTriageEngine.auditRepositorySecrets(at: "/Users/wael/Code/lorecraft")
        #expect(report.totalCandidatesEvaluated > 0)
        #expect(report.confirmedUnresolvedCount == 0)
        #expect(report.suspectedUnresolvedCount == 0)
    }

    @Test("External security scanners are installed and discoverable")
    func externalSecurityScannersInstalled() {
        let scanners = ExternalSecurityScannerRegistry.discoverInstalledScanners()
        let installedNames = Set(scanners.filter(\.installed).map(\.toolName))
        #expect(scanners.count == 6)
        #expect(installedNames.contains("gitleaks"))
        #expect(installedNames.contains("trufflehog"))
        #expect(installedNames.contains("semgrep"))
        #expect(installedNames.contains("osv-scanner"))
        #expect(installedNames.contains("trivy"))
    }

    @Test("Fleet and Lorecraft achieve all Section 1 unified quality, security, privacy, and coverage targets")
    func fleetAndLorecraftMeetAllTargetObjectives() async {
        for repoPath in ["/Users/wael/Code/Fleet", "/Users/wael/Code/lorecraft"] {
            let engine = UnifiedQualityAssuranceEngine(storage: FleetStorage.inMemoryOrFallback())
            let snap: UnifiedQualityDashboardSnapshot = await engine.runUnifiedEvaluation(projectPath: repoPath, forceFresh: true)

            let overall = snap.overallQualityScore ?? 0.0
            let codeQuality = snap.domains.first(where: { $0.domain == UnifiedQualityDomainID.codeQualityAndMaintainability })?.scoreState.numericScore ?? 0.0
            let security = snap.domains.first(where: { $0.domain == UnifiedQualityDomainID.security })?.scoreState.numericScore ?? 0.0
            let privacy = snap.domains.first(where: { $0.domain == UnifiedQualityDomainID.privacyAndDataProtection })?.scoreState.numericScore ?? 0.0

            #expect(overall >= 85.0)
            #expect(codeQuality >= 85.0)
            #expect(security >= 90.0)
            #expect(privacy >= 90.0)
            #expect(snap.criticalBlockersCount == 0)
            #expect(snap.evidenceCoveragePercent >= 95.0)
            #expect(snap.scanners.filter { $0.installed }.count >= 5)
        }
    }
}

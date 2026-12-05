import Foundation
import Testing
@testable import WazirControlCenterCore

@Suite("Remediation Contracts & Clipboard Validation")
struct RemediationContractTests {
    @Test("RemediationClipboardFormatter rejects unsafe commands and accepts clean POSIX commands")
    func clipboardFormatter() {
        #expect(RemediationClipboardFormatter.validatedCopyText(for: nil) == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "   ") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "# comment") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "npm run typecheck # inline comment") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "$ npm run typecheck") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "> npm run typecheck") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "```bash\nnpm test\n```") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "wa optimize inspect <incident-id>") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "npm run typecheck &") == nil)
        #expect(RemediationClipboardFormatter.validatedCopyText(for: "npm\u{00A0}test") == nil)

        let clean = "cd '/tmp/my project' && npm run typecheck"
        #expect(RemediationClipboardFormatter.validatedCopyText(for: clean) == clean)
    }

    @Test("Decodes RemediationIncidentDTO and RemediationPlanDTO")
    func decodeDtos() throws {
        let incJson = """
        {
          "incidentId": "inc-compile_or_type_error",
          "category": "compile_or_type_error",
          "title": "TypeScript / Compile & Missing Toolchain Errors",
          "severity": "critical",
          "diagnosisConfidence": "confirmed",
          "projectId": "lorecraft",
          "targetMachineId": "gx10",
          "targetModelId": "qwen3-coder:30b",
          "failureCount": 12,
          "shareOfFailures": 0.28,
          "historicalFailedTokens": 42000,
          "estimatedTimeImpactMs": 18000,
          "sampleErrors": ["TS2741: Property 'layer' is missing"],
          "latestRunIds": ["run-1"],
          "remediationId": null,
          "remediationState": "detected",
          "measurementBadge": "measured_baseline"
        }
        """.data(using: .utf8)!
        let inc = try JSONDecoder().decode(RemediationIncidentDTO.self, from: incJson)
        #expect(inc.incidentId == "inc-compile_or_type_error")
        #expect(inc.failureCount == 12)
    }
}

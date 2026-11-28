import Foundation
import Testing
@testable import FleetCore

@Suite("Prompt Evolution, Loop Observability & Synchronized Execution Controls")
struct PromptEvolutionAndLoopObservabilityTests {

    @Test("1. Five successive loops produce five identifiable loop records")
    func test01_FiveSuccessiveLoopsProduceFiveRecords() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        var s = await sm.startSession(projectID: "proj-1", initialPrompt: "Initial goal: build feature X")
        for i in 1...5 {
            s = try await sm.proposeLoopIteration(
                projectID: "proj-1",
                sessionID: s.sessionID,
                proposedPrompt: "Initial goal: build feature X\n- Step \(i): add module \(i)",
                proposedByModel: "nemotron-3.5-lightning",
                providerID: "jetson",
                workerID: "jetson",
                changeSummary: "Added step \(i)"
            )
        }
        #expect(s.loops.count == 5)
        #expect(s.loops.map(\.loopIndex) == [1, 2, 3, 4, 5])
        #expect(s.revisions.count == 6) // R0 + R1..R5
        #expect(s.counters.improvementLoopsCompleted == 5)
    }

    @Test("2. Identical prompts do not create false unique revisions")
    func test02_IdenticalPromptsDoNotCreateFalseUniqueRevisions() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        var s = await sm.startSession(projectID: "proj-2", initialPrompt: "Build API endpoint /health")
        s = try await sm.proposeLoopIteration(
            projectID: "proj-2",
            sessionID: s.sessionID,
            proposedPrompt: "Build API endpoint /health",
            proposedByModel: "qwen3-30b-a3b",
            providerID: "studio",
            workerID: "studio",
            changeSummary: "Duplicate proposal"
        )
        #expect(s.loops.count == 1)
        #expect(s.loops[0].wasExactDuplicate)
        #expect(!s.loops[0].producedNewUniqueRevision)
        #expect(s.revisions.count == 1)
        #expect(s.counters.duplicateProposals == 1)
    }

    @Test("3. Formatting-only changes are correctly identified while preserving code")
    func test03_FormattingOnlyChangesIdentified() async throws {
        let p1 = "Goal: Optimize cache\n\n```swift\nlet x = 1\n```\n- Keep tests green"
        let p2 = "Goal: Optimize cache   \n\n\n```swift\nlet x = 1\n```\n\n- Keep tests green   "
        let rev1 = ImmutablePromptRevision(projectID: "p", sessionID: "s", goalID: "g", loopIndex: 0, revisionNumber: 0, promptContent: p1, createdByModel: "h", providerID: "u", workerID: "m", changeSummary: "init")
        let rev2 = ImmutablePromptRevision(projectID: "p", sessionID: "s", goalID: "g", loopIndex: 1, revisionNumber: 1, parentRevisionID: rev1.revisionID, promptContent: p2, createdByModel: "m", providerID: "u", workerID: "m", changeSummary: "fmt")
        let cmp = PromptComparisonEngine.compare(base: rev1, target: rev2)
        #expect(cmp.semanticDiff.classification == .formattingOnlyChange)
        #expect(rev1.normalizedPromptHash == rev2.normalizedPromptHash)
        #expect(rev1.promptHash != rev2.promptHash)
        #expect(rev2.promptContent == p2) // Original executable content never mutated
    }

    @Test("4. Historical prompts remain immutable")
    func test04_HistoricalPromptsRemainImmutable() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-4", initialPrompt: "Original R0 text")
        let r0Hash = s0.revisions[0].promptHash
        let s1 = try await sm.proposeLoopIteration(
            projectID: "proj-4",
            sessionID: s0.sessionID,
            proposedPrompt: "Revised R1 text with extra requirement",
            proposedByModel: "codex",
            providerID: "codex",
            workerID: "codex",
            changeSummary: "R1"
        )
        #expect(s1.revisions[0].promptContent == "Original R0 text")
        #expect(s1.revisions[0].promptHash == r0Hash)
        #expect(s1.revisions[1].promptContent == "Revised R1 text with extra requirement")
    }

    @Test("5. Exact UTC ISO-8601 millisecond timestamps survive persistence and reload")
    func test05_ExactTimestampsSurvivePersistenceAndReload() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let sm1 = AuthoritativePromptExecutionStateMachine(storage: storage)
        let s0 = await sm1.startSession(projectID: "proj-5", initialPrompt: "Timestamp persistence check")
        let utc = s0.revisions[0].createdAt
        #expect(utc.hasSuffix("Z"))
        #expect(utc.contains("."))
        #expect(ExactTimestampFormatter.parseUTC(utc) != nil)

        let sm2 = AuthoritativePromptExecutionStateMachine(storage: storage)
        let reloaded = await sm2.loadSessions(forProject: "proj-5")
        #expect(reloaded.count == 1)
        #expect(reloaded[0].revisions[0].createdAt == utc)
    }

    @Test("6. All equivalent approval controls remain synchronized via shared stateVersion")
    func test06_EquivalentApprovalControlsSynchronized() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-6", initialPrompt: "Sync approval check")
        let approved = try await sm.approvePrompt(
            projectID: "proj-6",
            sessionID: s0.sessionID,
            revisionID: s0.activeRevisionID,
            expectedStateVersion: s0.stateVersion,
            idempotencyKey: "btn-1"
        )
        #expect(approved.revisions[0].visualState == .approved)
        #expect(approved.stateVersion == s0.stateVersion + 1)
        let fetched = await sm.session(projectID: "proj-6", sessionID: s0.sessionID)
        #expect(fetched?.revisions[0].visualState == .approved)
        #expect(fetched?.stateVersion == approved.stateVersion)
    }

    @Test("7. Double-clicking approval does not execute a prompt twice")
    func test07_DoubleClickApprovalDoesNotExecuteTwice() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-7", initialPrompt: "Idempotent execution")
        let first = try await sm.approveAndExecute(
            projectID: "proj-7",
            sessionID: s0.sessionID,
            revisionID: s0.activeRevisionID,
            expectedStateVersion: s0.stateVersion,
            idempotencyKey: "double-click-key"
        )
        let second = try await sm.approveAndExecute(
            projectID: "proj-7",
            sessionID: s0.sessionID,
            revisionID: s0.activeRevisionID,
            expectedStateVersion: s0.stateVersion,
            idempotencyKey: "double-click-key"
        )
        #expect(first.createdAttempt != nil)
        #expect(second.createdAttempt == nil)
        #expect(second.session.attempts.count == 1)
    }

    @Test("8. Concurrent approvals with different keys do not create duplicate executions")
    func test08_ConcurrentApprovalsDoNotCreateDuplicateExecutions() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-8", initialPrompt: "Concurrent approval guard")
        let revID = s0.activeRevisionID
        let ver = s0.stateVersion

        async let t1 = try? sm.approveAndExecute(projectID: "proj-8", sessionID: s0.sessionID, revisionID: revID, expectedStateVersion: ver, idempotencyKey: "k1")
        async let t2 = try? sm.approveAndExecute(projectID: "proj-8", sessionID: s0.sessionID, revisionID: revID, expectedStateVersion: ver, idempotencyKey: "k2")
        let (r1, r2) = await (t1, t2)
        let createdCount = [r1?.createdAttempt, r2?.createdAttempt].compactMap { $0 }.count
        #expect(createdCount == 1)
        let finalSession = await sm.session(projectID: "proj-8", sessionID: s0.sessionID)
        #expect(finalSession?.attempts.count == 1)
    }

    @Test("9. Approval of a stale revision is rejected")
    func test09_StaleRevisionApprovalRejected() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-9", initialPrompt: "R0")
        let r0ID = s0.activeRevisionID
        let r0Ver = s0.stateVersion
        let s1 = try await sm.proposeLoopIteration(
            projectID: "proj-9",
            sessionID: s0.sessionID,
            proposedPrompt: "R1 updated",
            proposedByModel: "nemotron",
            providerID: "jetson",
            workerID: "jetson",
            changeSummary: "Update"
        )
        #expect(s1.activeRevisionID != r0ID)

        var threwStale = false
        do {
            _ = try await sm.approvePrompt(
                projectID: "proj-9",
                sessionID: s0.sessionID,
                revisionID: r0ID,
                expectedStateVersion: r0Ver,
                idempotencyKey: "stale-key"
            )
        } catch let err as StateCommandError {
            if case .staleStateVersion = err { threwStale = true }
            if case .staleRevisionSelection = err { threwStale = true }
        }
        #expect(threwStale)
    }

    @Test("10. Selecting a historical revision inspects it without executing or mutating active prompt")
    func test10_SelectingHistoricalRevisionDoesNotExecute() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-10", initialPrompt: "R0")
        let r0ID = s0.activeRevisionID
        let s1 = try await sm.proposeLoopIteration(
            projectID: "proj-10",
            sessionID: s0.sessionID,
            proposedPrompt: "R1",
            proposedByModel: "qwen",
            providerID: "studio",
            workerID: "studio",
            changeSummary: "R1"
        )
        let inspected = try await sm.inspectHistoricalRevision(projectID: "proj-10", sessionID: s0.sessionID, revisionID: r0ID)
        #expect(inspected.inspectedRevisionID == r0ID)
        #expect(inspected.activeRevisionID == s1.activeRevisionID)
        #expect(inspected.attempts.isEmpty)
    }

    @Test("11. A changed prompt requires a new approval under manual policy")
    func test11_ChangedPromptRequiresNewApproval() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        var s = await sm.startSession(projectID: "proj-11", approvalPolicy: .manual, initialPrompt: "Approved base prompt")
        s = try await sm.approvePrompt(projectID: "proj-11", sessionID: s.sessionID, revisionID: s.activeRevisionID, expectedStateVersion: s.stateVersion, idempotencyKey: "app-1")
        #expect(s.revisions[0].visualState == .approved)

        s = try await sm.editDraftPrompt(projectID: "proj-11", sessionID: s.sessionID, newPromptContent: "Modified prompt content", expectedStateVersion: s.stateVersion)
        #expect(s.activeRevision?.visualState == .awaitingApproval)
        #expect(s.approvals.contains { $0.decision == .invalidatedByEdit })
    }

    @Test("12. Model fallback produces a new attempt without creating a false revision")
    func test12_ModelFallbackProducesNewAttemptWithoutFalseRevision() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-12", initialPrompt: "Run fallback test")
        let exec = try await sm.approveAndExecute(
            projectID: "proj-12",
            sessionID: s0.sessionID,
            revisionID: s0.activeRevisionID,
            expectedStateVersion: s0.stateVersion,
            idempotencyKey: "run-1",
            modelID: "nemotron-3.5-lightning",
            providerID: "jetson",
            workerID: "jetson"
        )
        let attempt1 = exec.createdAttempt!
        let sFailed = try await sm.completeAttempt(
            projectID: "proj-12",
            sessionID: s0.sessionID,
            attemptID: attempt1.attemptID,
            succeeded: false,
            tokensUsed: 120,
            costUSD: 0.0,
            durationSeconds: 2.5,
            sequenceNumber: 2,
            errorMessage: "Jetson timeout"
        )
        let fb = try await sm.recordFallbackAttempt(
            projectID: "proj-12",
            sessionID: s0.sessionID,
            revisionID: sFailed.activeRevisionID,
            modelID: "qwen3-30b-a3b",
            providerID: "studio",
            workerID: "studio",
            fallbackReason: "Jetson timeout",
            sequenceNumber: 3
        )
        #expect(fb.session.revisions.count == 1)
        #expect(fb.session.attempts.count == 2)
        #expect(fb.attempt.attemptNumber == 2)
        #expect(fb.attempt.isFallbackAttempt)
        #expect(fb.session.counters.modelFallbackAttempts == 1)
    }

    @Test("13 & 14. Application restart restores complete timeline and reconciles interrupted attempts without duplicate side effects")
    func test13And14_RestartRestoresTimelineAndReconcilesInterruptedAttempts() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let sm1 = AuthoritativePromptExecutionStateMachine(storage: storage)
        let s0 = await sm1.startSession(projectID: "proj-13", initialPrompt: "Long running task")
        _ = try await sm1.approveAndExecute(
            projectID: "proj-13",
            sessionID: s0.sessionID,
            revisionID: s0.activeRevisionID,
            expectedStateVersion: s0.stateVersion,
            idempotencyKey: "start-before-crash"
        )

        // Simulate restart with fresh state machine instance reading the same storage
        let sm2 = AuthoritativePromptExecutionStateMachine(storage: storage)
        let restored = await sm2.loadSessions(forProject: "proj-13")
        #expect(restored.count == 1)
        #expect(restored[0].executionPhase == .paused)
        #expect(restored[0].attempts.count == 1)
        #expect(restored[0].attempts[0].status == .interrupted)
    }

    @Test("15. Stagnation detection pauses an eligible nonproductive loop")
    func test15_StagnationDetectionPausesNonproductiveLoop() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let policy = StagnationPolicy(warnAfterUnchangedLoops: 2, pauseAfterNoVerifiedImprovementLoops: 3)
        var s = await sm.startSession(projectID: "proj-15", initialPrompt: "Base prompt", stagnationPolicy: policy)
        for _ in 1...3 {
            s = try await sm.proposeLoopIteration(
                projectID: "proj-15",
                sessionID: s.sessionID,
                proposedPrompt: "Base prompt",
                proposedByModel: "critic",
                providerID: "jetson",
                workerID: "jetson",
                changeSummary: "No change"
            )
        }
        #expect(s.executionPhase == .paused)
        #expect(s.stoppingReason == .stagnationDetected)
    }

    @Test("16 & 17. Track B distinguishes verified improvements from model claims and never fabricates missing scores")
    func test16And17_TwoTrackEvaluationAndMissingEvidence() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        var s = await sm.startSession(projectID: "proj-16", initialPrompt: "Fix security issue #1")
        let issue = TrackedProjectIssue(
            issueID: "SEC-001",
            title: "Missing auth check",
            severity: .critical,
            firstSeenLoop: 0,
            lastSeenLoop: 1,
            hasModelClaimedFix: true,
            independentlyVerifiedResolved: false
        )
        let unmeasuredTrackB = ProjectTrackBOutcomeEvaluation(
            evaluationID: UUID().uuidString,
            revisionID: s.activeRevisionID,
            loopIndex: 1,
            rubricID: "sec-rubric",
            rubricVersion: "1.0",
            verifiedQualityScore: nil,
            auditScore: nil,
            evidenceSummary: "No test run executed yet",
            evaluatedAtUTC: ExactTimestampFormatter.utcISO8601()
        )
        s = try await sm.updateTrackedIssues(projectID: "proj-16", sessionID: s.sessionID, issues: [issue], trackBOutcome: unmeasuredTrackB)
        #expect(s.trackBEvaluations[0].displayQualityLabel == "Insufficient evidence")
        #expect(s.trackBEvaluations[0].displayAuditLabel == "Not measured")
        #expect(s.revisions[0].verifiedIssuesResolved == 0) // Claimed fix != verified resolved
    }

    @Test("18. Security and privacy audits use the same generic lifecycle")
    func test18_SecurityAndPrivacyUseGenericLifecycle() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let sec = await sm.startSession(projectID: "proj-18", workflowType: .security, initialPrompt: "Security audit")
        let priv = await sm.startSession(projectID: "proj-18", workflowType: .privacy, initialPrompt: "Privacy audit")
        #expect(sec.workflowType == .security)
        #expect(priv.workflowType == .privacy)
        #expect(sec.revisions.count == 1 && priv.revisions.count == 1)
    }

    @Test("19. Pausing, stopping and resuming preserve consistent UI state")
    func test19_PauseStopResumeConsistentState() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        var s = await sm.startSession(projectID: "proj-19", initialPrompt: "Lifecycle check")
        s = try await sm.pause(projectID: "proj-19", sessionID: s.sessionID)
        #expect(s.executionPhase == .paused)
        s = try await sm.resume(projectID: "proj-19", sessionID: s.sessionID)
        #expect(s.executionPhase == .awaitingApproval)
        s = try await sm.stop(projectID: "proj-19", sessionID: s.sessionID, reason: .humanInterventionRequired)
        #expect(s.executionPhase == .stopped)
        #expect(s.stoppingReason == .humanInterventionRequired)
    }

    @Test("20. Separate projects cannot access each other's prompt history")
    func test20_ProjectIsolationPreventsContamination() async throws {
        let storage = FleetStorage.inMemoryOrFallback()
        let sm = AuthoritativePromptExecutionStateMachine(storage: storage)
        _ = await sm.startSession(projectID: "ProjectAlpha", initialPrompt: "Alpha secret prompt")
        _ = await sm.startSession(projectID: "ProjectBeta", initialPrompt: "Beta prompt")
        let alpha = await sm.loadSessions(forProject: "ProjectAlpha")
        let beta = await sm.loadSessions(forProject: "ProjectBeta")
        #expect(alpha.count == 1 && alpha[0].revisions[0].promptContent == "Alpha secret prompt")
        #expect(beta.count == 1 && beta[0].revisions[0].promptContent == "Beta prompt")
    }

    @Test("21. Out-of-order execution events cannot overwrite newer orchestration state")
    func test21_OutOfOrderEventsRejected() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        let s0 = await sm.startSession(projectID: "proj-21", initialPrompt: "Ordering check")
        let exec = try await sm.approveAndExecute(
            projectID: "proj-21",
            sessionID: s0.sessionID,
            revisionID: s0.activeRevisionID,
            expectedStateVersion: s0.stateVersion,
            idempotencyKey: "ord-1"
        )
        let attemptID = exec.createdAttempt!.attemptID
        _ = try await sm.completeAttempt(
            projectID: "proj-21",
            sessionID: s0.sessionID,
            attemptID: attemptID,
            succeeded: true,
            tokensUsed: 50,
            costUSD: 0.0,
            durationSeconds: 1.0,
            sequenceNumber: 2
        )

        var rejectedOutOfOrder = false
        do {
            _ = try await sm.completeAttempt(
                projectID: "proj-21",
                sessionID: s0.sessionID,
                attemptID: attemptID,
                succeeded: false,
                tokensUsed: 0,
                costUSD: 0.0,
                durationSeconds: 0.5,
                sequenceNumber: 1, // older than lastAppliedSequenceNumber (2)
                errorMessage: "Stale failure"
            )
        } catch let err as StateCommandError {
            if case .outOfOrderEvent = err { rejectedOutOfOrder = true }
        }
        #expect(rejectedOutOfOrder)
    }

    @Test("22. Commit actions cannot silently trigger another execution loop and export generates HTML/JSON reports")
    func test22_CommitDoesNotTriggerLoopAndReportExports() async throws {
        let sm = AuthoritativePromptExecutionStateMachine(storage: FleetStorage.inMemoryOrFallback())
        var s = await sm.startSession(projectID: "proj-22", initialPrompt: "Commit isolation check")
        s = try await sm.proposeLoopIteration(
            projectID: "proj-22",
            sessionID: s.sessionID,
            proposedPrompt: "Commit isolation check\n- Verified tests",
            proposedByModel: "nemotron-3.5-lightning",
            providerID: "jetson",
            workerID: "jetson",
            changeSummary: "Added verification"
        )
        let loopCountBefore = s.loops.count
        s = try await sm.recordAuthorizedCommit(projectID: "proj-22", sessionID: s.sessionID, commitSHA: "abc1234")
        #expect(s.loops.count == loopCountBefore)
        #expect(s.activeRevision?.timestamps.commitCreatedAtUTC != nil)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-prompt-evo-report-\(UUID().uuidString)", isDirectory: true)
        let exported = try PromptEvolutionReportExporter.exportReports(session: s, toDirectory: tmpDir)
        #expect(FileManager.default.fileExists(atPath: exported.htmlURL.path))
        #expect(FileManager.default.fileExists(atPath: exported.jsonURL.path))
    }
}

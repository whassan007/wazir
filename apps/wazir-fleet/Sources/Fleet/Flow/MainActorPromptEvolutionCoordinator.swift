import FleetCore
import Foundation
import Observation

@MainActor
@Observable
final class MainActorPromptEvolutionCoordinator {
    let stateMachine: AuthoritativePromptExecutionStateMachine
    private(set) var activeSession: PromptEvolutionSessionState?
    private(set) var isTransitionPending: Bool = false
    private(set) var lastActionNotice: String?
    private(set) var lastError: String?
    var isCompactTimeline: Bool = false
    var observatoryMode: ObservatoryPresentationMode = .compact
    var observatoryExpandedHeight: Double = 240
    var selectedComparisonTarget: PromptComparisonTarget = .previousRevision
    var selectedMetricKeys: Set<String> = ["Quality", "Audit", "Issues", "Duration", "Tokens", "SuccessRate"]

    init(storage: FleetStorage = (try? FleetStorage()) ?? FleetStorage.inMemoryOrFallback()) {
        self.stateMachine = AuthoritativePromptExecutionStateMachine(storage: storage)
    }

    var currentPromptContent: String {
        activeSession?.activeRevision?.promptContent ?? ""
    }

    var inspectedRevision: ImmutablePromptRevision? {
        activeSession?.inspectedRevision
    }

    var isCurrentRevisionApproved: Bool {
        guard let rev = activeSession?.activeRevision else { return false }
        return rev.visualState == .approved || rev.visualState == .queued || rev.visualState == .executing || rev.visualState == .completed
    }

    func loadOrStartSession(
        projectID: String,
        branchName: String,
        initialPrompt: String,
        workflowType: PromptEvolutionWorkflowType = .codeImplementation
    ) async {
        let existing = await stateMachine.loadSessions(forProject: projectID)
        if let first = existing.first {
            activeSession = first
            return
        }
        let trimmed = initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            activeSession = nil
            return
        }
        let started = await stateMachine.startSession(
            projectID: projectID,
            branchName: branchName,
            workflowType: workflowType,
            approvalPolicy: .manual,
            initialPrompt: trimmed
        )
        activeSession = started
    }

    func startNewSession(
        projectID: String,
        branchName: String,
        initialPrompt: String,
        workflowType: PromptEvolutionWorkflowType = .codeImplementation
    ) async {
        let trimmed = initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            activeSession = nil
            return
        }
        let started = await stateMachine.startSession(
            projectID: projectID,
            branchName: branchName,
            workflowType: workflowType,
            approvalPolicy: .manual,
            initialPrompt: trimmed
        )
        activeSession = started
        lastActionNotice = "Started new session"
    }

    func clearActiveSession() {
        activeSession = nil
        lastActionNotice = "Cleared active session view"
    }

    func deleteActiveSession() async {
        guard let s = activeSession else { return }
        await stateMachine.deleteSession(projectID: s.projectID, sessionID: s.sessionID)
        activeSession = nil
        lastActionNotice = "Deleted session"
        lastError = nil
    }

    func archiveActiveSession() async {
        guard let s = activeSession else { return }
        _ = try? await stateMachine.archiveSession(projectID: s.projectID, sessionID: s.sessionID)
        activeSession = nil
        lastActionNotice = "Archived session"
    }

    func deleteInspectedDraftRevision() async {
        guard let s = activeSession, let rev = s.inspectedRevision else { return }
        do {
            activeSession = try await stateMachine.deleteRevision(
                projectID: s.projectID,
                sessionID: s.sessionID,
                revisionID: rev.revisionID
            )
            lastActionNotice = "Deleted draft R\(rev.revisionNumber)"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func ensureSession(
        projectID: String,
        branchName: String,
        initialPrompt: String,
        workflowType: PromptEvolutionWorkflowType = .codeImplementation
    ) async -> PromptEvolutionSessionState {
        if let activeSession, activeSession.projectID == projectID {
            return activeSession
        }
        await loadOrStartSession(
            projectID: projectID,
            branchName: branchName,
            initialPrompt: initialPrompt,
            workflowType: workflowType
        )
        return activeSession!
    }

    func inspectRevision(_ revisionID: String) async {
        guard let s = activeSession else { return }
        do {
            activeSession = try await stateMachine.inspectHistoricalRevision(
                projectID: s.projectID,
                sessionID: s.sessionID,
                revisionID: revisionID
            )
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func editDraftPrompt(newContent: String) async {
        guard let s = activeSession else { return }
        guard !isTransitionPending else { return }
        isTransitionPending = true
        defer { isTransitionPending = false }
        do {
            activeSession = try await stateMachine.editDraftPrompt(
                projectID: s.projectID,
                sessionID: s.sessionID,
                newPromptContent: newContent,
                expectedStateVersion: s.stateVersion
            )
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func approveActiveRevision(actor: String = "operator") async -> Bool {
        guard let s = activeSession, !isTransitionPending else { return false }
        isTransitionPending = true
        defer { isTransitionPending = false }
        let key = "approve-\(s.sessionID)-\(s.activeRevisionID)-v\(s.stateVersion)"
        do {
            activeSession = try await stateMachine.approvePrompt(
                projectID: s.projectID,
                sessionID: s.sessionID,
                revisionID: s.activeRevisionID,
                expectedStateVersion: s.stateVersion,
                idempotencyKey: key,
                actor: actor
            )
            lastActionNotice = "Approved R\(activeSession?.activeRevision?.revisionNumber ?? 0)"
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func approveAndExecuteActiveRevision(
        actor: String = "operator",
        modelID: String = "fleet",
        providerID: String = "fleet",
        workerID: String = "macbook"
    ) async -> PromptExecutionAttemptRecord? {
        guard let s = activeSession, !isTransitionPending else { return nil }
        isTransitionPending = true
        defer { isTransitionPending = false }
        let key = "approve-exec-\(s.sessionID)-\(s.activeRevisionID)-v\(s.stateVersion)"
        do {
            let res = try await stateMachine.approveAndExecute(
                projectID: s.projectID,
                sessionID: s.sessionID,
                revisionID: s.activeRevisionID,
                expectedStateVersion: s.stateVersion,
                idempotencyKey: key,
                actor: actor,
                modelID: modelID,
                providerID: providerID,
                workerID: workerID
            )
            activeSession = res.session
            lastActionNotice = "Authorized & scheduled R\(res.session.activeRevision?.revisionNumber ?? 0)"
            lastError = nil
            return res.createdAttempt
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func proposeLoop(
        proposedPrompt: String,
        proposedByModel: String,
        providerID: String,
        workerID: String,
        criticizedByModel: String? = nil,
        changeSummary: String,
        planningSeconds: Double = 0,
        executingSeconds: Double = 0,
        evaluatingSeconds: Double = 0,
        tokensUsed: Int = 0,
        costUSD: Double? = nil,
        trackBOutcome: ProjectTrackBOutcomeEvaluation? = nil
    ) async {
        guard let s = activeSession else { return }
        do {
            activeSession = try await stateMachine.proposeLoopIteration(
                projectID: s.projectID,
                sessionID: s.sessionID,
                proposedPrompt: proposedPrompt,
                proposedByModel: proposedByModel,
                providerID: providerID,
                workerID: workerID,
                criticizedByModel: criticizedByModel,
                changeSummary: changeSummary,
                planningSeconds: planningSeconds,
                executingSeconds: executingSeconds,
                evaluatingSeconds: evaluatingSeconds,
                tokensUsed: tokensUsed,
                costUSD: costUSD,
                trackBOutcome: trackBOutcome
            )
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func completeAttempt(
        attemptID: String,
        succeeded: Bool,
        tokensUsed: Int,
        costUSD: Double? = nil,
        durationSeconds: Double,
        errorMessage: String? = nil
    ) async {
        guard let s = activeSession else { return }
        let seq = s.lastAppliedSequenceNumber + 1
        do {
            activeSession = try await stateMachine.completeAttempt(
                projectID: s.projectID,
                sessionID: s.sessionID,
                attemptID: attemptID,
                succeeded: succeeded,
                tokensUsed: tokensUsed,
                costUSD: costUSD,
                durationSeconds: durationSeconds,
                sequenceNumber: seq,
                errorMessage: errorMessage
            )
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func pause(reason: String = "Paused by operator") async {
        guard let s = activeSession, !isTransitionPending else { return }
        isTransitionPending = true
        defer { isTransitionPending = false }
        do {
            activeSession = try await stateMachine.pause(projectID: s.projectID, sessionID: s.sessionID, reason: reason)
            lastActionNotice = "Session paused"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func resume(overrideReason: String? = nil) async {
        guard let s = activeSession, !isTransitionPending else { return }
        isTransitionPending = true
        defer { isTransitionPending = false }
        do {
            activeSession = try await stateMachine.resume(projectID: s.projectID, sessionID: s.sessionID, overrideReason: overrideReason)
            lastActionNotice = "Session resumed"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func stop(reason: LoopStoppingReason = .humanInterventionRequired) async {
        guard let s = activeSession, !isTransitionPending else { return }
        isTransitionPending = true
        defer { isTransitionPending = false }
        do {
            activeSession = try await stateMachine.stop(projectID: s.projectID, sessionID: s.sessionID, reason: reason)
            lastActionNotice = "Stopped: \(reason.rawValue)"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func rejectInspected(reason: String = "Rejected by operator") async {
        guard let s = activeSession, let rev = s.inspectedRevision, !isTransitionPending else { return }
        isTransitionPending = true
        defer { isTransitionPending = false }
        do {
            activeSession = try await stateMachine.rejectRevision(
                projectID: s.projectID,
                sessionID: s.sessionID,
                revisionID: rev.revisionID,
                reason: reason
            )
            lastActionNotice = "Rejected R\(rev.revisionNumber)"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func restoreInspected() async {
        guard let s = activeSession, let rev = s.inspectedRevision, !isTransitionPending else { return }
        isTransitionPending = true
        defer { isTransitionPending = false }
        do {
            activeSession = try await stateMachine.restoreRevision(
                projectID: s.projectID,
                sessionID: s.sessionID,
                sourceRevisionID: rev.revisionID
            )
            lastActionNotice = "Restored R\(rev.revisionNumber) as new proposal"
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func recordAuthorizedCommit(commitSHA: String = "HEAD") async {
        guard let s = activeSession else { return }
        do {
            activeSession = try await stateMachine.recordAuthorizedCommit(
                projectID: s.projectID,
                sessionID: s.sessionID,
                commitSHA: commitSHA
            )
            lastActionNotice = "Recorded authorized commit (no loop triggered)"
        } catch {
            lastError = error.localizedDescription
        }
    }

    func exportReport(toDirectory dir: URL) -> (htmlURL: URL, jsonURL: URL)? {
        guard let s = activeSession else { return nil }
        return try? PromptEvolutionReportExporter.exportReports(session: s, toDirectory: dir)
    }
}

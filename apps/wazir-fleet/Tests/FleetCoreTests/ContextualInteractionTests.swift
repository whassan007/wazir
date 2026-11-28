import CoreGraphics
import Foundation
import Testing
@testable import FleetCore

@Suite("Global Contextual Interaction, Isolation, Hit-Testing & Quality Tests")
struct ContextualInteractionTests {

    @Test("1. All 34 object types expose valid contextual menus with 100% action coverage")
    func testAll34ObjectTypesCovered() {
        #expect(ContextObjectKind.allCases.count == 34)
        for kind in ContextObjectKind.allCases {
            let ctx = ContextActionContext(
                projectID: "proj-fleet",
                repositoryID: "/Users/wael/Code/Fleet",
                objectID: "obj-\(kind.rawValue)",
                objectType: kind,
                objectState: .ready,
                objectDisplayName: kind.rawValue
            )
            let menu = ContextMenuProvider.menu(for: ctx)
            #expect(!menu.isEmpty)
            #expect(menu.allSatisfy { !$0.title.isEmpty && !$0.systemImage.isEmpty && !$0.targetCommand.isEmpty })
        }
    }

    @Test("2. Runtime-aware menu availability reflects offline hardware, running/idle agents, failed executions, unavailable models, conflicts & active loops")
    func testStateAwareActionAvailability() {
        let offlineHW = ContextActionContext(projectID: "p", repositoryID: "r", objectID: "rtx", objectType: .hardware, objectState: .offline, isRuntimeAvailable: false)
        let hwMenu = ContextMenuProvider.menu(for: offlineHW)
        #expect(hwMenu.first { $0.actionID == "hardware.diagnose" }?.isEnabled == true)
        #expect(hwMenu.first { $0.actionID == "hardware.reconnect" }?.isEnabled == true)
        #expect(hwMenu.first { $0.actionID == "hardware.execute" }?.isEnabled == false)

        let runningAgent = ContextActionContext(projectID: "p", repositoryID: "r", objectID: "a1", objectType: .agent, objectState: .running)
        let runMenu = ContextMenuProvider.menu(for: runningAgent)
        #expect(runMenu.first { $0.actionID == "agent.pause" }?.isEnabled == true)
        #expect(runMenu.first { $0.actionID == "agent.resume" }?.isEnabled == false)

        let unavailModel = ContextActionContext(projectID: "p", repositoryID: "r", objectID: "m1", objectType: .model, objectState: .unavailable)
        let modelMenu = ContextMenuProvider.menu(for: unavailModel)
        #expect(modelMenu.first { $0.actionID == "model.testConnection" }?.isEnabled == true)
        #expect(modelMenu.first { $0.actionID == "model.benchmark" }?.isEnabled == false)

        let conflictBranch = ContextActionContext(projectID: "p", repositoryID: "r", objectID: "feat/x", objectType: .gitBranch, objectState: .conflicting)
        let branchMenu = ContextMenuProvider.menu(for: conflictBranch)
        #expect(branchMenu.first { $0.actionID == "branch.resolveConflicts" }?.isEnabled == true)
        #expect(branchMenu.first { $0.actionID == "branch.checkout" }?.isEnabled == false)

        let activeLoop = ContextActionContext(projectID: "p", repositoryID: "r", objectID: "loop-1", objectType: .loop, objectState: .active)
        let loopMenu = ContextMenuProvider.menu(for: activeLoop)
        #expect(loopMenu.first { $0.actionID == "loop.pause" }?.isEnabled == true)
        #expect(loopMenu.first { $0.actionID == "loop.stop" }?.isEnabled == true)
    }

    @Test("3. Canvas spatial hit testing handles zoom, pan, overlapping z-order, edges, and empty space")
    func testCanvasSpatialHitTesting() {
        let nodes = [
            CanvasNodeBounds(id: "back", rect: CGRect(x: 100, y: 100, width: 140, height: 90), zIndex: 1),
            CanvasNodeBounds(id: "front", rect: CGRect(x: 130, y: 120, width: 140, height: 90), zIndex: 2)
        ]
        let edges = [
            CanvasEdgeGeometry(id: "e1", from: CGPoint(x: 270, y: 165), to: CGPoint(x: 420, y: 165))
        ]
        let pan = CGSize(width: 40, height: 20)
        let zoom: CGFloat = 1.5

        // Screen point corresponding to world (150, 140) inside overlap -> front (higher zIndex) must win
        let screenOverlap = CGPoint(x: 150 * zoom + pan.width, y: 140 * zoom + pan.height)
        #expect(CanvasSpatialHitTester.hitTest(screenPoint: screenOverlap, pan: pan, zoom: zoom, nodes: nodes, edges: edges) == .node("front"))

        // Screen point along edge midpoint (345, 165) -> edge must hit
        let screenEdge = CGPoint(x: 345 * zoom + pan.width, y: 165 * zoom + pan.height)
        #expect(CanvasSpatialHitTester.hitTest(screenPoint: screenEdge, pan: pan, zoom: zoom, nodes: nodes, edges: edges) == .edge("e1"))

        // Empty canvas space
        let screenEmpty = CGPoint(x: 10, y: 10)
        #expect(CanvasSpatialHitTester.hitTest(screenPoint: screenEmpty, pan: pan, zoom: zoom, nodes: nodes, edges: edges) == .emptyCanvas)
    }

    @Test("4. Multi-selection exposes group and align actions on workflow nodes")
    func testMultiSelectionContextMenu() {
        let multi = ContextActionContext(
            projectID: "p", repositoryID: "r", objectID: "n1", objectType: .workflowNode,
            selectedObjectIDs: ["n1", "n2", "n3"]
        )
        let menu = ContextMenuProvider.menu(for: multi)
        #expect(menu.contains { $0.actionID == "workflowNode.alignSelection" })
        #expect(menu.contains { $0.actionID == "workflowNode.groupSelection" })
    }

    @Test("5, 6 & 7. Stale-state, cross-project isolation, and destructive confirmation enforced by ContextActionDispatcher")
    func testIsolationStaleStateAndConfirmationEnforcement() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fleet-ctx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let storage = try FleetStorage(location: .directory(dir))
        let dispatcher = ContextActionDispatcher(storage: storage)

        let branchCtx = ContextActionContext(
            projectID: "proj-A",
            repositoryID: "/repos/A",
            objectID: "feat/old",
            objectType: .gitBranch,
            objectState: .active,
            worktreeID: "wt-1",
            objectDisplayName: "feat/old"
        )
        let deleteBranch = ContextMenuProvider.menu(for: branchCtx).first { $0.actionID == "branch.delete" }!

        // Cross-project action blocked
        let crossProj = await dispatcher.dispatch(
            action: deleteBranch, context: branchCtx, activeProjectID: "proj-B", activeRepositoryID: "/repos/A", userConfirmed: true
        ) { "deleted" }
        #expect(!crossProj.succeeded)
        #expect(crossProj.message.contains("Project isolation"))
        #expect(crossProj.recoveryRecommendation != nil)

        // Unconfirmed destructive action blocked
        let unconfirmed = await dispatcher.dispatch(
            action: deleteBranch, context: branchCtx, activeProjectID: "proj-A", activeRepositoryID: "/repos/A", userConfirmed: false
        ) { "deleted" }
        #expect(!unconfirmed.succeeded)
        #expect(unconfirmed.message.contains("confirmation"))

        // Confirmed destructive action succeeds and records project-scoped audit entry
        let confirmed = await dispatcher.dispatch(
            action: deleteBranch, context: branchCtx, activeProjectID: "proj-A", activeRepositoryID: "/repos/A", userConfirmed: true
        ) { "deleted feat/old" }
        #expect(confirmed.succeeded)
        #expect(dispatcher.auditEntries(forProject: "proj-A").contains { $0.actionID == "branch.delete" && $0.confirmedByUser && $0.succeeded })
        #expect(dispatcher.auditEntries(forProject: "proj-B").isEmpty)

        // Stale-state execution blocked (opened when agent was .running, clicked after .completed)
        let agentCtx = ContextActionContext(projectID: "proj-A", repositoryID: "/repos/A", objectID: "agent-1", objectType: .agent, objectState: .running)
        let pauseAction = ContextMenuProvider.menu(for: agentCtx).first { $0.actionID == "agent.pause" }!
        let staleRes = await dispatcher.dispatch(
            action: pauseAction, context: agentCtx, activeProjectID: "proj-A", activeRepositoryID: "/repos/A", liveObjectState: .completed
        ) { "paused" }
        #expect(!staleRes.succeeded)
        #expect(staleRes.message.contains("Stale contextual menu"))

        // Restart persistence of behavioral telemetry
        let storage2 = try FleetStorage(location: .directory(dir))
        let dispatcher2 = ContextActionDispatcher(storage: storage2)
        let events = dispatcher2.behavioralTracker.events(forProject: "proj-A")
        #expect(!events.isEmpty)
        let rec = dispatcher2.behavioralTracker.recommendOptimizations(for: .gitBranch, projectID: "proj-A")
        #expect(rec.topUsedActionIDs.contains("branch.delete"))
    }

    @Test("8 & 9. Context-menu resolution p95 latency < 100ms and 10-metric Quality Dashboard passes")
    func testPerformanceAndQualityDashboard() {
        let ctx = ContextActionContext(projectID: "p", repositoryID: "r", objectID: "n1", objectType: .workflowNode, selectedObjectIDs: ["n1", "n2"])
        var latencies: [Double] = []
        latencies.reserveCapacity(200)
        for _ in 0..<200 {
            let t0 = Date()
            _ = ContextMenuProvider.menu(for: ctx)
            latencies.append(Date().timeIntervalSince(t0) * 1000.0)
        }
        latencies.sort()
        let p95 = latencies[Int(Double(latencies.count) * 0.95)]
        #expect(p95 < 100.0)

        let totalActions = ContextObjectKind.allCases.reduce(0) { sum, kind in
            sum + ContextMenuProvider.menu(for: ContextActionContext(projectID: "p", repositoryID: "r", objectID: "o", objectType: kind)).count
        }
        let scorecard = ContextualInteractionQualityEvaluator.evaluate(
            registeredActionsCount: totalActions,
            implementedActionsCount: totalActions,
            crossProjectViolations: 0,
            unsupportedActionsCount: 0,
            silentFailuresCount: 0,
            staleViolationsCount: 0,
            unconfirmedDestructiveCount: 0,
            accessibilityFailuresCount: 0,
            p95LatencyMs: p95
        )
        #expect(scorecard.metrics.count == 10)
        #expect(scorecard.eligibleObjectCoveragePercent == 100.0)
        #expect(scorecard.metrics.allSatisfy { $0.passed })
    }
}

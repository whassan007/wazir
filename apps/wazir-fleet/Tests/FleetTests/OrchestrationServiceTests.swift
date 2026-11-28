// OrchestrationServiceTests.swift
import XCTest
@testable import Fleet

final class OrchestrationServiceTests: XCTestCase {
    class DelegateMock: OrchestrationDelegate {
        var started = [UUID]()
        var finished = [(UUID, Result<Void, Error>)]()
        func orchestratorDidStartTask(_ id: UUID) { started.append(id) }
        func orchestratorDidFinishTask(_ id: UUID, result: Result<Void, Error>) {
            finished.append((id, result))
        }
    }

    func testSubmitSuccess() {
        let expectation = self.expectation(description: "completion")
        let delegate = DelegateMock()
        let service = OrchestrationService.shared
        service.delegate = delegate
        service.submit(operation: { return "ok" }) { result in
            if case .success(let value) = result {
                XCTAssertEqual(value, "ok")
                expectation.fulfill()
            }
        }
        waitForExpectations(timeout: 2)
        XCTAssertEqual(delegate.started.count, 1)
        XCTAssertEqual(delegate.finished.count, 1)
        if case .success = delegate.finished.first?.1 { } else { XCTFail("Expected success") }
    }

    func testCancel() {
        let id = UUID()
        let expectation = self.expectation(description: "cancelled")
        OrchestrationService.shared.submit(id: id, operation: { () -> String in
            Thread.sleep(forTimeInterval: 5)
            return "done"
        }) { _ in
            XCTFail("Should not complete")
        }
        OrchestrationService.shared.cancel(id: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
    }
}

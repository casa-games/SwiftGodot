import Dispatch
import XCTest
@testable import SwiftGodotRuntime

final class SwiftConcurrencyTests: XCTestCase {
    func testConcurrentRegistryUpdates() {
        let state = LockedState([Int: Int]())
        DispatchQueue.concurrentPerform(iterations: 1024) { index in
            state.withLock { $0[index % 8, default: 0] += 1 }
        }
        XCTAssertEqual(state.withLock { $0.count }, 8)
        XCTAssertTrue(state.withLock { $0.values.allSatisfy { $0 == 128 } })
    }

    func testSignalCancellationBeforeRegistration() async {
        let awaiter = OneShotAwaiter<Int>()
        awaiter.cancel()
        do {
            let _: Int = try await withCheckedThrowingContinuation { continuation in
                XCTAssertFalse(awaiter.begin(continuation))
            }
            XCTFail("A cancelled operation should throw")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testConcurrentSignalWinnersOnlyResumeOnce() async throws {
        let awaiter = OneShotAwaiter<Int>()
        let value: Int = try await withCheckedThrowingContinuation { continuation in
            XCTAssertTrue(awaiter.begin(continuation))
            DispatchQueue.concurrentPerform(iterations: 128) { index in
                awaiter.fulfill(index)
            }
            awaiter.cancel()
        }
        XCTAssertTrue((0..<128).contains(value))
    }
}

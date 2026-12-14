//
//  TestContext.swift
//  SwiftGodotTestability
//
//  Context for recording test failures during test execution
//

import Foundation

/// Context for recording test failures during test execution.
/// Each test method gets its own context that collects any assertion failures.
final class TestContext {
    /// The current test context. Set by the test runner before executing each test.
    // Native callbacks from the running suite may arrive outside its Task.
    private static let contextLock = NSLock()
    private nonisolated(unsafe) static var active: TestContext?
    public static var current: TestContext? {
        get { contextLock.withLock { active } }
        set { contextLock.withLock { active = newValue } }
    }

    /// The name of the test being executed
    public let testName: String

    /// Failures recorded during test execution
    private let failureLock = NSLock()
    private var recorded: [TestFailure] = []
    public var failures: [TestFailure] { failureLock.withLock { recorded } }

    public init(testName: String) {
        self.testName = testName
    }

    /// Record a test failure
    public func recordFailure(message: String, file: String, line: Int) {
        failureLock.withLock {
            recorded.append(TestFailure(message: message, file: file, line: line))
        }
    }

    /// Whether the test has any failures
    public var hasFailed: Bool {
        !failures.isEmpty
    }
}

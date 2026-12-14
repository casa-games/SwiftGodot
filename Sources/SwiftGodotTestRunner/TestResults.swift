//
//  TestResults.swift
//  SwiftGodotTestRunner
//
//  Test result models for JSON parsing (mirrors SwiftGodotTestability.TestResult)
//

import Foundation

/// Status of a single test case
enum TestStatus: String, Codable {
    case passed
    case failed
    case skipped
}

/// Details about a test failure
struct TestFailure: Codable {
    let message: String
    let file: String
    let line: Int
}

/// Result of a single test case execution
struct TestCaseResult: Codable {
    let name: String
    let status: TestStatus
    let duration: Double
    let failure: TestFailure?
}

/// Result of a test suite execution
struct TestSuiteResult: Codable {
    let name: String
    let tests: [TestCaseResult]
}

/// Summary statistics for test results
struct TestSummary: Codable {
    let total: Int
    let passed: Int
    let failed: Int
    let skipped: Int
}

/// Complete test results for a test run
struct TestResults: Codable {
    let version: String
    let timestamp: Date
    let duration: Double
    let summary: TestSummary
    let suites: [TestSuiteResult]
}

extension TestResults {
    func validate(log: String) throws {
        let tests = suites.flatMap(\.tests)
        guard version == "1.0", !tests.isEmpty, summary.total == tests.count,
              summary.passed == tests.count, summary.skipped == 0, summary.failed == 0,
              tests.allSatisfy({ $0.status == .passed && $0.failure == nil }) else {
            throw RunnerFailure("Empty, inconsistent or failing test results")
        }
        guard Set(suites.map(\.name)).count == suites.count,
              suites.allSatisfy({ !$0.tests.isEmpty && Set($0.tests.map(\.name)).count == $0.tests.count }) else {
            throw RunnerFailure("Duplicate tests or empty suites")
        }
        let expected = "Tests completed: \(summary.total) passed, 0 failed, 0 skipped"
        guard log.split(whereSeparator: \.isNewline).filter({ $0 == expected }).count == 1 else {
            throw RunnerFailure("Godot completion marker does not match results")
        }
    }
}

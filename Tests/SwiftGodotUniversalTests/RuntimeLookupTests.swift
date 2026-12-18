@testable import SwiftGodot
@testable import SwiftGodotRuntime
import XCTest

final class RuntimeLookupTests: XCTestCase {
    func testRegistryUsesExactUTF8AcrossStorageAndCanonicalForms() {
        // These long spellings reorder combining marks while keeping the same byte count.
        let a = "RegistrationProbeA\u{301}\u{327}"
        let b = "RegistrationProbeA\u{327}\u{301}"
        XCTAssertEqual(a, b)
        let first = RegistrationName(a)
        let second = RegistrationName(b)
        let copy = RegistrationName(String(decoding: Array(a.utf8), as: UTF8.self))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first < second)
        XCTAssertEqual(Set([first, copy, second]).count, 2)
        XCTAssertEqual([first: 1][copy], 1)
        XCTAssertNil([first: 1][second])
    }

    func testNodeLookupUsesPublicModuleMangling() {
        XCTAssertTrue(typeOfClass(named: "Node") == Node.self)
        XCTAssertEqual(
            mangledGodotTypeNames(for: "Node"),
            [
                "10SwiftGodot4NodeC",
                "17SwiftGodotRuntime4NodeC",
            ]
        )
    }
}

import SwiftGodot
import SwiftGodotTestMacros

#if DEBUG
@testable import SwiftGodotRuntime

@SwiftGodotTestSuite
final class SignalAwaiterTests: Sendable {
    /// Cancellation occurs after begin(), while Godot sets up the connection.
    /// The connection must remain available when the caller resumes to disconnect.
    @GodotMainActor
    public func testTypedCancellationDuringConnectionSetup() async {
        let owner = Object()
        defer { owner.free() }
        let signalName = StringName("script_changed")
        let awaiter = OneShotAwaiter<Int>()

        do {
            let _: Int = try await withCheckedThrowingContinuation { continuation in
                assertTrue(awaiter.begin(continuation))
                awaiter.cancel()
                let connection = OneShotConnection {}
                assertEqual(owner.connect(signal: signalName, callable: connection.makeCallable { _ in },
                    flags: UInt32(Object.ConnectFlags.oneShot.rawValue)), .ok)
                awaiter.connected(connection)
            }
            fail("cancelled await should throw")
        } catch is CancellationError {
            guard let connection = awaiter.takeConnection() else {
                fail("cancellation during setup lost the connection")
                return
            }
            owner.disconnect(signal: signalName, callable: connection.makeCallable { _ in })
            assertEqual(owner.getSignalConnectionList(signal: signalName).count, 0)
        } catch {
            fail("expected CancellationError, got \(error)")
        }
    }

    @GodotMainActor
    public func testBuiltinCancellationDuringConnectionSetup() async {
        let owner = Object()
        defer { owner.free() }
        let signal = Signal(object: owner, signal: "script_changed")
        let awaiter = OneShotAwaiter<[Variant?]>()

        do {
            let _: [Variant?] = try await withCheckedThrowingContinuation { continuation in
                assertTrue(awaiter.begin(continuation))
                awaiter.cancel()
                let connection = OneShotConnection {}
                assertEqual(signal.connect(callable: connection.makeCallable { _ in },
                    flags: Int64(Object.ConnectFlags.oneShot.rawValue)), GodotError.ok.rawValue)
                awaiter.connected(connection)
            }
            fail("cancelled await should throw")
        } catch is CancellationError {
            guard let connection = awaiter.takeConnection() else {
                fail("cancellation during setup lost the connection")
                return
            }
            signal.disconnect(callable: connection.makeCallable { _ in })
            assertEqual(owner.getSignalConnectionList(signal: "script_changed").count, 0)
        } catch {
            fail("expected CancellationError, got \(error)")
        }
    }

    /// Callables made from the same connection compare equal; callables made from
    /// different connections do not.  Disconnecting on cancellation depends on this.
    @GodotMainActor
    public func testConnectionCallablesShareIdentity() {
        let a = OneShotConnection {}
        let b = OneShotConnection {}

        assertTrue(a.makeCallable { _ in } == a.makeCallable { _ in })
        assertFalse(a.makeCallable { _ in } == b.makeCallable { _ in })
        assertEqual(a.makeCallable { _ in }.hash(), a.makeCallable { _ in }.hash())
    }

    /// The connection is released - and says so - once Godot drops the last callable that
    /// references it, which is how a freed emitter is noticed.
    @GodotMainActor
    public func testConnectionReportsReleaseWhenGodotDropsIt() {
        let owner = Object()
        var released = false
        do {
            let connection = OneShotConnection { released = true }
            _ = owner.connect(signal: "script_changed", callable: connection.makeCallable { _ in })
        }
        assertFalse(released, "Godot's connection should keep the identity alive")

        owner.free()
        assertTrue(released, "freeing the emitter should release the connection")
    }

    /// Public behavior shared with optimized builds.
    @GodotMainActor
    public func testIndependentSignalWaiters() async throws {
        try await checkIndependentSignalWaiters()
    }
}
#else
// The suite scanner sees the Debug declaration in all configurations.
// Exercise public behavior when the runtime's internal types are unavailable.
final class SignalAwaiterTests: SwiftGodotTestSuiteProtocol {
    var allTests: [SwiftGodotTestInvocation] {
        [.init(name: "testIndependentSignalWaiters", run: checkIndependentSignalWaiters)]
    }
}
#endif

/// Cancelling one waiter must leave another connection to the same signal intact.
@GodotMainActor
private func checkIndependentSignalWaiters() async throws {
    let owner = Object()
    defer { owner.free() }
    let signal = SimpleSignal(target: owner, signalName: "script_changed")
    let first = Task { @GodotMainActor in try await signal.emitted }
    let second = Task { @GodotMainActor in try await signal.emitted }
    defer {
        first.cancel()
        second.cancel()
    }
    try await GodotFrames().next()
    guard owner.getSignalConnectionList(signal: "script_changed").count == 2 else {
        fail("expected independent signal connections")
        return
    }
    first.cancel()
    do {
        try await first.value
        fail("cancelled waiter should throw")
    } catch is CancellationError {
        // Expected.
    }
    guard owner.getSignalConnectionList(signal: "script_changed").count == 1 else {
        fail("cancellation should remove only the first waiter")
        return
    }
    assertEqual(owner.emitSignal("script_changed"), .ok)
    try await second.value
    assertEqual(owner.getSignalConnectionList(signal: "script_changed").count, 0)
}

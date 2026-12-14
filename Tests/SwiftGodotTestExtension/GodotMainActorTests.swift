//
//  GodotMainActorTests.swift
//  SwiftGodotTestExtension
//

import SwiftGodot
import SwiftGodotTestMacros

/// Records the last frame on which its `_process` ran.
@Godot
final class ProcessFrameRecorder: Node {
    var lastProcessedFrame: Int = -1

    override func _process(delta: Double) {
        lastProcessedFrame = Int(Engine.getProcessFrames())
    }
}

/// Records which frame a task resumed on after awaiting a signal.
private final class ResumeRecorder: @unchecked Sendable {
    var resumedOnFrame: Int?
}

private nonisolated func callAssumingIsolation(_ flag: ResumeRecorder) {
    GodotMainActor.assumeIsolated {
        flag.resumedOnFrame = Int(Engine.getProcessFrames())
    }
}

@SwiftGodotTestSuite
final class GodotMainActorTests: Sendable {
    public static var registeredTypes: [Object.Type] {
        [ProcessFrameRecorder.self]
    }

    @GodotMainActor
    public func testJobsRunOnGodotsMainThread() async throws {
        assertEqual(OS.getThreadCallerId(), OS.getMainThreadId())
        let onMain = await Task { @GodotMainActor in
            OS.getThreadCallerId() == OS.getMainThreadId()
        }.value
        assertTrue(onMain)
    }

    /// A frame wait resumes at the start of the frame, before any node's `_process`.
    @GodotMainActor
    public func testFrameWaitsResumeBeforeProcess() async throws {
        let recorder = ProcessFrameRecorder()
        guard let tree = Engine.getMainLoop() as? SceneTree else {
            fail("no SceneTree")
            return
        }
        tree.root.addChild(node: recorder)
        let frames = GodotFrames()
        try await frames.wait(frames: 2)
        for _ in 0 ..< 5 {
            try await frames.next()
            let frame = Int(Engine.getProcessFrames())
            assertEqual(recorder.lastProcessedFrame, frame - 1, "_process hasn't run yet this frame")
        }
        recorder.queueFree()
    }

    /// Both listeners see the same emission. Only the immediate callback
    /// must finish in the emitter's call stack. A second emission before
    /// the waiter resumes must not replace its payload.
    @GodotMainActor
    public func testImmediateAndAwaitedSignalsKeepTheirDeliveryContracts() async throws {
        let emitter = AnimationNode()
        let signal = emitter.animationNodeRenamed
        var seen: [Int64] = []
        let token = try signal.connectImmediate { id, _, _ in
            assertEqual(OS.getThreadCallerId(), OS.getMainThreadId())
            seen.append(id)
        }
        for attempt in 0 ..< 20 {
            let id = Int64(attempt * 2)
            let waiter = Task { @GodotMainActor in
                let (id, old, new) = try await signal.emitted
                assertEqual(OS.getThreadCallerId(), OS.getMainThreadId())
                return (id, old, new)
            }
            try await waitUntil("both signal listeners") {
                emitter.getSignalConnectionList(signal: "animation_node_renamed").count == 2
            }
            assertEqual(signal.emit(id, "before", "after"), .ok)
            assertEqual(seen.last, id)
            assertEqual(emitter.getSignalConnectionList(signal: "animation_node_renamed").count, 1)
            assertEqual(signal.emit(id + 1, "second", "ignored"), .ok)
            assertEqual(seen.last, id + 1)
            let (received, old, new) = try await waiter.value
            assertEqual(received, id)
            assertEqual(old, "before")
            assertEqual(new, "after")
        }
        signal.disconnect(token)
        assertEqual(emitter.getSignalConnectionList(signal: "animation_node_renamed").count, 0)
        assertEqual(seen, (0 ..< 40).map(Int64.init))
    }

    @GodotMainActor
    public func testImmediateConnectionRejectsFreedTarget() {
        let object = Object()
        let signal = SimpleSignal(target: object, signalName: "script_changed")
        object.free()
        do {
            _ = try signal.connectImmediate { fail("freed emitter called a listener") }
            fail("connected to a freed emitter")
        } catch SignalAwaitError.targetUnavailable {
        } catch {
            fail("unexpected failure: \(error)")
        }
    }

    @GodotMainActor
    public func testAssumeIsolatedFromSynchronousMainThreadCode() async throws {
        let recorder = ResumeRecorder()
        callAssumingIsolation(recorder)
        assertNotNil(recorder.resumedOnFrame)
    }

    @GodotMainActor
    public func testFramesWithoutAnOwnerAdvanceEveryFrame() async throws {
        let frames = GodotFrames()
        let start = Engine.getProcessFrames()
        try await frames.wait(frames: 3)
        assertEqual(Engine.getProcessFrames() - start, 3)
    }

    @GodotMainActor
    public func testFrameWaitsHonorTaskCancellation() async throws {
        let task = Task { @GodotMainActor in
            try await GodotFrames().wait(frames: 1000)
        }
        try await waitFrames(2)
        task.cancel()
        do {
            try await task.value
            fail("cancelled wait should throw")
        } catch is CancellationError {
        }
    }
}

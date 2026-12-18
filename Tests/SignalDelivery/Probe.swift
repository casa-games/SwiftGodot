import Darwin
import Dispatch
import SwiftGodot

// Simulate synchronous I/O on cooperative workers, never on the engine thread.
private func blockingIO() { usleep(30_000) }

private func burst() -> [Task<Void, Never>] {
    let mode = String(cString: getenv("SIGNAL_LOAD"))
    guard mode != "idle" else { return [] }
    return (0 ..< 24).map { _ in
        Task.detached(priority: .high) {
            if mode == "suspend" {
                try? await Task.sleep(for: .milliseconds(30))
            } else {
                blockingIO()
            }
        }
    }
}

// Keep the signal-only measurements independent of frame scheduling.
@GodotMainActor
private func waitForListeners(_ object: SwiftGodot.Object, _ name: StringName, count: Int = 1) async {
    while object.getSignalConnectionList(signal: name).count < count {
        await Task.yield()
    }
    precondition(object.getSignalConnectionList(signal: name).count == count)
}

// Probe only. Install our marker after the executor has connected its own
// process_frame listener. This records which side of that marker a sample
// landed on without adding hooks or clock reads to the shipping executor.
private struct Stamp: Sendable, CustomStringConvertible {
    let ticks = DispatchTime.now().uptimeNanoseconds
    let thread = OS.getThreadCallerId()
    let frame = Engine.getProcessFrames()
    let phase: String

    init(lastMarker: UInt?) {
        phase = lastMarker == nil ? "startup" : lastMarker == frame ? "afterMarker" : "beforeMarker"
        precondition(thread == OS.getMainThreadId())
    }

    var description: String { "\(frame) \(phase) \(thread) \(ticks)" }
}

@GodotMainActor
private func checkDelivery() async throws {
    guard let tree = Engine.getMainLoop() as? SceneTree else { preconditionFailure("Missing SceneTree") }
    var lastMarker: UInt?
    let marker = try tree.processFrame.connectImmediate {
        lastMarker = Engine.getProcessFrames()
    }
    defer { tree.processFrame.disconnect(marker) }
    let node = Node()
    defer { node.queueFree() }
    var immediateCalls = 0
    var delivered: Stamp?
    var emitting = false
    let token = try node.renamed.connectImmediate {
        delivered = Stamp(lastMarker: lastMarker)
        precondition(emitting)
        immediateCalls += 1
    }
    for attempt in 1 ... 30 {
        let waiter = Task { @GodotMainActor in
            try await node.renamed.emitted
            let resumed = Stamp(lastMarker: lastMarker)
            precondition(!emitting)
            return resumed
        }
        await waitForListeners(node, "renamed", count: 2)

        // Saturate only while an ordinary signal is pending. No frame-clock
        // continuation competes for the workers during the burst.
        let workers = attempt.isMultiple(of: 5) ? burst() : []
        delivered = nil
        let emitted = Stamp(lastMarker: lastMarker)
        emitting = true
        precondition(node.renamed.emit() == .ok)
        emitting = false
        guard let delivered else { preconditionFailure("No immediate callback") }
        precondition(immediateCalls == attempt)
        precondition(node.getSignalConnectionList(signal: "renamed").count == 1)
        let resumed = try await waiter.value
        print("DELIVERY", attempt, immediateCalls, workers.count, emitted, delivered, resumed)
        for worker in workers { await worker.value }
    }
    node.renamed.disconnect(token)
    precondition(node.getSignalConnectionList(signal: "renamed").count == 0)
}

// Create the engine callback outside actor isolation. Keep the signal source
// outside the scene tree. The worker only emits and never touches live nodes.
private func workerEmitter(_ object: AnimationNode) -> Callable {
    Callable {
        precondition(OS.getThreadCallerId() != OS.getMainThreadId())
        precondition(object.animationNodeRenamed.emit(42, "before", "after") == .ok)
    }
}

@GodotMainActor
private func checkWorkerEmission() async throws {
    let object = AnimationNode()
    let waiter = Task { @GodotMainActor in
        let (id, before, after) = try await object.animationNodeRenamed.emitted
        precondition(OS.getThreadCallerId() == OS.getMainThreadId())
        precondition(id == 42 && before == "before" && after == "after")
    }
    await waitForListeners(object, "animation_node_renamed")
    let task = WorkerThreadPool.addTask(action: workerEmitter(object))
    try await waiter.value
    precondition(WorkerThreadPool.waitForTaskCompletion(taskId: task) == .ok)
    precondition(object.getSignalConnectionList(signal: "animation_node_renamed").count == 0)
    print("WORKER payload returned to actor")
}

@GodotMainActor
private func checkFrames() async throws {
    let frames = GodotFrames()
    try await frames.wait(frames: 2)
    for _ in 0 ..< 4 {
        let workers = burst()
        let start = Engine.getProcessFrames()
        try await frames.wait(frames: 3)
        precondition(Engine.getProcessFrames() - start == 3)
        precondition(OS.getThreadCallerId() == OS.getMainThreadId())
        precondition(withUnsafeCurrentTask { $0?.unownedTaskExecutor == nil })
        for worker in workers { await worker.value }
    }
    print("FRAMES four exact three-frame waits")
}

@GodotMainActor
private func checkShutdown() async {
    // Leave an actor waiter pending across quit. A plain Object outlives the
    // scene tree, so only explicit cancellation can remove this listener.
    let object = SwiftGodot.Object()
    Task { @GodotMainActor in
        defer { object.free() }
        let signal = SimpleSignal(target: object, signalName: "script_changed")
        do {
            try await signal.emitted
            print("UNEXPECTED delivery at shutdown")
        } catch is CancellationError {
            precondition(OS.getThreadCallerId() == OS.getMainThreadId())
            precondition(object.getSignalConnectionList(signal: "script_changed").count == 0)
            do {
                try await signal.emitted
                print("UNEXPECTED delivery on retry")
            } catch is CancellationError {
                print("SHUTDOWN disconnected and refused retry")
            } catch {
                print("UNEXPECTED retry error", error)
            }
        } catch {
            print("UNEXPECTED shutdown error", error)
        }
    }
    await waitForListeners(object, "script_changed")
    (Engine.getMainLoop() as? SceneTree)?.quit()
    do {
        try await GodotFrames().wait(frames: 1_000)
        print("UNEXPECTED completed frame wait after quit")
    } catch is CancellationError {
        precondition(OS.getThreadCallerId() == OS.getMainThreadId())
        print("SHUTDOWN cancelled frame wait")
    } catch {
        print("UNEXPECTED frame error", error)
    }
}

@_cdecl("swift_probe")
public func swift_probe(_ i: OpaquePointer?, _ l: OpaquePointer?, _ e: OpaquePointer?) -> UInt8 {
    guard let i, let l, let e else { return 0 }
    initializeSwiftModule(i, l, e, initHook: { level in
        if level == .scene {
            Task { @GodotMainActor in
                do {
                    try await checkDelivery()
                    try await checkWorkerEmission()
                    try await checkFrames()
                    await checkShutdown()
                } catch {
                    print("UNEXPECTED probe error", error)
                    (Engine.getMainLoop() as? SceneTree)?.quit(exitCode: 1)
                }
            }
        }
    }, deInitHook: { _ in })
    return 1
}

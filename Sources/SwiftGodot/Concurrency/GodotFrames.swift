//
//  GodotFrames.swift
//  SwiftGodot
//
//  Support for Async/Awaiting across frames on GodotMainActor.
//  This is the Swift counterpart of GDScript's
//  `await get_tree().process_frame`
//

@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime
import Synchronization

/// Whether a task's owner lets it advance this frame.
enum OwnerState {
    case ready
    /// Out of the tree, or unable to process (paused, or its process mode disabled).
    case paused
    /// Freed.
    case gone
}

/// The node a `GodotFrames` follows. Checked only on the Godot main thread.
final class FramesOwner: @unchecked Sendable {
    weak var node: Node?

    init(_ node: Node) {
        self.node = node
    }

    var state: OwnerState {
        guard let node, node.handle != nil else { return .gone }
        return node.isInsideTree() && node.canProcess() ? .ready : .paused
    }
}

/// Route only the frame continuation's Swift runtime work through the engine
/// queue. The resumed job retains its own cancellation state and task locals.
/// Queue it even on the main thread so tick() finishes before any waiter runs.
private final class FrameWaitExecutor: TaskExecutor {
    static let shared = FrameWaitExecutor()

    func enqueue(_ job: consuming ExecutorJob) {
        let pending = UnownedJob(job)
        Task { @GodotMainActor in
            pending.runSynchronously(
                isolatedTo: GodotMainActor.shared.unownedExecutor,
                taskExecutor: self.asUnownedTaskExecutor())
        }
    }
}

/// Waiting for a frame, resumed when the owner is able to process.
final class FrameClock: @unchecked Sendable {
    static let shared = FrameClock()

    struct Waiter: Sendable {
        let owner: FramesOwner?
        /// The `GodotTasks` task waiting, so cancelling it can resume the wait at once.
        let taskToken: UInt64?
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct Queue: Sendable {
        var nextToken: UInt64 = 0
        var waiters: [Waiter] = []
        var lastDelta: Double = 0
        var isShutDown = false

        /// Reserve the handoff before a waiter leaves the queue. Shutdown
        /// sees either a queued waiter or the reservation, even when a worker
        /// is interrupted before it can resume the continuation.
        mutating func take(where matches: (Waiter) -> Bool) -> [Waiter] {
            var removed: [Waiter] = []
            waiters.removeAll { waiter in
                guard matches(waiter) else { return false }
                GodotMainActorHooks.willResumeFrameWait()
                removed.append(waiter)
                return true
            }
            return removed
        }
    }

    private let queue = Synchronization.Mutex(Queue())
    private var lastTicks: UInt? // Engine thread only.

    private init() {
        GodotMainActorHooks.install(
            frameStarted: { FrameClock.shared.tick() },
            shuttingDown: {
                GodotTasks.cancelEverything()
                FrameClock.shared.shutDown()
            })
    }

    /// The process delta of the latest frame.
    var delta: Double {
        queue.withLock { $0.lastDelta }
    }

    func makeTaskToken() -> UInt64 {
        queue.withLock {
            $0.nextToken += 1
            return $0.nextToken
        }
    }

    /// A worker can cancel after next() checks cancellation but before registration.
    func add(_ waiter: Waiter) -> Bool {
        queue.withLock { state in
            guard !state.isShutDown, !Task.isCancelled else { return false }
            state.waiters.append(waiter)
            return true
        }
    }

    func cancel(taskToken: UInt64) {
        let removed = queue.withLock { $0.take { $0.taskToken == taskToken } }
        for waiter in removed {
            waiter.continuation.resume(throwing: CancellationError())
        }
    }

    private func shutDown() {
        let waiting = queue.withLock { state in
            state.isShutDown = true
            return state.take { _ in true }
        }
        for waiter in waiting {
            waiter.continuation.resume(throwing: CancellationError())
        }
    }

    /// Called only on the engine thread. Leave paused waiters visible to
    /// worker cancellation while querying their owners outside the lock.
    private func tick() {
        let delta = frameDelta()
        let owners = queue.withLock { state in
            state.lastDelta = delta
            return state.waiters.compactMap(\.owner)
        }
        var states: [ObjectIdentifier: OwnerState] = [:]
        for owner in owners {
            let key = ObjectIdentifier(owner)
            if states[key] == nil { states[key] = owner.state }
        }
        let ready = queue.withLock { state in
            state.take { waiter in
                guard let owner = waiter.owner else { return true }
                switch states[ObjectIdentifier(owner)] {
                case .ready, .gone: return true
                case .paused, nil: return false
                }
            }
        }
        for waiter in ready {
            if let owner = waiter.owner, case .gone = states[ObjectIdentifier(owner)] {
                waiter.continuation.resume(throwing: CancellationError())
            } else {
                waiter.continuation.resume()
            }
        }
    }

    /// The time since the last frame scaled by `Engine.timeScale`.
    private func frameDelta() -> Double {
        if let tree = Engine.getMainLoop() as? SceneTree {
            return tree.root.getProcessDeltaTime()
        }
        let ticks = Time.getTicksUsec()
        defer { lastTicks = ticks }
        guard let lastTicks else { return 0 }
        return Double(ticks &- lastTicks) / 1_000_000 * Double(Engine.timeScale)
    }
}

/// Waits measured in frames, on `GodotMainActor`.
///
/// ```swift
/// let frames = GodotFrames()
/// try await frames.next()
/// try await frames.wait(seconds: 0.5)
/// try await frames.waitUntil { player.isOnFloor() }
/// ```
///
/// Every wait throws `CancellationError` when the task is cancelled, and when the engine
/// shuts down.
///
/// Create it with ``init(owner:)`` to make the waits follow a node: they then advance only on
/// frames where the node is in the tree and can process.  The tasks of a `GodotTasks` get
/// such a value for their owner.
public struct GodotFrames: Sendable {
    let owner: FramesOwner?
    let taskToken: UInt64?

    /// Waits that advance every frame, including while the scene tree is paused.
    public init() {
        owner = nil
        taskToken = nil
    }

    /// Waits that advance only on frames `owner` can process, and throw once it is freed.
    ///
    /// The owner can process when it is in the tree, is not paused, and its process mode is
    /// not disabled.  The owner is not retained.  After it is freed, a pending wait throws
    /// `CancellationError` at the start of the next frame.
    @GodotMainActor
    public init(owner: Node) {
        self.owner = FramesOwner(owner)
        taskToken = nil
    }

    init(owner: FramesOwner, taskToken: UInt64) {
        self.owner = owner
        self.taskToken = taskToken
    }

    /// Suspends until the next frame the owner can process.  The task continues at the
    /// start of that frame, before any node's `_process`.
    @GodotMainActor
    public func next() async throws {
        try Task.checkCancellation()
        while true {
            do {
                try await withTaskExecutorPreference(FrameWaitExecutor.shared) {
                    try await suspendForFrame()
                }
            } catch {
                GodotMainActorHooks.frameWaitArrived()
                throw error
            }
            GodotMainActorHooks.frameWaitArrived()
            // Cancelled before the task ran, but after this frame's tick
            try Task.checkCancellation()
            // Tasks resumed in one frame arrive in no particular order, and one that ran
            // first may have paused or freed the owner since the tick resumed this one.
            switch owner?.state ?? .ready {
            case .ready:
                return
            case .paused:
                continue
            case .gone:
                throw CancellationError()
            }
        }
    }

    @GodotMainActor
    private func suspendForFrame() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let waiter = FrameClock.Waiter(owner: owner, taskToken: taskToken, continuation: continuation)
            if !FrameClock.shared.add(waiter) {
                // Balance frameWaitArrived() even when teardown refuses a new wait.
                GodotMainActorHooks.willResumeFrameWait()
                continuation.resume(throwing: CancellationError())
            }
        }
    }

    /// Suspends for `count` frames the owner can process.  Returns at once if `count` is
    /// zero or less.
    public nonisolated(nonsending) func wait(frames count: Int) async throws {
        for _ in 0 ..< count {
            try await next()
        }
    }

    /// Suspends for `seconds` of process time.  `Engine.timeScale` is applied, and time when the owner is not processing isn't counted.
    ///
    /// Time is counted in whole frames: a wait of more than zero seconds takes at least one
    /// frame, and ends on the first frame at or after `seconds`.
    public nonisolated(nonsending) func wait(seconds: Double) async throws {
        var elapsed = 0.0
        while elapsed < seconds {
            try await next()
            elapsed += FrameClock.shared.delta
        }
    }

    /// Checks `condition` now, and then once per frame the owner can process, until it is true.
    ///
    /// `condition` runs on the caller's actor.  Call this from `GodotMainActor` if it touches
    /// Godot objects.
    public nonisolated(nonsending) func waitUntil(_ condition: () -> Bool) async throws {
        try Task.checkCancellation()
        while !condition() {
            try await next()
        }
    }

    /// Waits for one emission of `signal`, then, if the owner cannot process at that
    /// point, for the next frame it can.
    ///
    /// Plain ``SignalWithArguments/emitted`` resumes whatever the owner's state, as
    /// GDScript's `await` does.  This one holds the task back while its node is paused or
    /// out of the tree, as the rest of `GodotFrames` does.
    public nonisolated(nonsending) func wait<each T>(for signal: SignalWithArguments<repeat each T>) async throws -> (repeat each T) {
        let payload = try await signal.emitted
        try await untilOwnerIsReady()
        return payload
    }

    /// Waits for one emission of `signal`, then, if the owner cannot process at that
    /// point, for the next frame it can.  See `wait(for:)`.
    public nonisolated(nonsending) func wait(for signal: Signal) async throws -> [Variant?] {
        let arguments = try await signal.emitted
        try await untilOwnerIsReady()
        return arguments
    }

    @GodotMainActor
    private func untilOwnerIsReady() async throws {
        switch owner?.state ?? .ready {
        case .ready:
            return
        case .paused:
            try await next()
        case .gone:
            throw CancellationError()
        }
    }
}

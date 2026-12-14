//
//  GodotMainActor.swift
//  SwiftGodot
//
//  A global actor whose executor is Godot's main thread, on every platform.
//
//  Swift's `MainActor` runs on the process's main dispatch queue. This is not guaranteed
//  to be the same as Godot's main thread and in fact it often is not. Therefore `MainActor`
//  jobs can run on a thread other than Godot's where touching the scene tree races the engine.
//  `GodotMainActor` exists to address this by guaranteeing code is scheduled on
//  Godot's main thread on every platform, and works even with custom MainLoops.
//

import Foundation
import GDExtension

/// The global actor for code that must run on Godot's main thread.
///
/// Its jobs run at the start of each frame, from `SceneTree`'s `process_frame` signal,
/// before any node's `_process`.  On Godot 4.5 and later they also run once more after
/// every `_process`, from the main loop's frame callback. Async signals can
/// reach the executor on a later frame. No setup is required, on Godot 4.5
/// and later the main loop's startup callback starts the executor, and on earlier versions
/// the first job queued does.
///
/// ```swift
/// @Callable
/// func openDoor() {
///     Task { @GodotMainActor in
///         try await door.animationFinished.emitted
///         door.collision.disabled = true
///     }
/// }
/// ```
///
/// From synchronous code that Godot calls on its main thread, such as `_process` or a
/// signal callback, use `GodotMainActor.assumeIsolated { ... }` to call isolated code directly.
///
/// For waits measured in frames or seconds, and for tasks that follow a node's lifetime,
/// see `GodotFrames` and `GodotTasks`.
@globalActor
public actor GodotMainActor {
    /// The shared actor instance.  You do not usually need it: annotate code with
    /// `@GodotMainActor` instead.
    public static let shared = GodotMainActor()

    /// The executor that runs the actor's jobs on Godot's main thread.
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        GodotMainActorExecutor.shared.asUnownedSerialExecutor()
    }

    /// Runs `operation` synchronously, isolated to `GodotMainActor`, when called on Godot's
    /// main thread.  Traps anywhere else.
    ///
    /// Use it from synchronous code that Godot calls on its main thread, such as `_ready`,
    /// `_process`, a `@Callable` method or a signal callback.  No task is created, and the
    /// operation runs before this function returns.
    ///
    /// ```swift
    /// override func _process(delta: Double) {
    ///     GodotMainActor.assumeIsolated {
    ///         updateHud()     // a @GodotMainActor function
    ///     }
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - operation: The code to run.
    ///   - file: The caller's file, reported if called off the main thread.
    ///   - line: The caller's line, reported if called off the main thread.
    /// - Returns: The value that `operation` returns.
    public static func assumeIsolated<T>(
        _ operation: @GodotMainActor () throws -> T,
        file: StaticString = #fileID,
        line: UInt = #line
    ) rethrows -> T {
        guard GodotMainActorExecutor.shared.isOnGodotMainThread else {
            fatalError("GodotMainActor.assumeIsolated called off Godot's main thread", file: file, line: line)
        }
        return try withoutActuallyEscaping(operation) { operation in
            try unsafeBitCast(operation, to: (() throws -> T).self)()
        }
    }
}

/// Hooks for the `SwiftGodot` target's `GodotFrames` and `GodotTasks`.  They need `Node`
/// and `SceneTree`, which are generated into `SwiftGodot`, not this runtime module, so
/// they live there and plug into the executor through these.
@_spi(SwiftGodotRuntimePrivate)
public enum GodotMainActorHooks {
    /// Sets the handlers called on the main thread at the start of each frame, before
    /// queued jobs run, and when the engine shuts down, before the final drain.
    public static func install(frameStarted: @escaping () -> Void, shuttingDown: @escaping () -> Void) {
        GodotMainActorExecutor.shared.setHooks(frameStarted: frameStarted, shuttingDown: shuttingDown)
    }

    /// Only explicit frame waits participate in the frame-start barrier.
    /// Pair with ``frameWaitArrived()`` once the task runs on GodotMainActor.
    public static func willResumeFrameWait() {
        GodotMainActorExecutor.shared.willResumeFrameWait()
    }

    /// Called by the resumed task once it runs on `GodotMainActor` again.
    public static func frameWaitArrived() {
        GodotMainActorExecutor.shared.frameWaitArrived()
    }
}

/// Queues jobs from any thread and runs them on Godot's main thread.
final class GodotMainActorExecutor: SerialExecutor, @unchecked Sendable {
    static let shared = GodotMainActorExecutor()

    /// How long a drain waits for resumed tasks still on their way to this executor.  They
    /// normally arrive within a fraction of a millisecond. A longer delay means the global
    /// executor's threads are all busy, and waiting for them would only stall the frame.
    static let frameWaitTimeout: TimeInterval = 0.005

    private enum PumpState {
        /// No pump; the next job requests one.
        case none
        /// A deferred call to install the pump is queued.
        case requested
        /// Draining from `process_frame`, or from the main loop's frame callback when the
        /// main loop is not a `SceneTree`.
        case installed
        /// The engine is shutting down; nothing is drained any more.
        case shutDown
    }

    /// Guards every property below, and wakes a drain waiting for jobs to arrive.
    private let condition = NSCondition()
    private var jobs: [UnownedJob] = []
    private var frameWaitsInFlight = 0
    // Only shutdown cancels these waits or waits for disconnection. The
    // registry holds no strong reference to any signal emitter.
    private var signalWaits: [ObjectIdentifier: OneShotAwaiter<[Variant?]>] = [:]
    private var shuttingDown = false
    private var pumpState = PumpState.none
    private var isDraining = false
    /// Set when a drain gave up waiting for arrivals, and cleared once every one of them
    /// has arrived.  While set, drains do not wait. A busy thread pool causes a single stall
    private var arrivalsAreLate = false
    private var reportedLateArrivals = false
    private var frameStartedHook: (() -> Void)?
    private var shuttingDownHook: (() -> Void)?

    // Main thread only
    private var pumpCallable: Callable?
    private var pumpTarget: Object?
    private var drainsFromTree = false
    /// The process frame `frameStartedHook` last ran for.
    private var lastStartedFrame: UInt?
    nonisolated(unsafe) private var mainThread: Thread?

    func enqueue(_ job: consuming ExecutorJob) {
        let unownedJob = UnownedJob(job)
        condition.lock()
        jobs.append(unownedJob)
        let requestPump = pumpState == .none
        if requestPump {
            pumpState = .requested
        }
        condition.signal()
        condition.unlock()

        // Deferred calls are safe to queue from any thread, until the engine starts to
        // delete its message queue.
        if requestPump && isReleaseAllowed() {
            Callable { _ in
                GodotMainActorExecutor.shared.installPump()
                return nil
            }.callDeferred()
        }
    }

    func setHooks(frameStarted: @escaping () -> Void, shuttingDown: @escaping () -> Void) {
        condition.lock()
        frameStartedHook = frameStarted
        shuttingDownHook = shuttingDown
        condition.unlock()
    }

    func asUnownedSerialExecutor() -> UnownedSerialExecutor {
        UnownedSerialExecutor(ordinary: self)
    }

    func recordMainThread() {
        mainThread = Thread.current
    }

    var isOnGodotMainThread: Bool {
        guard let mainThread else { return false }
        return Thread.current === mainThread
    }

    func checkIsolated() {
        precondition(isOnGodotMainThread, "Expected to be on Godot's main thread, isolated to GodotMainActor")
    }

    func isIsolatingCurrentContext() -> Bool? {
        isOnGodotMainThread
    }

    // MARK: Pump

    /// Starts draining every frame.  Called on the main thread: from the main loop's startup
    /// callback on Godot 4.5 and later, or else from a deferred call queued by the first job.
    /// The deferred call also reinstalls the pump after ``uninstallPump()``.
    func installPump() {
        condition.lock()
        let state = pumpState
        if state == .none || state == .requested {
            pumpState = .installed
        }
        condition.unlock()
        guard state == .none || state == .requested else { return }

        mainThread = Thread.current
        if let loop = Engine.getMainLoop() {
            let callable = Callable { _ in
                GodotMainActorExecutor.shared.frame()
                return nil
            }
            // `process_frame` is SceneTree's.  A custom MainLoop does not have it, and is
            // drained from the main loop's frame callback instead.
            if loop.hasSignal("process_frame"), loop.connect(signal: "process_frame", callable: callable) == .ok {
                pumpCallable = callable
                pumpTarget = loop
                drainsFromTree = true
            }
        }
        if !drainsFromTree && gi.register_main_loop_callbacks == nil {
            GD.printErr("GodotMainActor: the main loop has no process_frame signal, and this Godot has no main loop callbacks; tasks will not run")
        }
        drain()
    }

    /// Stops draining from `process_frame`, so the connection does not outlive this
    /// extension.  The next job installs the pump again.
    func uninstallPump() {
        if let pumpTarget, let pumpCallable, pumpTarget.isConnected(signal: "process_frame", callable: pumpCallable) {
            pumpTarget.disconnect(signal: "process_frame", callable: pumpCallable)
        }
        pumpTarget = nil
        pumpCallable = nil
        drainsFromTree = false
        condition.lock()
        if pumpState == .installed {
            pumpState = .none
        }
        condition.unlock()
    }

    /// The main loop's per-frame callback, which runs after every `_process`. 
    /// `process_frame` means this frame has already started, so we drain what was queued
    /// during processing. For instance, tasks resumed by signals emitted from `_process`.
    /// Otherwise this is just starting the frame.
    func mainLoopFrame() {
        condition.lock()
        let installed = pumpState == .installed
        condition.unlock()
        guard installed else { return }
        if drainsFromTree {
            drain()
        } else {
            frame()
        }
    }

    func trackSignalWait(_ waiter: OneShotAwaiter<[Variant?]>) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        guard !shuttingDown else { return false }
        signalWaits[ObjectIdentifier(waiter)] = waiter
        return true
    }

    func finishSignalWait(_ waiter: OneShotAwaiter<[Variant?]>) {
        condition.lock()
        signalWaits.removeValue(forKey: ObjectIdentifier(waiter))
        condition.signal()
        condition.unlock()
    }

    /// Stop admission before cancelling so cleanup cannot park a second
    /// signal wait on a tree about to disappear. Never cancel under the lock.
    func shutDown() {
        condition.lock()
        guard !shuttingDown else { condition.unlock(); return }
        shuttingDown = true
        let hook = shuttingDownHook
        let pending = Array(signalWaits.values)
        condition.unlock()

        hook?()
        for waiter in pending { waiter.cancel() }
        drain()
        uninstallPump()
        condition.lock()
        pumpState = .shutDown
        condition.unlock()
    }

    /// Starts the frame, once per process frame. Several extensions sharing this runtime
    /// each register main loop callbacks, which would otherwise count every frame more than
    /// once.
    private func frame() {
        let frameNumber = Engine.getProcessFrames()
        if frameNumber != lastStartedFrame {
            lastStartedFrame = frameNumber
            condition.lock()
            let hook = frameStartedHook
            condition.unlock()
            hook?()
        }
        drain()
    }

    // MARK: Draining

    func willResumeFrameWait() {
        condition.lock()
        frameWaitsInFlight += 1
        condition.unlock()
    }

    func frameWaitArrived() {
        condition.lock()
        frameWaitsInFlight -= 1
        condition.signal()
        condition.unlock()
    }

    /// Drain jobs already submitted. Only a frame-clock continuation can
    /// hold a live frame open. Signal waits participate exclusively in the
    /// final drain, while Godot can still disconnect cancelled listeners.
    func drain() {
        condition.lock()
        guard !isDraining, pumpState != .shutDown else {
            condition.unlock()
            return
        }
        isDraining = true
        var deadline: Date? = nil
        while true {
            if jobs.isEmpty {
                if frameWaitsInFlight == 0 && (!shuttingDown || signalWaits.isEmpty) {
                    arrivalsAreLate = false
                    break
                }
                if arrivalsAreLate && !shuttingDown {
                    break
                }
                // Teardown runs once, outside the frame budget. Bound it even
                // if an application has blocked every cooperative worker.
                let waitUntil = deadline ?? Date(timeIntervalSinceNow: shuttingDown ? 0.25 : Self.frameWaitTimeout)
                deadline = waitUntil
                if !condition.wait(until: waitUntil) && jobs.isEmpty {
                    let report = shuttingDown || !reportedLateArrivals
                    arrivalsAreLate = true
                    reportedLateArrivals = true
                    let message = shuttingDown
                        ? "GodotMainActor: shutdown timed out with \(signalWaits.count) pending signal waits and \(frameWaitsInFlight) frame waits"
                        : "GodotMainActor: frame waits exceeded \(Int(Self.frameWaitTimeout * 1000)) ms. Late jobs will run on a later drain."
                    if report {
                        condition.unlock()
                        GD.printErr(message)
                        condition.lock()
                    }
                    break
                }
                continue
            }
            let batch = jobs
            jobs.removeAll(keepingCapacity: true)
            condition.unlock()
            for job in batch {
                job.runSynchronously(on: asUnownedSerialExecutor())
            }
            condition.lock()
        }
        isDraining = false
        condition.unlock()
    }
}

// MARK: Main loop callbacks

/// Called from the extension's entry point, which Godot runs on its main thread. We record
/// that thread, and register the main loop callbacks for `library` on Godot 4.5 and later.
func prepareGodotMainActor(library: UnsafeMutableRawPointer) {
    GodotMainActorExecutor.shared.recordMainThread()
    guard let register = gi.register_main_loop_callbacks else { return }
    var callbacks = GDExtensionMainLoopCallbacks(
        startup_func: godotMainActorMainLoopStartup,
        shutdown_func: godotMainActorMainLoopShutdown,
        frame_func: godotMainActorMainLoopFrame)
    register(library, &callbacks)
}

private func godotMainActorMainLoopStartup() {
    GodotMainActorExecutor.shared.installPump()
}

private func godotMainActorMainLoopShutdown() {
    GodotMainActorExecutor.shared.shutDown()
}

private func godotMainActorMainLoopFrame() {
    GodotMainActorExecutor.shared.mainLoopFrame()
}

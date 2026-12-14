# Concurrency

Run Swift `async` code on the main thread of Godot, wait for frames, and attach tasks
to the lifetime of a node.

## Overview

Godot permits access to the scene tree only from its main thread. Swift concurrency runs
code on actors. Thus, async code that uses Godot needs an actor whose executor *is* the
main thread of Godot. That actor is ``GodotMainActor``.

SwiftGodot gives you three tools:

| Tool | Use |
|---|---|
| ``GodotMainActor`` | Run code on the main thread of Godot. |
| ``GodotFrames`` | Wait for frames, for process time, or for a condition. |
| ``GodotTasks`` | Run named tasks that stop when their node is freed, and that pause with it. |

### Why not MainActor

`MainActor` runs on the main dispatch queue of the process. On macOS, the main thread of
Godot services that queue while it pumps AppKit events. Thus `@MainActor` code runs on
the correct thread, but only because of an implementation detail. On Linux and Windows,
`MainActor` jobs run on a different thread and race the engine. Code that works on a Mac
can crash intermittently on other platforms.

``GodotMainActor`` has the same behavior on all platforms. Its jobs run on the main
thread of Godot at the start of each frame, from the `process_frame` signal of
`SceneTree`, before the `_process` call of any node. On Godot 4.5 and later, they also
run one more time after `_process`. No setup is necessary.

```swift
@Callable
func openDoor() {
    Task { @GodotMainActor in
        try await door.animationFinished.emitted
        door.collision.disabled = true
    }
}
```

### Running code on GodotMainActor

Annotate functions and types with `@GodotMainActor`, as you do with `@MainActor`. There
are three ways to get to isolated code.

**From synchronous code, start a task.** The task starts when ``GodotMainActor`` runs its
jobs the next time.

```swift
Task { @GodotMainActor in
    try await showIntro()
}
```

**From synchronous code that Godot calls on its main thread, call the code directly.**
In an ordinary main-thread processing group, Godot calls `_ready` and `_process` on
its main thread. Signal callbacks run on the emitting thread by default, which can
be a worker. Only use `GodotMainActor.assumeIsolated` when you know the call is on
Godot's main thread. It calls isolated code immediately.

```swift
@GodotMainActor
func updateHud() {
    // ...
}

override func _process(delta: Double) {
    GodotMainActor.assumeIsolated {
        updateHud()
    }
}
```

`assumeIsolated` stops the program if you call it from a thread that is not the main
thread of Godot.

**From a different thread, use `await`.** The call moves to the main thread of Godot and
runs when ``GodotMainActor`` runs its jobs the next time.

```swift
@GodotMainActor
func report(_ message: String) {
    GD.print(message)
}

Task.detached {
    let result = expensiveComputation()     // on a worker thread
    await report("Result: \(result)")       // on the main thread of Godot
}
```

### Waiting for frames

``GodotFrames`` supplies the waits that GDScript writes as
`await get_tree().process_frame` or `await get_tree().create_timer(t).timeout`:

```swift
let frames = GodotFrames()
try await frames.next()                         // the next frame
try await frames.wait(frames: 10)
try await frames.wait(seconds: 0.5)             // process time, scaled by Engine.timeScale
try await frames.waitUntil { player.isOnFloor() }
```

A frame wait targets the start of the frame, before node processing. On iOS 18,
macOS 15, visionOS 2 and later, SwiftGodot routes the frame continuation directly
through the engine queue. The preference ends before your code resumes. Earlier
systems can experience delayed frame waits under heavy worker load.

Remember these rules:

- All waits throw `CancellationError` when the task is cancelled and when the engine
  shuts down.
- `wait(seconds:)` counts process time in full frames. For a time that is more than
  zero, it waits for a minimum of one frame, and it can continue a small time after the
  specified time.
- `waitUntil` examines its condition immediately, and then one time for each frame. If
  the condition is already true, it does not wait.
- `waitUntil` runs its condition on the actor of the caller. Call it from
  ``GodotMainActor`` if the condition uses Godot objects.
- A `GodotFrames()` value that has no owner advances on each frame, also while the scene
  tree is paused.

### Waits that follow a node

Give ``GodotFrames`` an owner node to make its waits follow that node:

```swift
Task { @GodotMainActor in
    let frames = GodotFrames(owner: enemy)
    try await frames.wait(seconds: 1)
    enemy.attack()
}
```

These waits advance only on frames where the owner is in the tree and can process. They
do not advance while the owner is paused, or while its process mode is disabled. After
the owner is freed, the wait throws `CancellationError` at the start of the next frame.

`GodotFrames.wait(for:)` waits for one emission of a signal and returns its payload. If
the owner cannot process at that time, it then waits for the next frame where the owner
can process. The `emitted` property of a signal does not do this. It resumes in all
owner states, as the `await` of GDScript does.

### Tasks that follow a node

The coroutine logic of a node must usually stop when the node is freed, and must not
advance while the node is paused. ``GodotTasks`` runs named tasks for an owner node:

```swift
@Godot
class Door: Node3D {
    lazy var tasks = GodotTasks(owner: self)

    @Callable
    func open() {
        tasks.run("Open") { frames in
            animation.play("open")
            try await frames.wait(for: animation.animationFinished)
            try await frames.wait(seconds: 2)
            animation.play("close")
        }
    }
}
```

The task body gets a ``GodotFrames`` value that follows the owner. The body runs on
``GodotMainActor``.

- **Start.** A task first runs when ``GodotMainActor`` runs its jobs the next time. If
  the owner cannot process at that time, the task starts on the first frame where it can.
- **Pause.** The ``GodotFrames`` waits of the task, `GodotFrames.wait(for:)` included,
  advance only on frames where the owner is in the tree and can process.
- **Owner freed.** The task is cancelled immediately when the owner is freed. This
  occurs for all types of wait: a frame, a signal of a different object, or a script
  call. A cancelled signal wait disconnects from the signal.
- **Names.** If you run a task with a name that is in use, the earlier task is
  cancelled. If the earlier task did not start yet, it does not run.
  ``GodotTasks/isRunning(_:)`` tells you if a task with a given name is in progress.
- **Cancellation.** ``GodotTasks/cancel(_:)``, `cancel(where:)` and
  ``GodotTasks/cancelAll()`` cancel tasks explicitly. A task that is in progress keeps
  its `GodotTasks` object alive. Thus, the release of your reference to the object does
  not cancel its tasks. To stop them, cancel them or free the owner.
- **Errors.** A cancelled task stops at its current wait, which throws
  `CancellationError`. Catch this error only if you must clean up, and then throw it
  again or return. SwiftGodot writes other errors that a task throws to the Godot log
  as `Task "<name>" failed: <error>`.

Call ``GodotTasks/run(_:file:line:_:)`` only on the main thread of Godot. The function
stops the program if you call it from a different thread. It is not `@GodotMainActor`,
so `_ready`, `_process` and `@Callable` methods can call it directly.

### Signal delivery

Use `connectImmediate` when an engine-thread signal must update state before
the emitter continues. The callback runs inside the emission, so it can reenter
your code. Keep it short, and disconnect it when the listener is done.

```swift
@GodotMainActor
func observeName(of node: Node) throws -> Callable {
    try node.renamed.connectImmediate {
        updateHud()
    }
}
// Later, on GodotMainActor, call node.renamed.disconnect(token).
```

An immediate listener has no deferred option. It checks actor isolation on every
emission. Emitting from a worker with an immediate listener is a programming
error and stops the program.

Use `try await signal.emitted` to wait for the first payload with the caller's
isolation. The one-shot connection consumes a single emission. Neither the
emitter nor the frame waits for the continuation to run. The task can resume
later in the same frame or several frames later. A task waiting on
``GodotMainActor`` can therefore safely return to Godot after a worker emits.
Cancellation disconnects the listener and throws `CancellationError` if it wins
the race with delivery. A destroyed target can throw `SignalAwaitError.targetUnavailable`.
`GodotFrames.wait(for:)` adds owner pause behavior to this same async contract.

### Shutdown

On Godot 4.5 and later, shutdown cancels ``GodotTasks`` tasks, frame waits and
signal waits registered on ``GodotMainActor``. New actor signal waits fail with
`CancellationError` during teardown. A final drain allows up to 250 ms for
outstanding frame and signal continuations to arrive for cleanup. This cannot
guarantee completion of arbitrary work. Jobs submitted after shutdown do not run.

Earlier Godot versions have no main loop shutdown callback. Cancel outstanding
tasks yourself while the scene is still running.

### Timing

- ``GodotMainActor`` runs queued jobs at frame start. On Godot 4.5 and later it
  runs another batch after `_process`. Jobs in one batch have no specified order.
- A scoped task executor keeps frame waits off the cooperative worker pool on
  systems with `TaskExecutor` support. It also queues the continuation when it
  originates on the engine thread so the clock can finish its tick first.
- Only outstanding frame continuations use the 5 ms scheduling allowance. It
  covers older systems and late arrivals. A pending async signal cannot hold a
  live frame open. Use an immediate listener for work inside an emission.
- With a custom `MainLoop` that has no `process_frame` signal, jobs run from the frame
  callback of the main loop, after `_process`.

### Godot version differences

The actor uses the main loop callbacks that Godot 4.5 added to GDExtension. On earlier
versions it uses only the `process_frame` signal.

| Behavior | Godot 4.5 and later | Before Godot 4.5 |
|---|---|---|
| Executor start | At engine startup | When the first job is queued |
| Jobs run | At the start of the frame, and after `_process` | At the start of the frame |
| Earliest async delivery from `_process` on the actor | After `_process` | Next frame |
| Engine shutdown | Cancels managed tasks, frame waits and actor signal waits | No shutdown callback |
| Custom `MainLoop` without `process_frame` | Supported | Not supported, jobs do not run |

### Messages in the log

**`GodotMainActor: frame waits exceeded 5 ms. Late jobs will run on a later drain.`**

A frame continuation took too long to reach the actor.
This message appears once. The actor will run late jobs at its next opportunity.
Avoid blocking cooperative worker threads with long synchronous work.

**`GodotMainActor: shutdown timed out with … pending signal waits and … frame waits`**

One or more continuations did not arrive during the final drain. Check for blocked
workers and cancel long-lived tasks before quitting.

**`GodotMainActor: the main loop has no process_frame signal, and this Godot has no main loop callbacks; tasks will not run`**

The project uses a custom `MainLoop` that is not a `SceneTree`, on a version before
Godot 4.5. Use Godot 4.5 or later, or use a `SceneTree`.

**`Task "<name>" failed: <error>`**

A ``GodotTasks`` task threw an error that is not `CancellationError`. The task stopped.

## Topics

### Actor

- ``GodotMainActor``

### Waiting and tasks

- ``GodotFrames``
- ``GodotTasks``

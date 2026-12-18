# Signal timing and shutdown

Run this probe on macOS with the pinned Godot 4.9-dev executable and a Swift 6 toolchain.

```sh
swift build --product SwiftGodot
scripts/test-signal-delivery --godot "$GODOT_BIN" \
  --bin-path "$(swift build --show-bin-path)" --output-dir .build/signal-delivery
```

Each launch checks 30 pairs of listeners on the same signal. The immediate
listener must run exactly once before emission returns. The async waiter must
run once on the engine actor. Its frame delay is recorded for diagnosis.
Every fifth emission adds 24 cooperative tasks in the two loaded modes. One
mode suspends each task for 30 ms and the other blocks each worker for 30 ms.
The engine thread never sleeps in the probe.

Each process also emits a three-argument signal from a Godot worker and verifies
the copied payload on the engine actor. That stage avoids frame waits, so signal
timing and frame scheduling can be measured independently.

A separate stage checks four exact three-frame waits. The loaded modes repeat
their 24-task burst at each wait and check that the frame executor preference
ends before control returns to the caller. Only shutdown waits for pending
continuations. A live frame drains queued work immediately.

Each process quits with both a frame wait and a signal wait pending. Shutdown
must cancel both, disconnect the listener and refuse to rearm it.

Use `--full` to rotate the three modes over 12 rounds, for 1,080 pairs in 36
fresh processes. Inspect `results.json` and the corresponding logs. A timeout,
an engine diagnostic, missing delivery or incomplete shutdown fails the run.
The asynchronous delay has no threshold.

Run `GodotMainActorTests` and `ConcurrencyDocumentationTests` in the SwiftGodot
test project to check frame-start and processing phases separately.

## Reading the trace

Each event in `results.json` contains a process frame, phase, Godot thread ID
and monotonic timestamp in nanoseconds at emission, in the synchronous callback,
and on actor resumption. Delays start at emission. Thread IDs and absolute
timestamps are local to the run. A `process_frame` listener installed after
the actor's listener marks phases. `startup` precedes the first marker.
`beforeMarker` and `afterMarker` distinguish sides of that marker in the
current process frame. Neither identifies an exact engine function.

`summary.json` separates all samples from the subset that launched workers.
It records later-frame counts, nearest-rank latency percentiles and events
over 5 ms for comparison with upstream SwiftGodot 4.8's scheduling allowance.
Casa has no such wait during live frames. Elapsed time includes engine work,
scheduler delays and measurement overhead. It cannot establish that a
scheduler missed its deadline. Cross-frame delivery can take less than 5 ms.
No trace hooks are compiled into the runtime.

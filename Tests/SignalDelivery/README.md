# Signal timing and shutdown

Run this probe on macOS with the Godot 4.8 executable and a Swift 6 toolchain.

```sh
swift build --product SwiftGodot
scripts/test-signal-delivery --godot .build/tools/godot \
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

A separate stage checks four exact three-frame waits. On macOS 15 and later,
the loaded modes repeat their 24-task burst at each wait and check that the
frame executor preference ends before control returns to the caller. macOS 14
runs this stage without induced load because it lacks `TaskExecutor`.

Each process quits with both a frame wait and a signal wait pending. Shutdown
must cancel both, disconnect the listener and refuse to rearm it.

Use `--full` to rotate the three modes over 12 rounds, for 1,080 pairs in 36
fresh processes. Inspect `results.json` and the corresponding logs. A timeout,
an engine diagnostic, missing delivery or incomplete shutdown fails the run.
The asynchronous delay has no threshold.

Run `GodotMainActorTests` and `ConcurrencyDocumentationTests` in the SwiftGodot
test project to check frame-start and processing phases separately.

# Apple tests

Use the sibling GodotApple checkout on Apple silicon. Build the pinned 4.9-dev editor once and repeat when its revision or toolchain changes.

```sh
make -C ../GodotApple editor
export GODOT_BIN="$(python3.15 -IB ../GodotApple/scripts/editor.py path)"
make verify
make build-docs
```

`make verify` prefers an explicit `GODOT_BIN`, then the sibling's editor path, then `godot` on PATH for a standalone checkout. The API check compares the editor's version and Git prefix with [the engine pin](Dependencies/godot.json), and verifies all three export hashes. For a full source and binary receipt check use `make -C ../GodotApple editor-check`. The [generator guide](Generator/README.md) covers API refreshes and Swift baseline comparisons.

Before compiling Swift, `make verify` checks the generator's class API and every
required and optional import in the runtime's `GodotInterface` initializer.
Run `scripts/check-engine-api --godot /path/to/godot` for just these checks.
The same local editor exports `extension_api.json`, `gdextension_interface.h` and
`gdextension_interface.json` in a temporary directory. Keep imports as literal
`load` or `loadOptional` calls in `Sources/SwiftGodotRuntime/EntryPoint.swift`.
Both forms must name a current function in the pinned editor. An optional
function can still be unavailable in a particular host at runtime.

The runner registers the fixture in an isolated cache before the editor import. Both processes must complete normally. The controls in `scripts/test-runner` exercise invalid setups, stale or malformed results, and abnormal exits. Some individual test bodies intentionally exercise invalid Godot calls. Inspect unexpected diagnostics separately.

Local verification is the release check. The optional GitHub Actions job is manual. It builds the pinned engine commit from source.
From Actions, select **Apple bindings**, choose **Run workflow**, and select
a trusted branch. Pushes and pull requests do not start the job. It has read-only
repository access and runs the same verification and documentation commands.
If GitHub cannot allocate a Mac, no toolchain or test step has run.

Use Apple silicon with macOS 27.3 or later. The host check reads the minimum
from the Swift package. Host patch releases can vary while Xcode 27.3,
Swift 6.4.4 and the macOS 27.3 SDK stay pinned.

For the Swift 6 ownership, signal, API coverage and editor checks, see [the Apple silicon verification guide](SWIFT6.md#verification-on-apple-silicon).

## Run tests that require embedding in a Godot instance

```bash
swift run SwiftGodotTestRunner
```

## Run a specific test suite that requires embedding in a Godot instance

```bash
SWIFTGODOT_TEST_FILTER="SnappingTests" swift run SwiftGodotTestRunner
```

## Run a specific test that requires embedding in a Godot instance

```bash
SWIFTGODOT_TEST_FILTER="SnappingTests.testSnapDouble" swift run SwiftGodotTestRunner
```

## Run other tests

```bash
swift test
```

## Verify the modern runtime against two engines

Use the sibling GodotApple checkout to build the verification editor once.
Repeat the build when its source or Apple compiler changes.

```sh
make -C ../GodotApple strict-editor
make verify-modern
```

The second command checks the strict editor receipt and native resolver,
then builds the bindings once. Both the full 4.9-dev editor and the local
`deprecated=no` editor run the same engine, editor, ownership, signal and
lifecycle tests. The live editor plugin reloads a Swift node and resource
five times, checks both methods and their original IDs, counts the native
references and requires all twelve wrappers to be released after unload.
To run just this case after a Debug build, use
`scripts/test-live-reload --bin-path .build/debug --godot "$GODOT_BIN"`.

The ordinary editor supplies the full API for generation.
The strict editor deliberately exposes fewer classes. Reports from that
second run live in `.build/probes/strict`. Set `SWIFTGODOT_PROBE_ROOT`
to an absolute directory to preserve both runs for independent review.
The full editor reports go directly there and the strict run uses its
`strict` subdirectory. The cached-default lifecycle
fixture intentionally retains one resource to exercise shutdown.

This is a headless macOS comparison. The iOS host still uses the standard
GodotApple archives and has its own simulator and unsigned device checks.

## Isolate math and ownership failures

Use an existing Debug build and a separate optimized build to test the same
editor. The runner imports the project in a fresh profile per filter.
`GODOT_BIN` selects the editor. Each product directory must contain the
three libraries from the same build.

```sh
scripts/test-runtime-diagnostics --bin-path .build/debug --output-dir .build/probes/debug \
  all SignalAwaiterTests BuiltinMathParityTests
for product in SwiftGodot SwiftGodotRuntime SwiftGodotTestExtension; do
    swift build --force-resolved-versions --jobs 4 --product "$product" -c release
done
scripts/test-runtime-diagnostics --runner .build/debug/SwiftGodotTestRunner \
  --bin-path .build/release --output-dir .build/probes/release --repeat 2 \
  all SignalAwaiterTests BuiltinMathParityTests
```

Each run retains a separate log and records native leak diagnostics in
`results.json` even when the process exits normally. Pass a space-separated
list of filters to replace the defaults, e.g. `all MemoryLeakTests
MemoryLeakTests.test_propertylist_leaks`. Compare leaked instances separately
from the number of orphan names and the references per name. The property
list case must register its custom Node and queue its deletion. The image
case performs 10,000 warmup and 10,000 measured iterations.

Swift's DEBUG and the engine's DEBUG_ENABLED are independent. The math tests
compare valid inputs directly. For guarded invalid inputs, they check the
result expected of each side independently, including signed infinity and
NaN. Optimized bindings in a checked editor do not test a release export.

Run the full suite in both modes. A passing test count can still hide an
empty suite, which the runner rejects. The generator scans inactive Swift
branches. SignalAwaiterTests therefore checks independent cancellation
through the public API in both configurations. Four additional tests use
runtime internals available only in Debug.

For the separate worker stress and signal phase trace, see
[Signal timing and shutdown](Tests/SignalDelivery/README.md).

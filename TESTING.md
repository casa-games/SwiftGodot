# Apple tests

Run `make verify` for the locked suite on Apple silicon. Select Godot 4.8 stable using GODOT_BIN or an executable named godot on PATH. Run `make build-docs` to check the separate documentation dependencies.

Before compiling Swift, `make verify` checks the generator's class API and every
required and optional import in the runtime's `GodotInterface` initializer.
Run `scripts/check-engine-api --godot /path/to/godot` for just these checks.
The same official editor exports `extension_api.json` and
`gdextension_interface.json` in a temporary directory. Keep imports as literal
`load` or `loadOptional` calls in `Sources/SwiftGodotRuntime/EntryPoint.swift`.
Both forms must name a current function in the pinned editor. An optional
function can still be unavailable in a particular host at runtime.

The runner registers the fixture in an isolated cache before the editor import. Both processes must complete normally. The controls in `scripts/test-runner` exercise invalid setups, stale or malformed results, and abnormal exits. Some individual test bodies intentionally exercise invalid Godot calls. Inspect unexpected diagnostics separately.

Local verification is the release check. The optional GitHub Actions job is manual.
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
then builds the bindings once. Both the official 4.8 editor and the local
`deprecated=no` editor run the same engine, editor, ownership, signal and
lifecycle tests. The live editor plugin reloads a Swift node and resource
five times, checks both methods and their original IDs, counts the native
references and requires all twelve wrappers to be released after unload.
To run just this case after a Debug build, use
`scripts/test-live-reload --bin-path .build/debug --godot "$GODOT_BIN"`.

The official editor supplies the full API for generation.
The strict editor deliberately exposes fewer classes. Reports from that
second run live in `.build/probes/strict`. The cached-default lifecycle
fixture intentionally retains one resource to exercise shutdown.

This is a headless macOS comparison. The iOS host still uses the standard
GodotApple archives and has its own simulator and unsigned device checks.

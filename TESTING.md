# Apple tests

Run `make verify` for the locked suite on Apple silicon. Select Godot 4.8 stable using GODOT_BIN or an executable named godot on PATH. Run `make build-docs` to check the separate documentation dependencies.

The runner registers the fixture in an isolated cache before the editor import. Both processes must complete normally. The controls in `scripts/test-runner` exercise invalid setups, stale or malformed results, and abnormal exits. Some individual test bodies intentionally exercise invalid Godot calls. Inspect unexpected diagnostics separately.

The hosted Apple job selects Xcode 27.2 and checks the actual host before compiling. A runner with an older OS cannot run the host tools even if the SDK is installed. Use the same commands locally while the hosted image catches up. CI has read-only repository access.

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

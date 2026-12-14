# Apple tests

Run `make verify` for the locked suite on Apple silicon. Select Godot 4.8 stable using GODOT_BIN or an executable named godot on PATH. Run `make build-docs` to check the separate documentation dependencies.

The runner registers the fixture in an isolated cache before the editor import. Both processes must complete normally. The controls in `scripts/test-runner` exercise invalid setups, stale or malformed results, and abnormal exits. Some individual test bodies intentionally exercise invalid Godot calls. Inspect unexpected diagnostics separately.

Local verification is the release check. The optional GitHub Actions job is manual.
From Actions, select **Apple bindings**, choose **Run workflow**, and select
a trusted branch. Pushes and pull requests do not start the job. It has read-only
repository access and runs the same verification and documentation commands.
If GitHub cannot allocate a Mac, no toolchain or test step has run.

Use Apple silicon with macOS 27.2 or later. The host check reads the minimum
from the Swift package. Host patch releases can vary while Xcode 27.2,
Swift 6.4.2 and the macOS 27.2 SDK stay pinned.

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

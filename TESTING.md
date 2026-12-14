# How to run tests

`godot` executable must be in PATH (needed by SwiftGodotTestRunner).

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

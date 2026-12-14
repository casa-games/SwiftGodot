# Swift 6 with Godot 4.8

This source fork starts at [SwiftGodot 4.8, commit 3a4b608](https://github.com/migueldeicaza/SwiftGodot/commit/3a4b608044504c86edf1e9d54441cbcd0f883d49). It retains the split SwiftGodot, SwiftGodotRuntime and GDExtension modules. The bundled extension API identifies Godot 4.8 stable, single precision.

[The Cafecito Games Swift 6 migration](https://github.com/cafecito-games/SwiftGodot/commit/c12e61bd58b7f15bd462ad7966ddd7a3e85de788) informed generator serialization, Sendable option sets and the JSON coding key change. The newer upstream code has its own engine executor and wrapper ownership rules. Those stay in place here. See [LICENSE](LICENSE) for the upstream license.

## Use the local source

Keep SwiftGodot, SwiftGodotKit and GodotApple as sibling checkouts. GodotApple builds the engine. This package builds the language bindings. An application and its host should both resolve this same package identity. Remove any parallel dependency on a binary SwiftGodot distribution before switching the app to source.

```swift
.package(path: "../SwiftGodot")
```

For an application that directly calls Godot APIs, select the `SwiftGodot` product. The smaller `SwiftGodotRuntime` product supports only the core types.

## Concurrency contract

- The build tool uses the main actor to serialize its mutable code-generation registries. The resulting engine bindings keep Godot's own `GodotMainActor`. It can run on a different thread from the Apple UI.
- Call engine APIs from a Godot callback on the engine thread or schedule work with `Task { @GodotMainActor in ... }`. A `GodotTasks.run` body now executes on that actor. Move immutable values between execution contexts. Raw native arguments borrow the C call's address space for that call only.
- A signal can arrive on a worker. The callback copies the argument wrappers into owned storage and transfers them once to the waiting task. Decoding runs there. The underlying object references and collection contents still belong to the engine. Use the engine actor when awaiting signals that carry them.
- The C interface and function table are installed by the host at startup. Drain active callers before shutting down or replacing them. Some cached method handles are immutable process-lifetime C addresses. Use the upstream `with_multi_process` trait for hosts that replace engines.
- The runtime keeps synchronous locks for native callbacks, object ownership and deferred releases. Do not call a client closure while holding a registry lock. The explicit annotations at the C interface and the locked storage deserve individual review when updating upstream.

## Source changes to check when upgrading

The unused public callback pointers and temporary property-list cache fields on `Wrapped` were removed. Property callbacks now return explicitly allocated buffers retained through the corresponding free operation. `RawArguments` no longer conforms to `Sendable`. The generated class name cache is immutable. The SwiftUI host can still install its `ExtensionInterface` through `setExtensionInterface`.

## API coverage

Godot 4.8 declares one argument using the `typeddictionary::` spelling, `EditorContextMenuPlugin._get_menu_options` with a `StringName` key and a `Variant` value. The upstream generator skips this virtual editor callback and prints a diagnostic during generation. Swift's existing `TypedDictionary` collection is available. Calling through this particular callback still needs generator support and an editor test that exercises borrowed dictionary storage.

## Verification

Run from this checkout with an Apple Swift 6.4.2 toolchain.

```sh
swift build --target SwiftGodot
swift test --no-parallel
swift run SwiftGodotTestRunner  # with godot 4.8 on PATH
```

The [engine test runner](TESTING.md) requires a matching Godot executable. Use a separate host test for iOS rendering, app lifecycle, signal delivery and touch. A source package build cannot validate those behaviors. For a new release, compare the checked-in Godot API with the target engine, audit generator output and rerun both the package and host tests.

### Local baseline on Apple silicon

The Swift 6.4.2 Debug build and 126 XCTest cases passed with zero compiler warnings. The Godot 4.8 stable headless extension passed 559 tests across 66 suites with no skips. The property list leak check verifies the custom callback and leaves no node in ObjectDB. Three bitfield tests exercise the 64-bit return slot with mouse buttons, keyboard modifiers and nested control layout flags.

Concurrent builds can delay signal delivery. Under load, `GodotMainActorTests.testSignalResumesLandInTheSameDrain` intermittently missed its frame when the executor logged its 5 ms timeout. The executor allows late arrivals to run later in the frame or on the next frame. Run this check separately from compilation and preserve timeout logs for investigation.

Several tests deliberately exercise invalid input and print engine errors. Verbose shutdown also reported 67 unclaimed StringNames, including the four additional class names exercised by the bitfield tests. Before supporting multiple engine lifetimes in one process, trace those references through teardown and verify repeated startup separately.

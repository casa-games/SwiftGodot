# Swift 6 with Godot 4.9-dev

This source fork starts at [SwiftGodot 4.8, commit 3a4b608](https://github.com/migueldeicaza/SwiftGodot/commit/3a4b608044504c86edf1e9d54441cbcd0f883d49). It retains the split SwiftGodot, SwiftGodotRuntime and GDExtension modules. The bundled extension API targets the [pinned 4.9-dev editor](Dependencies/godot.json) with single precision.

[The Cafecito Games Swift 6 migration](https://github.com/cafecito-games/SwiftGodot/commit/c12e61bd58b7f15bd462ad7966ddd7a3e85de788) informed generator serialization, Sendable option sets and the JSON coding key change. This fork extends the upstream executor and wrapper ownership rules for the current API. See [LICENSE](LICENSE) for the upstream license.

## Using the Godot 4.9-dev bindings

This branch follows [Miguel de Icaza’s interface plan](https://github.com/migueldeicaza/SwiftGodot/issues/810).
Rebuild the generator, extension and every source consumer together. The host
and extensions must share one copy of the runtime. The extension descriptors require
4.9. The [upgrade review](docs/review/evergreen-0315.md) describes what changed
since 4.8 and which checks to repeat. Keep the callback conventions introduced
during the earlier 4.8 migration.

- Construct a class with its normal initializer. Move custom arguments to a
  factory as in [Custom Types](Sources/SwiftGodot/SwiftGodot.docc/CustomTypes.md).
  The partial construction helper `InitContext.createObject` was removed.
- `classdb_construct_object3` returns an owned reference for a `RefCounted`.
  The wrapper adopts that reference. When Godot creates a registered Swift
  class, `CreateInstance3` must also transfer one reference to ClassDB. The
  constructor can safely create and release a temporary Variant. The runtime
  delivers post-initialization only after the Swift initializer returns and
  honors the engine’s request to defer it.
- `bindScriptInstance(ofType:to:)` now returns an optional. Check for nil
  when the type is unregistered, incompatible or conflicts with an existing
  script. Reattaching the same script returns the same wrapper. A replacement
  takes over a framework wrapper’s reference and invalidates the old wrapper.
- If you override the low-level virtual lookup SPI, add the `hash: UInt32`
  parameter and forward it to the superclass. A callback must match the
  method name and signature. A compatibility overload with different
  arguments must return nil. Ordinary Swift overrides are unchanged.
- Rebuild manual GDExtension consumers with `GDExtensionClassCreationInfo6`
  and the counted property-list cleanup callback. The registry owns callback
  data while a class remains registered. Optional Callable argument counts
  remain unspecified for variadic Swift closures.
- Custom hosts can drop the old `ExtensionInterface.initClass(type:)` hook.
  Each successful registration now owns its initialization state and method
  callbacks. Register manual methods after the class, in its owning library.
  Removing that class releases captured closures. Reloading the same Swift
  type registers its methods again without disturbing sibling classes.

See [two-engine verification](TESTING.md#verify-the-modern-runtime-against-two-engines)
for the release comparison. Re-run it whenever the generated API, native
interface, generator or lifetime rules change.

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
- The C interface and function table are installed by the host at startup. Drain active callers before shutting down or replacing them. Native method handles are valid only for the engine that supplied them.
- The runtime keeps synchronous locks for native callbacks, object ownership and deferred releases. Do not call a client closure while holding a registry lock. The explicit annotations at the C interface and the locked storage deserve individual review when updating upstream.

## Migration

The public callback pointers and temporary property-list cache fields on `Wrapped` were removed. Property callbacks retain allocated buffers through their corresponding free operations. `RawArguments` no longer conforms to `Sendable`. The SwiftUI host can still install its `ExtensionInterface` through `setExtensionInterface`.

## Ownership and ABI

The C interface is installed at startup. Keep all native calls inside its lifetime. A successful `object_get_class_name` lookup initializes **owned** storage. The runtime takes that value once and lets Swift release it. A pointer supplied by a virtual callback is **borrowed**. Copy the container before retaining it after the callback. Generated class names are computed to avoid retaining native names through engine shutdown.

The Debug deferred-release check has a native object handle after its Swift wrapper has gone away. It reuses the generated `RefCounted` method binding. The ptrcall writes an eight-byte integer even though the public count fits in an `Int32`. Keep that native return slot at `Int64`.

The default build targets one engine lifetime. `with_multi_process` changes handle caching. Loading and unloading an extension under a running engine does not establish that an embedded engine can be destroyed and recreated in the same process.

## Signals and frames

| Requirement | API and behavior |
| --- | --- |
| Finish before an engine-thread emitter returns | Use `try signal.connectImmediate { … }` on `GodotMainActor`. Retain the token and disconnect it. Worker emission into this listener traps. |
| Receive one payload, including from a worker | Use `try await signal.emitted`. Decoding happens with the caller's isolation. Worker scheduling can put the continuation several frames later. |
| Advance with the frame clock | Use `GodotFrames.next()`. The live queue never pauses to wait for arrivals. |

A scoped task executor resumes frame waits through Godot’s queue. It yields the preference before application code runs. The queue counts cancellations before dequeuing them and resumes them after unlocking.

During shutdown, the executor rejects new actor waits, cancels pending ones and allows up to 250 ms for outstanding continuations to arrive. Callers on other actors own their cancellation. See [concurrency](Sources/SwiftGodot/SwiftGodot.docc/Concurrency.md) and the [contention probe](Tests/SignalDelivery/README.md).

## API coverage

`EditorContextMenuPlugin._get_menu_options` is available as `_getMenuOptions(data: TypedDictionary<StringName, Variant?>)`. The [editor fixture](Tests/EditorBindings/Probe.swift) reads two empty selections and a selected project root after the native calls return.

The generator rejects unexpected argument types. Its explicit native-pointer exclusions are reviewed in [MethodGen.swift](Generator/Generator/MethodGen.swift). The independent coverage check compares class files, method binds, signature hashes, dispatch paths and proxies with the pinned JSON. The [upgrade review](docs/review/evergreen-0315.md) records the counts for this pin. The check covers class methods. It cannot certify every property type or native return convention.

## Verification on Apple silicon

Use `make verify` for the locked suite. For individual checks, use Swift 6.4.4 with the 4.9-dev editor from the [testing guide](TESTING.md). Run from this checkout with the default per-file output.

```sh
set -eu
export GODOT_BIN="$(python3.15 -IB ../GodotApple/scripts/editor.py path)"
swift build --product SwiftGodot
swift build --product SwiftGodotRuntime
swift test --no-parallel
swift run SwiftGodotTestRunner
bin=$(swift build --show-bin-path)
scripts/test-generator-coverage --generator "$bin/Generator" --plugin-outputs .build/plugins/outputs
scripts/test-editor-bindings --godot "$GODOT_BIN" --bin-path "$bin"
scripts/test-signal-delivery --godot "$GODOT_BIN" --bin-path "$bin" --output-dir .build/probes/signals --full
scripts/test-native-ownership --godot "$GODOT_BIN" --bin-path "$bin" --output-dir .build/probes/default-debug --full
```

Repeat the ownership check in Release and with the optional trait. Each full run launches 35 processes including 222 extension reload cycles. Inspect `results.json` and the per-process logs. Omit `--full` for a quick check.

```sh
set -eu
check_runtime() {
    label=$1
    shift
    swift build --product SwiftGodotRuntime "$@"
    bin=$(swift build --show-bin-path "$@")
    scripts/test-native-ownership --godot "$GODOT_BIN" --bin-path "$bin" --output-dir ".build/probes/$label" --full
}
check_runtime default-release -c release
check_runtime trait-debug -c debug --traits with_multi_process --scratch-path .build/trait
check_runtime trait-release -c release --traits with_multi_process --scratch-path .build/trait
```

Use [the shared-runtime fixtures](Tests/RuntimeLifecycle/README.md) for two extensions sharing one runtime and the deliberately retained default resource. Keep this diagnostic fixture separate from the zero-leak ownership gate. Some [headless engine tests](TESTING.md) intentionally emit errors for invalid inputs. Check the failure count and verbose shutdown output separately.

Run `make test-abi GODOT_BIN="$GODOT_BIN"` in GodotApple. In SwiftGodotKit run `./verify.sh` from `Examples/AppleHost` as described in its README. Keep the unsigned optimized iPhone build in this check. It exercises a Swift 6.4.4 optimizer path that the simulator Debug build misses.

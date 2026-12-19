# SwiftGodot 4.9 snapshot review · 0.31.6

The [engine pin](../../Dependencies/godot.json) moves from `a34b59005`
to `ffaa47f29`. The upstream parent is `1c20993ef`. The editor, generator
inputs and native libraries must follow the full runtime revision.
A branch name or the version string 4.9-dev cannot identify the API.

The editor export added two methods on AudioBusLayout. The generated
bindings expose `generateFromServerBusLayout()` and `setServerBusLayout()`.
There were no changed or removed named declarations across 1,069 classes.
The GDExtension C header and native interface digests are unchanged.
The import check found 88 required and seven optional bindings.

The Swift API digester compared both SwiftGodot and SwiftGodotRuntime
against a snapshot of `3c052f0` on the previous editor. It reported no
source breaks without exceptions. Keep the exception in the [4.8 to 4.9
review](evergreen-0315.md) confined to that earlier comparison.

To repeat the check, run `scripts/check-swift-api --save /tmp/before` on
the previous build, then build the current libraries and run
`scripts/check-swift-api --compare /tmp/before`. Use the same Swift
toolchain and build configuration for both. Run `scripts/check-engine-api
--godot /path/to/editor` to check the installed editor separately.

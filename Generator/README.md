# Binding generator

SwiftPM builds the Generator from source. CodeGeneratorPlugin reads the class names from `Sources/ExtensionApi/extension_api.json` and splits the generated files between SwiftGodotRuntime and SwiftGodot. The runtime's small class list remains explicit. Generated Swift files live under the SwiftPM scratch directory.

## Check the current editor

Select the editor in [TESTING.md](../TESTING.md). Run `scripts/check-engine-api --godot "$GODOT_BIN"` to check the complete exported API, C header, editor version and runtime imports. It checks the nine-character commit prefix reported by the editor. The [engine pin](../Dependencies/godot.json) records the full revision, full editor version and SHA-256 digests of all three exports. The sibling GodotApple editor receipt binds that full revision to a binary.

## Update the API

From the package root, preserve a baseline before switching the sibling's source pin. Use the same compiler, platform and Swift configuration for both builds.

```sh
make verify
scripts/check-swift-api --save .build/public-api-before
```

After updating the GodotApple source pin and building its complete editor, select that editor and its exact revision. Use an ordinary editor with deprecated APIs enabled for generation.

```sh
export GODOT_BIN="$(python3.15 -IB ../GodotApple/scripts/editor.py path)"
revision="$(python3 -c 'import json; print(json.load(open("../GodotApple/config/godot.json"))["revision"])')"
scripts/check-engine-api --godot "$GODOT_BIN" --revision "$revision" \
    --refresh --report .build/engine-api-changes.json
SWIFTGODOT_API_BASELINE="$PWD/.build/public-api-before" make verify
```

To preview drift without replacing the package files, omit `--refresh`. A different editor or export causes the check to exit nonzero. Review the JSON report and Git diff before accepting a refresh. The report lists named additions, removals and changed declarations, including ordered method arguments and signature hashes. Constructor and operator overloads stay with the owning built-in type. Header metadata, order and binary layouts participate in the full comparison. The report lists changed top-level sections separately.

The Swift baseline check runs Apple's Swift API digester on both compiled modules. It reports potential source incompatibilities and fails on diagnostics. It cannot establish binary compatibility or runtime behavior. To repeat that check alone, run `scripts/check-swift-api --compare .build/public-api-before`. Pass `--bin-path` to use another SwiftPM products directory.

When a change is intentional, review its effect on consumers. Record the exact diagnostics for both modules and pass that file with `--reviewed` or `SWIFTGODOT_API_REVIEW` alongside `SWIFTGODOT_API_BASELINE`. Both unexpected and stale entries fail. See [the 4.9 upgrade](../docs/review/evergreen-0315.md) for an example.

`scripts/test-generator-coverage` checks method bind signatures, calls, virtual dispatch hashes and proxies against the pinned JSON. Pass `--plugin-outputs .build/plugins/outputs` to check both SwiftPM targets too. Review native pointer exclusions in `MethodGen.swift` separately. Rebuild every source consumer and rerun the matching host tests before using a new pin.

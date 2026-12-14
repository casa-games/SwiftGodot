# Binding generator

Build the generator from the root Swift package with `swift build --product Generator --force-resolved-versions`. The CodeGeneratorPlugin invokes it for both SwiftGodotRuntime and SwiftGodot. It reads the pinned Godot API from `Sources/ExtensionApi/extension_api.json`.

Use `scripts/check-engine-api` to compare the API with the matching editor and `scripts/test-generator-coverage` to verify the generated dispatch.

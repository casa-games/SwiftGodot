# Binding generator

Build the generator from the root Swift package with `swift build --product Generator --force-resolved-versions`. The CodeGeneratorPlugin invokes it for both SwiftGodotRuntime and SwiftGodot. It reads the pinned Godot API from `Sources/ExtensionApi/extension_api.json`.

Use `scripts/check-engine-api` to compare the API and native imports with the matching editor.
`scripts/test-generator-coverage` checks each supported virtual method against the pinned
JSON, including the signature hash guard and the proxy it calls. Pass
`--plugin-outputs .build/plugins/outputs` to check both SwiftPM targets too.

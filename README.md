## Casa Games · Swift 6 for Godot 4.9-dev

This source fork of [SwiftGodot](https://github.com/migueldeicaza/SwiftGodot)
targets the [pinned Godot 4.9-dev editor](Dependencies/godot.json) on Apple silicon. For a SwiftUI app on iPhone, start with
[SwiftGodotKit v0.4.0](https://github.com/casa-games/SwiftGodotKit/tree/v0.4.0#start-here).
Use that tag on all three Apple packages. The Kit’s `make engine-source`
recovers the exact Godot revision used to generate these bindings. For bindings,
actor isolation, API changes and verification, see [Swift 6 integration](SWIFT6.md).

<div align="center">
  <h1>SwiftGodot</h1>
  <img src="Resources/SwiftGodotLogo.svg" width="200">
</div>
<br>

[Swift Package Manager](Package.swift) · macOS 27.3+ · iOS 27.3 · [MIT license](LICENSE)

SwiftGodot provides Swift language bindings for the Godot 4.9-dev game
engine using the [GDExtension](https://docs.godotengine.org/en/stable/tutorials/scripting/gdextension/what_is_gdextension.html) system.

SwiftGodot can be used to either build an extension that can be added
to an existing Godot project, where your code is providing services
to the game engine, or it can be used as an API with SwiftGodotKit
which embeds Godot as an application that is driven directly from
Swift.

## Upstream tutorials and community examples

These resources describe the wider SwiftGodot project. Their installation steps and API versions can differ from this fork.

* [Meet Swift Godot](https://migueldeicaza.github.io/SwiftGodotDocs/documentation/swiftgodot)
* [SwiftGodot API Documentation](https://migueldeicaza.github.io/SwiftGodotDocs/documentation/swiftgodot/)
* [Differences to GDScript](https://migueldeicaza.github.io/SwiftGodotDocs/documentation/swiftgodot/differences)
* [Tutorials and walkthroughs](https://migueldeicaza.github.io/SwiftGodotDocs/tutorials/swiftgodot-tutorials/)
* SwiftGodot port of [KenneyNL's StarterKit 3D Platformer](https://github.com/lorenalexm/Starter-Kit-3D-Platformer-Swift)
* WIP: SwiftGodot port of C# Udemy tutorial: [GridBasedPuzzleGameTutorial](https://gitlab.com/dracks/gridbasedpuzzlegametutorial)
* [SwiftGodot template project](https://github.com/elijah-semyonov/SwiftGodotTemplate) with a Editor plugin allowing recompiling with a single button tap
* [Template to create your own bridge iOS/MacOS APIs to Godot](https://github.com/migueldeicaza/SwiftGodotAppleTemplate)
* [Godot Apple Plugins](https://github.com/migueldeicaza/GodotApplePlugins) is a good example of wrapping iOS/MacOS APIs for use in Godot.

Of interest to the community:
* Running Godot in VisionPro using [GodotVision](https://github.com/kevinw/GodotVision)
* Example Godot on Vision [GodotVisionExample](https://github.com/kevinw/GodotVisionExample)

Driving Godot from Swift has the advantage that on MacOS you can
debug your code from Xcode as well as the Godot code.

https://user-images.githubusercontent.com/36863/232163186-dc7c0290-71db-49f2-b812-c775c55b8b77.mov

# Why SwiftGodot?

* No game stutters caused by GC, unlike C#.

* Learn more: [Swift Godot: Fixing the Multi-million dollar
  mistake](https://www.youtube.com/watch?v=tzt36EGKEZo)

* Easy to surface Swift APIs to Godot, for example [GodotApplePlugins](https://github.com/migueldeicaza/GodotApplePlugins)

# Tiny and Large

When compiled, you can choose to use and reference a minimal SwiftGodot that
only contains support for the core variant types, Object, ClassDB and RefCounted
in the target `SwiftGodotRuntime`, or you can choose to use the traditional
`SwiftGodot` target that contains the entire Godot API and is a superset of `SwiftGodotRuntime`.

[Learn More about the
rationale](https://github.com/migueldeicaza/SwiftGodot/discussions/741). 

# Supported platforms

The maintained development host is an Apple silicon Mac running macOS 27.3 or later with Xcode 27.3 and Apple Swift 6.4.4. Use the local SwiftGodot product for iOS 27.3. The package builds its generator, macros, bindings and runtime from source.

Build the matching editor once with `make -C ../GodotApple editor`. Run `make verify` to check the exported API, generated bindings and runtime. Run `make build-docs` for the separate DocC dependency graph. See the [testing guide](TESTING.md) and [generator update procedure](Generator/README.md).

## Moving exported properties from older bindings

This branch evaluates [SwiftGodot #827](https://github.com/migueldeicaza/SwiftGodot/pull/827). An exported property such as `auditLabel` still uses `audit_label` in Godot. Its generated methods now use `swift_get_audit_label` and `swift_set_audit_label` to avoid collisions with inherited methods. Prefer property access. Check any scripts, animation tracks and stored callables that invoke the old methods directly. If you control the name and it does not collide, use `@Export(accessors: .godot)` for the old spelling or `.named(getter:setter:)` for an explicit pair.

# Driving Godot from Swift

Use the sibling SwiftGodotKit package and the engine built by GodotApple. The Signal example under SwiftGodotKit/Examples/AppleHost shows how a SwiftUI button calls a Godot method and receives a signal.

# Creating an Extension

Creating an extension that can be used in Godot requires a few 
components:

* Your Swift code: this is where you bring the magic
* A `.gdextension` file that describes where to find the requires
  Swift library assets
* Some Swift registration code and bootstrap code
* Importing your extension into your project

## Your Swift Code

Your Swift code will be compiled into a shared library that Godot
will call.   To get started, the simplest thing to do is to 
create a Swift Library Package that references the Swift Godot 
package, like this:

```swift
// swift-tools-version: 6.4.4
import PackageDescription

let package = Package(
    name: "MyFirstGame",
    platforms: [.macOS("27.3"), .iOS("27.3")],
    products: [
        .library(name: "MyFirstGame", type: .dynamic, targets: ["MyFirstGame"]),
    ],
    dependencies: [
        .package(path: "../SwiftGodot")
    ],
    targets: [
        .target(
            name: "MyFirstGame",
            dependencies: ["SwiftGodot"])]
)
```

The next step is to create your source file with the magic on it,
here we declare a spinning cube:

```swift
import SwiftGodot

@Godot(.tool)
class SpinningCube: Node3D {
    public override func _ready () {
        let meshRender = MeshInstance3D()
        meshRender.mesh = BoxMesh()
        addChild(node: meshRender)
    }

    public override func _process(delta: Double) {
        rotateY(angle: delta)
    }
}
```

Additionally, you need to write some glue code for your 
project to be loadable by Godot, you can do it like this:

```swift
/// We register our new type when we are told that the scene is being loaded
func setupScene (level: ExtensionInitializationLevel) {
    if level == .scene {
        register(type: SpinningCube.self)
    }
}

// Export our entry point to Godot:
@_cdecl("swift_entry_point")
public func swift_entry_point(
    interfacePtr: OpaquePointer?,
    libraryPtr: OpaquePointer?,
    extensionPtr: OpaquePointer?) -> UInt8
{
    print ("SwiftGodot Extension loaded")
    guard let interfacePtr, let libraryPtr, let extensionPtr else {
        print ("Error: some parameters were not provided")
        return 0
    }
    initializeSwiftModule(interfacePtr, libraryPtr, extensionPtr, initHook: setupScene, deInitHook: { x in })
    return 1
}
```

Alternatively, you can use the `#initSwiftExtension` macro:

```swift
import SwiftGodot

#initSwiftExtension(cdecl: "swift_entry_point", types: [SpinningCube.self])
```

Also, you can use `EntryPointGeneratorPlugin` that will scan the target source files and generate an entry point called `swift_entry_point` with `types` array mentioning all classes with `@Godot` macro attached. All you need is to add `plugins` entry in your `Package.swift` as below: 

```swift
let package = Package(
    name: "MyFirstGame",
    platforms: [.macOS("27.3"), .iOS("27.3")],
    products: [
        .library(name: "MyFirstGame", type: .dynamic, targets: ["MyFirstGame"]),
    ],
    dependencies: [
        .package(path: "../SwiftGodot")
    ],
    targets: [
        .target(
            name: "MyFirstGame",
            dependencies: ["SwiftGodot"],
            // this plugin will generate a source file visible to compiler with '#initSwiftExtension(cdecl: "swift_entry_point", types: [SpinningCube.self])'
            plugins: [
                .plugin(name: "EntryPointGeneratorPlugin", package: "SwiftGodot")
            ]
        )
    ],
)
```           

## Bundling a macOS extension

Create `MyFirstGame.gdextension` in the Godot project. The entry symbol
must match the name you registered in Swift. This example uses the same
library names for both configurations.

```ini
[configuration]
entry_symbol = "swift_entry_point"
compatibility_minimum = "4.9"

[libraries]
macos = "res://bin/libMyFirstGame.dylib"

[dependencies]
macos = {"res://bin/libSwiftGodot.dylib": "", "res://bin/libSwiftGodotRuntime.dylib": ""}
```

Build the Swift package and copy the three libraries from the same build
configuration into the Godot project's `bin/` directory. Open the project
in the pinned Godot 4.9-dev editor. The [test extension](Tests/SwiftGodotTestProject/SwiftTests.gdextension)
shows how to declare separate debug and release entries.

## Using your Extension

Once you create your extension and have loaded it into
Godot, you can reference it from your code by using the
"Add Child Node" command in Godot (Command-A on MacOS)
and then finding it in the hierarchy.

In our example above, it would appear under Node3D, as it
is a Node3D subclass.

## Community

Join the community on [Discord](https://discord.gg/bHAsTYaCZM)

The old community is still around, but it clears the history in [Slack](https://join.slack.com/t/swiftongodot/shared_invite/zt-2aqygohvb-stSRGEAN~c3awuMwtaqCAA).

## Contributing

Have a bug fix or feature request you'd like to see added? Consider contributing! Join our [community](#community) to get started.

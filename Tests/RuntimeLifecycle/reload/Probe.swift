import SwiftGodot

// Only count wrappers observed through the callable. At deinit the native
// handle may already be invalid, so never ask Godot to look up the ID then.
@Godot
final class LiveNode: Node {
    private var observedID: Int64?

    @Callable
    func identity() -> Int64 {
        let id = Int64(bitPattern: UInt64(getInstanceId()))
        observedID = id
        return id
    }

    deinit {
        if let observedID { print("LIVE_NODE_DEINIT \(observedID)") }
    }
}

@Godot
final class LiveResource: Resource {
    private var observedID: Int64?

    @Callable
    func identity() -> Int64 {
        let id = Int64(bitPattern: UInt64(getInstanceId()))
        observedID = id
        return id
    }

    deinit {
        if let observedID { print("LIVE_RESOURCE_DEINIT \(observedID)") }
    }
}

#initSwiftExtension(cdecl: "live_probe_entry_point", types: [LiveNode.self, LiveResource.self])

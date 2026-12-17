@tool
extends EditorPlugin

const EXT = "res://bin/Live.gdextension"

func _enter_tree() -> void:
    run.call_deferred()

func fail(reason: String) -> void:
    push_error("LIVE_RELOAD_FAILURE " + reason)
    get_tree().quit(1)

func run() -> void:
    if not GDExtensionManager.is_extension_loaded(EXT):
        if GDExtensionManager.load_extension(EXT) != GDExtensionManager.LOAD_STATUS_OK:
            return fail("load")
    var node = ClassDB.instantiate("LiveNode")
    var resource = ClassDB.instantiate("LiveResource")
    var nid = node.get_instance_id()
    var rid = resource.get_instance_id()
    print("LIVE_IDS ", nid, " ", rid)

    for generation in range(6):
        if generation > 0:
            if GDExtensionManager.reload_extension(EXT) != GDExtensionManager.LOAD_STATUS_OK:
                return fail("reload %d" % generation)
            await get_tree().process_frame
        if node.call("identity") != nid or resource.call("identity") != rid:
            return fail("identity at generation %d" % generation)
        var refs = resource.get_reference_count()
        if refs != 2:
            return fail("resource references %d at generation %d" % [refs, generation])
        print("LIVE_CHECK ", generation)

    node.free()
    resource = null
    for i in range(10):
        await get_tree().process_frame
    if is_instance_id_valid(nid) or is_instance_id_valid(rid):
        return fail("native instances still alive")
    if GDExtensionManager.unload_extension(EXT) != GDExtensionManager.LOAD_STATUS_OK:
        return fail("unload")
    if GDExtensionManager.is_extension_loaded(EXT):
        return fail("extension still loaded")
    if ClassDB.class_exists("LiveNode") or ClassDB.class_exists("LiveResource"):
        return fail("classes still registered")
    print("LIVE_OBJECTS_RELEASED")
    get_tree().quit()

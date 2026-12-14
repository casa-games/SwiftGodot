extends Node
const LIB = "res://Probe.gdextension"
func _ready() -> void:
    var count = int(OS.get_environment("CYCLES"))
    for i in range(count):
        var status = GDExtensionManager.load_extension(LIB)
        if status != GDExtensionManager.LOAD_STATUS_OK:
            print("LOAD_FAILED ", i, " ", status)
            get_tree().quit(2)
            return
        await get_tree().process_frame
        await get_tree().process_frame
        status = GDExtensionManager.unload_extension(LIB)
        if status != GDExtensionManager.LOAD_STATUS_OK:
            print("UNLOAD_FAILED ", i, " ", status)
            get_tree().quit(3)
            return
        await get_tree().process_frame
    print("LIFECYCLE_OK ", count)
    get_tree().quit()

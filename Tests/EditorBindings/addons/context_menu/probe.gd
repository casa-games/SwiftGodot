@tool
extends EditorPlugin

var menu = ClassDB.instantiate("SwiftContextMenuProbe")

func _enter_tree() -> void:
    add_context_menu_plugin(EditorContextMenuPlugin.CONTEXT_SLOT_FILESYSTEM, menu)
    _run.call_deferred()

func _exit_tree() -> void:
    remove_context_menu_plugin(menu)
    menu = null

func _dismiss(dock: Control) -> void:
    for popup in dock.find_children("*", "PopupMenu", true, false):
        if popup.visible:
            popup.hide()
    await get_tree().process_frame

func _run() -> void:
    for i in 8:
        await get_tree().process_frame
    var dock := EditorInterface.get_file_system_dock()
    # Drive the editor's own menu builder, never invoke the Swift override directly.
    for tree in dock.find_children("*", "Tree", true, false):
        for connection in tree.get_signal_connection_list(&"empty_clicked"):
            if connection.callable.get_object() != dock:
                continue
            for i in 2:
                tree.emit_signal("empty_clicked", Vector2(10, 10), MOUSE_BUTTON_RIGHT)
                await _dismiss(dock)
            for item in tree.get_root().get_children():
                if item.get_metadata(0) == "res://":
                    tree.deselect_all()
                    item.select(0)
                    tree.emit_signal("item_mouse_selected", Vector2(10, 10), MOUSE_BUTTON_RIGHT)
                    await _dismiss(dock)
                    if menu.validate():
                        print("SWIFT_EDITOR_CALLBACKS_OK")
                    return

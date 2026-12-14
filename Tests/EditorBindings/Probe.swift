import SwiftGodot

@Godot(.tool)
class SwiftContextMenuProbe: EditorContextMenuPlugin {
    private var payloads: [TypedDictionary<StringName, Variant?>] = []

    override func _getMenuOptions(data: TypedDictionary<StringName, Variant?>) {
        // Intentionally keep the dictionaries after native callback storage expires.
        payloads.append(data)
    }

    @Callable
    func validate() -> Bool {
        guard payloads.count == 3 else { return false }
        let key = StringName("selected_files")
        for (index, payload) in payloads.enumerated() {
            guard let value = payload[key], let files = PackedStringArray(value) else { return false }
            if index < 2 {
                guard files.size() == 0 else { return false }
            } else {
                guard files.size() == 1, files[0] == "res://" else { return false }
            }
        }
        return true
    }
}

#initSwiftExtension(cdecl: "swift_probe", editorTypes: [SwiftContextMenuProbe.self])

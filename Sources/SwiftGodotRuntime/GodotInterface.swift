//
//  File 2.swift
//  
//
//  Created by Miguel de Icaza on 3/25/23.
//

func gprintError (_ description: String, message: String? = nil, function: String, file: String, line: Int32, editorNotify: Bool) {
    if let message {
        gi.print_error_with_message (description, message, function, file, line, editorNotify ? 1 : 0)
    } else {
        gi.print_error (description, function, file, line, editorNotify ? 1 : 0)
    }
}

func gprintWarning (_ description: String, message: String? = nil, function: String, file: String, line: Int32, editorNotify: Bool) {
    if let message {
        gi.print_warning_with_message (description, message, function, file, line, editorNotify ? 1 : 0)
    } else {
        gi.print_warning (description, function, file, line, editorNotify ? 1 : 0)
    }
}

func gprintScriptError (_ description: String, message: String? = nil, function: String, file: String, line: Int32, editorNotify: Bool) {
    if let message {
        gi.print_script_error_with_message (description, message, function, file, line, editorNotify ? 1 : 0)
    } else {
        gi.print_script_error (description, function, file, line, editorNotify ? 1 : 0)
    }
}

func gGetNativeStructSize (name: String) -> UInt64 {
    return gi.get_native_struct_size (name)
}

/// Adds the type described by `name` as an Editor plugin.
///
/// You typically invoke this method from the `setupScene` method when initializing
/// the `.editor` level.   The type specified must subclass `EditorPlugin` and
/// should have been declared with `@Godot(.tool)`.
public func editorAddPlugin(name: StringName) {
    withUnsafeMutablePointer(to: &name.content) { namePtr in
        gi.editor_add_plugin(namePtr)
    }
}

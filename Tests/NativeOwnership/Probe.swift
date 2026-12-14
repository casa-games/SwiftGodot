import SwiftGodotRuntime
import Foundation

@inline(never)
func iteration(_ action: String) -> Int {
    switch action {
    case "direct":
        let obj = RefCounted()
        return obj.getReferenceCount() == 1 ? 1 : 0
    case "adopt":
        let obj = RefCounted()
        return String(obj.godotClassName) == "RefCounted" ? 1 : 0
    case "read":
        return String(RefCounted.godotClassName) == "RefCounted" ? 1 : 0
    case "free":
        let obj = SwiftGodotRuntime.Object()
        obj.free()
        return obj.isValid ? 0 : 1
    case "variant":
        guard let v = ClassDB.instantiate(class: "Resource") else { return 0 }
        return v.gtype == .object ? 1 : 0
    case "wrap":
        guard let v = ClassDB.instantiate(class: "Resource"), let obj: Resource = v.asObject() else { return 0 }
        return obj.isValid ? 1 : 0
    default:
        return 0
    }
}

func runProbe(_ level: ExtensionInitializationLevel) {
    guard level == .scene else { return }
    let env = ProcessInfo.processInfo.environment
    let action = env["ACTION"] ?? "none"
    let n = Int(env["COUNT"] ?? "0")!
    var checks = 0
    if action == "same" {
        let obj = RefCounted()
        for _ in 0..<n {
            if String(obj.godotClassName) == "RefCounted" { checks += 1 }
        }
    } else {
        for i in 0..<n {
            checks += iteration(action)
            if i % 128 == 127 { releasePendingObjects() }
        }
    }
    releasePendingObjects()
    print("PROBE \(action) \(n) \(checks)")
}

@_cdecl("swift_probe")
public func swift_probe(_ i: OpaquePointer?, _ l: OpaquePointer?, _ e: OpaquePointer?) -> UInt8 {
    guard let i, let l, let e else { return 0 }
    initializeSwiftModule(i, l, e, initHook: runProbe, deInitHook: { _ in })
    return 1
}

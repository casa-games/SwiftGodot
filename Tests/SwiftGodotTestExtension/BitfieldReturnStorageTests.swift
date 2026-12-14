import SwiftGodot

/// Exercise Godot's 64-bit ptrcall return slot for both global and nested option sets.
@SwiftGodotTestSuite
final class BitfieldReturnStorageTests {
    public func testMouseButtonMaskPreservesMultipleButtonsAndClears() {
        let event = InputEventMouseMotion()
        event.buttonMask = [.left, .mbXbutton2]
        assertEqual(event.buttonMask, [.left, .mbXbutton2])

        event.buttonMask = []
        assertEqual(event.buttonMask.rawValue, 0)
    }

    public func testModifierMaskIncludesHighBitsFromEngine() {
        let event = InputEventMouseMotion()
        event.shiftPressed = true
        event.ctrlPressed = true
        assertEqual(event.getModifiersMask(), [.maskShift, .maskCtrl])

        event.shiftPressed = false
        assertEqual(event.getModifiersMask(), .maskCtrl)
    }

    public func testNestedSizeFlagsRoundTripIndependently() {
        let control = Control()
        defer { control.queueFree() }
        control.sizeFlagsHorizontal = [.expand, .shrinkCenter]
        control.sizeFlagsVertical = .fill
        assertEqual(control.sizeFlagsHorizontal, [.expand, .shrinkCenter])
        assertEqual(control.sizeFlagsVertical, .fill)
    }
}

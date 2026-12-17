import SwiftGodot
@_spi(SwiftGodotRuntimePrivate) import SwiftGodotRuntime

/// Exercises the construction and ownership cases from SwiftGodot #810.
@Godot
final class ConstructionResource: Resource {
    var countsDuringInit: [Int32] = []
    var notifications = 0
    var linkedAfterInit = false

    required init(_ context: InitContext) {
        super.init(context)
        countsDuringInit.append(getReferenceCount())
        // Giving Godot a temporary reference and dropping it must leave the
        // constructor's initial reference intact, even during callback creation.
        withExtendedLifetime(Variant(self)) {
            countsDuringInit.append(getReferenceCount())
        }
        countsDuringInit.append(getReferenceCount())
    }

    override func _notification(code: Int, reversed: Bool) {
        guard code == Object.notificationPostinitialize else { return }
        notifications += 1
        let id = Int64(bitPattern: UInt64(getInstanceId()))
        linkedAfterInit = countsDuringInit.count == 3 && GD.instanceFromId(instanceId: id) === self
    }
}

@Godot
final class ConstructionObject: Object {
    var notifications = 0

    override func _notification(code: Int, reversed: Bool) {
        if code == Object.notificationPostinitialize { notifications += 1 }
    }
}

@SwiftGodotTestSuite
final class ConstructionTests {
    /// The factory returns only the Swift wrapper. All native callers have
    /// relinquished their references by the time we inspect the result.
    private func checkConstruction(_ make: () -> ConstructionResource?) {
        let id: Int64
        weak var wrapper: ConstructionResource?
        do {
            guard let resource = make() else {
                fail("Expected a ConstructionResource")
                return
            }
            wrapper = resource
            id = Int64(bitPattern: UInt64(resource.getInstanceId()))
            assertEqual(resource.countsDuringInit, [1, 2, 1], "Unexpected reference count during init")
            assertEqual(resource.notifications, 1, "Expected exactly one postinitialize notification")
            assertTrue(resource.linkedAfterInit, "Postinitialize must see the fully initialized wrapper")
            assertEqual(resource.getReferenceCount(), 1, "Only Swift's native reference should remain")
        }
        releasePendingObjects()
        assertNil(wrapper, "A stale strong binding kept the wrapper alive")
        assertFalse(GD.isInstanceIdValid(id: id), "Construction leaked a native reference")
    }

    public func testSwiftConstruction() {
        checkConstruction { ConstructionResource() }
    }

    public func testGDScriptConstruction() {
        let script = GDScript()
        script.sourceCode = """
        extends RefCounted
        func make():
            return ClassDB.instantiate("ConstructionResource")
        """
        guard script.reload() == .ok else {
            fail("Could not load the constructor script")
            return
        }
        let caller = RefCounted()
        caller.setScript(script.toVariant())
        checkConstruction {
            guard let variant = caller.call(method: "make"),
                  let resource = variant.asObject(ConstructionResource.self) else { return nil }
            withExtendedLifetime(variant) {
                assertEqual(resource.getReferenceCount(), 2, "Swift and the returned Variant each own one reference")
                assertTrue(variant.asObject(Resource.self) === resource)
            }
            return resource
        }
    }

    public func testPlainObjectCreationAndExplicitFree() {
        guard let created = ClassDB.instantiate(class: "ConstructionObject")?.asObject(ConstructionObject.self) else {
            fail("Expected a Godot-created ConstructionObject")
            return
        }
        for object in [created, ConstructionObject()] {
            assertEqual(object.notifications, 1)
            let id = Int64(bitPattern: UInt64(object.getInstanceId()))
            assertTrue(GD.instanceFromId(instanceId: id) === object)
            object.free()
            assertFalse(object.isValid)
            assertFalse(GD.isInstanceIdValid(id: id))
        }
    }

    public func testScriptReplacementTransfersTheExistingReference() {
        let original = Resource()
        guard let handle = original.handle else { return fail("Missing native resource") }
        let id = Int64(bitPattern: UInt64(original.getInstanceId()))
        do {
            guard let replacement = bindScriptInstance(ofType: ConstructionResource.self, to: handle) as? Resource
            else { return fail("Expected a replacement resource") }
            assertFalse(original.isValid)
            assertNotNil(gi.object_get_instance_binding(handle, extensionInterface.getLibrary(), nil))
            assertTrue(GD.instanceFromId(instanceId: id) === replacement)
            assertTrue(bindScriptInstance(ofType: ConstructionResource.self, to: handle) === replacement)
            assertNil(bindScriptInstance(ofType: ConstructionObject.self, to: handle))
            assertEqual(replacement.getReferenceCount(), 1)
            withExtendedLifetime(Variant(replacement)) {
                assertEqual(replacement.getReferenceCount(), 2)
            }
            assertEqual(replacement.getReferenceCount(), 1)
        }
        releasePendingObjects()
        assertFalse(GD.isInstanceIdValid(id: id))
    }

    public func testScriptOnBorrowedResourceTakesItsOwnReference() {
        var name = FastStringName("Resource")
        guard let handle = gi.classdb_construct_object3(&name.content),
              let resource = bindScriptInstance(ofType: ConstructionResource.self, to: handle) as? Resource
        else { return fail("Missing bound resource") }
        let id = Int64(bitPattern: UInt64(resource.getInstanceId()))
        resource.notification(what: Int32(Object.notificationPostinitialize))
        assertEqual(resource.getReferenceCount(), 2)
        assertFalse(resource.unreference(), "Dropping the native owner's reference destroyed the object")
        assertEqual(resource.getReferenceCount(), 1)
        assertTrue(GD.instanceFromId(instanceId: id) === resource)
    }

    public func testCallerMayDeferPostinitialize() {
        checkConstruction {
            // Unlike ClassDB.instantiate, this API asks the callback to leave
            // postinitialization to its caller and returns one owned reference.
            var name = FastStringName("ConstructionResource")
            guard let handle = gi.classdb_construct_object3(&name.content),
                  let resource: ConstructionResource = getOrInitSwiftObject(
                      nativeHandle: handle, ownership: .godotApiReturn
                  ) else { return nil }
            assertEqual(resource.notifications, 0, "The callback must respect p_notify_postinitialize")
            resource.notification(what: Int32(Object.notificationPostinitialize))
            return resource
        }
    }
}

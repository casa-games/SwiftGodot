//
//  Wrapped.swift
//
//  Created by Miguel de Icaza on 3/28/23.
//
// This is the base class for all types that Godot calls "Classes", as
// opposed to their "Built-ins".   The built-ins are a mix of structs and
// classes that have all of their payload inlined - and just differ on
// their moving semantics.
//
// The generated Godot classes can be subclassed by the user, and their
// state is preserved if the object is passed to Godot, and later it is
// resurfaced to the Swift universe.
//
// We ensure that all Godot objects that are surfaced to Swift retain their
// identity.  So we keep a table of every surfaced Godot object into Swift.
//
#if canImport(AppKit) || canImport(UIKit)
import Foundation
#endif
import Foundation
import GDExtension

func pd (_ str: String) {
    #if false
    print("anothr")
    print ("SwiftGodot: \(str)")
    #endif
}
#if DEBUG_INSTANCES
var xmap: [UnsafeRawPointer: String] = [:]
#endif

/// Describes the role of a Swift wrapper.
///
/// This enum is about construction context, not pointer ownership.
/// It answers where the initialization request came from.
///
/// Use this to decide wrapper/binding setup behavior for a new instance.
/// Do not use it to infer whether the surfaced object pointer is borrowed,
/// comes from an owned `Ref<>`, or already carries a return-slot lifetime.
/// That is handled separately by ``ReturnedObjectOwnership``.
enum InitOrigin {
    /// Directly from Swift
    /// For example: `let object = Object()`
    ///
    /// Swift constructs the native object first and then wraps it.
    case swift
    
    /// The object surfaced from Godot and Swift is wrapping an existing native instance.
    ///
    /// This includes paths such as:
    /// - unwrapping a ``Variant``
    /// - receiving a method return value
    /// - adopting another engine-originated object pointer
    ///
    /// This case does not imply a single ownership policy; surfaced objects may
    /// still be borrowed, come from an owned `Ref<>`, or arrive through a normal
    /// Godot API return slot.
    case godot

    /// Constructed by Godot (from GDScript) in `createFunc`
    ///
    /// Godot is creating one of our registered Swift user types and calls back
    /// into Swift to materialize the wrapper and user instance.
    case gdscript

    /// The detached wrapper's native reference moved to this script instance.
    case transferred

    /// The editor cleared the old binding without transferring a new reference.
    case recreated

    /// Swift is adopting a raw pointer to an object that this runtime did not create,
    /// through `init(nativeHandle:)`.
    ///
    /// A raw handle keeps its original initRef() contract. New objects created
    /// with classdb_construct_object3 already carry the first reference.
    case adoptedHandle
}

extension InitOrigin {
    /// Whether this runtime installs the extension instance and may claim it with
    /// `object_set_instance_binding`.
    ///
    /// Godot reserves that call for the extension that creates the object: it writes the
    /// creating extension's slot and refuses a second live write.  A runtime that merely wraps
    /// somebody else's object records its wrapper with `object_get_instance_binding` instead,
    /// which keys by extension token and appends, so several runtimes can wrap one object.
    ///
    /// This matters as soon as two GDExtensions built against SwiftGodot are live in one
    /// process, and to the host application in an embedded build, which is a runtime like any
    /// other as far as bindings are concerned.
    var constructedHere: Bool {
        switch self {
        case .swift, .gdscript, .recreated:
            return true
        case .godot, .adoptedHandle, .transferred:
            return false
        }
    }
}

/// Opaque pointer representing Godot `Object *`
public typealias GodotNativeObjectPointer = UnsafeMutableRawPointer

/// Just pass it to `super.init`.
public struct InitContext {
    let handle: GodotNativeObjectPointer
    let origin: InitOrigin
}

///
/// The base class for all class bindings in Godot, you should not have
/// to instantiate or subclass this class directly - there are better options
/// in the hierarchy.
///
/// Wrapped implements Equatable based on an identity based on the
/// pointer to the Godot native object and also implements the Identifiable
/// protocol using this pointer.
///
/// Wrapped manages the lifecycle of these objects, and in the event that an
/// object in the Godot world has been disposed, the handle in the Wrapped
/// object will be cleared - you can detect this condition by calling `isValid`
/// on the object.
///
/// # State Management
///
/// Wrapped manages the lifecycle of these objects, and in the event that an
/// object in the Godot world has been disposed, the handle in the Wrapped
/// object will be cleared - you can detect this condition by calling `isValid`
/// on the object.
///
/// Wrapped subclasses come in two forms: straight bindings to the Godot
/// API which are used to expose capabilities to developers.   These objects, referred
/// to as Framework types do not have any additional state associated in
/// Swift.
///
/// When user subclass Wrapped, they might have state associated with them,
/// so those objects are preserved and are not thrown away until they are
/// explicitly relinquished by both Godot and any references you might hold to
/// them.   These are known as User types.   Objects can be subclassed either
/// to attach additional runtime information, or to override methods (we follow
/// the Godot conventions and the methods are prefixed with an underscore).
///
/// # LifeCycle
///
/// Some special handling is done for different objects in the Godot hierarchy.
/// The way we now handle the lifecycle of Godot objects in Swift is the following:
/// If an object is not a RefCounted, we keep a strong reference to it, so that only
/// a call to the appropriate free method can delete the object.
///
/// If an object is a RefCounted, we keep track of the reference()/unreference() calls
/// to it, and we keep a weak reference to it if there are no references to it in Godot,
/// otherwise we keep a strong reference to it. This guarantees that the object can
/// still be deleted when no reference to it exists anymore, while making sure that
/// subtyped objects keep their state on the Swift side throughout the Godot object's
/// lifetime. As the Swift wrapper also increases the reference count of the
/// RefCounted, this means that once a RefCounted is passed to the Swift side, that
/// Godot object will always be destroyed by the Swift wrapper eventually.
///
/// When a user-subclass `Resource` wrapper dies, its native reference is released on
/// the deferred queue, and the resource leaves `ResourceCache` immediately in `deinit`.
/// A load of the same path before the flush therefore parses the file again rather than
/// reusing a native object whose Swift state is gone.
///
/// # Type Registration
///
/// Any subclass ends up calling the Wrapped(StringName) constructor which
/// provides the name of the most-derived framework type, and this constructor
/// determines whether this is a Framework type or a user type.
///
/// To register User types with the framework make sure you call the
/// `register<T: Object> (type: T.Type)` method like this:
///
/// `register (type: MySpinningCube.self)`
///
/// If you do not call this method, many of the overloads that Godot would
/// call you back on will not be invoked.
open class Wrapped: Equatable, Identifiable, Hashable {
    /// Points to the underlying object
    public var handle: GodotNativeObjectPointer?

    private let instanceId: GDObjectInstanceID
    private let domainId: UInt8
    
    weak var wrapper: WrappedReference?
    
    #if !SWIFTGODOT_WITH_MULTI_PROCESS
    // Accessed only inside freeLock. Snapshot before calling into the engine.
    fileprivate nonisolated(unsafe) static var deferred: Callable?
    #endif

    // Every outstanding request owns a stable native allocation. Its Godot
    // string storage remains alive until the matching C free callback.
    fileprivate var propertyLists: [UnsafePointer<GDExtensionPropertyInfo>: NativePropertyList] = [:]

    /// Conformance to Identifiable by using the native handle to the object
    public var id: Int { Int (bitPattern: handle) }
    
    public static func == (lhs: Wrapped, rhs: Wrapped) -> Bool {
        return lhs.handle == rhs.handle
    }
    
    public func hash(into hasher: inout Hasher) {
        hasher.combine(handle)
    }
    
    /// This method returns the list of StringNames for methods that the class overwrites, and
    /// is necessary to ensure that Godot knows which methods have been overwritten, and which
    /// ones Godot will provide a default behavior for.
    ///
    /// This is necessary because the Godot overwrite method does not surface a "base" behavior
    /// that can be called into.  Instead Godot relies on the "Is the method implemented or not"
    /// to make this determination.
    ///
    /// If you are not using the `@Godot` macro, you should overwrite this function and return
    /// the StringNames for the functions you override, like in this example, where we indicate
    /// that we override the Godot `_has_point` method:
    ///
    /// ```
    /// open override func implementedOverrides() -> [StringName] {
    ///     return super.implementedOverrides + [StringName ("_has_point")]
    /// }
    /// ```
    open class func implementedOverrides() -> [StringName] {
        []
    }

    @inline(never)
    public static func attemptToUseObjectFreedByGodot() {
        fatalError ("Wrapped.handle was nil, which indicates the object was cleared by Godot")
    }
    @_spi(SwiftGodotRuntimePrivate) open class func getVirtualDispatcher(name: StringName, hash: UInt32) ->  GDExtensionClassCallVirtual? {
        pd ("SWARN: getVirtualDispatcher (\"\(name)\") reached Wrapped on class \(self)")
        return nil
    }

    // Override this to add some custom logic to the class initialization of @Godot annotated classes.
    // This function will only be called if the class in question is annotated with @Godot
    public class func initClass() {
    }

    deinit {
        // Use the following to catch the deinit happening and then the free framework
        // code running - we have no way of notifying that code that we are dead.
        #if DEBUG_DEINIT
        let opaque: UnsafeMutableRawPointer = Unmanaged.passUnretained(self).toOpaque()
        print ("Wrapped.deinit \(String(describing: opaque)) handle=\(handle)")
        if let so = self as? Object {
            if so.isValid {
                print ("   -> \(so)")
            } else {
                print("    -> \(type(of:self)) [DIED BEFORE DEINIT]")
            }
        }
        #endif
        if let handle {
            guard extensionInterface.objectShouldDeinit(object: self) else { return }
#if DEBUG_INSTANCES
            let type = xmap[handle] ?? "unknown"
            let txt = "DEINIT for object=\(type) handle=\(handle)"
#endif

            if self is RefCounted {
                // Godot may already have consumed the final native reference before
                // the Swift wrapper is torn down, especially for editor-managed resources.
                if let refCounted = self as? RefCounted, refCounted.getReferenceCount() <= 0 {
		    print("RefCounted: it was already zero, flagging as deinited.");
                    extensionInterface.objectDeinited(object: self)
                    return
                }
                var queue = false
                var deferredReleaseAllowed = true
                var deferred: Callable?
                #if SWIFTGODOT_WITH_MULTI_PROCESS
                let id = extensionInterface.getCurrenDomain()
                #endif
                freeLock.withLockVoid {
                    #if SWIFTGODOT_WITH_MULTI_PROCESS
                    if deferredReleaseDisabledDomains.contains(id) {
                        deferredReleaseAllowed = false
                        return
                    }
                    if pendingReleaseCallables[id] == nil {
                        pendingReleaseCallables[id] = Callable ({ (args: borrowing Arguments) in
                            releasePendingObjects()
                            return nil
                        })
                    }
                    pendingReleaseHandles[id, default: []].append(handle)
                    if pendingReleaseHandles[id]?.count == 1 {
                        queue = true
                        deferred = pendingReleaseCallables[id]
                    }
                    #else
                    if !canDeferRelease {
                        deferredReleaseAllowed = false
                        return
                    }
                    if Wrapped.deferred == nil {
                        Wrapped.deferred = Callable ({ (args: borrowing Arguments) in
                            releasePendingObjects()
                            return nil
                        })
                    }
                    pendingReleaseHandles.append(handle)
                    if pendingReleaseHandles.count == 1 {
                        queue = true
                        deferred = Wrapped.deferred
                    }
                    #endif
                }
                // Late in shutdown Godot has deleted its MessageQueue. `callDeferred` after that point
                // crashes. Releasing it right here also isn't safe because this deinit can run inside
                // Godot's `unreference`. We have to leave the reference to Godot's exit-time cleanup.
                guard deferredReleaseAllowed else {
                    extensionInterface.objectDeinited(object: self)
                    return
                }
                if queue {
                    deferred?.callDeferred()
                }
            }
        }
        propertyLists.removeAll()
        extensionInterface.objectDeinited(object: self)
    }
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    static var bindingCallback: GDExtensionInstanceBindingCallbacks {
        GDExtensionInstanceBindingCallbacks(
        create_callback: bindingCreate,
        free_callback: bindingFree,
        reference_callback: bindingReference)
    }
    #else
    static var userTypeBindingCallback: GDExtensionInstanceBindingCallbacks {
        GDExtensionInstanceBindingCallbacks(
        create_callback: userTypeBindingCreate,
        free_callback: userTypeBindingFree,
        reference_callback: userTypeBindingReference)
    }

    static var frameworkTypeBindingCallback: GDExtensionInstanceBindingCallbacks {
        GDExtensionInstanceBindingCallbacks(
        create_callback: frameworkTypeBindingCreate,
        free_callback: frameworkTypeBindingFree,
        reference_callback: frameworkTypeBindingReference)
    }
    #endif

    /// Returns the Godot's class name as a `StringName`, returns the empty string on error
    public var godotClassName: StringName {
        guard let handle else { return "" }
        return nativeClassName(handle) ?? ""
    }

    /// This method is posted by Godot, you can override this method and
    /// be notified of interesting events, the values for this notification are declared on various
    /// different types, like the constants in Object or Node.
    ///
    /// For example `Node.notificationProcess`
    open func _notification(code: Int, reversed: Bool) {
    }

    ///  Called whenever Godot retrieves value of property. Allows to customize existing properties.
    /// Return true if you made changes to the PropInfo value you got
    open func _validateProperty(_ property: inout PropInfo) -> Bool {
        return false
    }
    
    /// Override this if you want to have a property with special handling, perhaps the actual value gets stored elsewhere.
    /// - Parameters:
    ///     - property: The name of the property to set
    ///     - value: A Variant representing the value to be stored.
    /// - Returns:
    /// Return `true` if you've handled the property and stored the value supplied - or discarded it but don't wish for the standard property storage to apply.
    /// Return `false` if you don't have any special handling for the named property. Godot will store it in the usual way.
    open func _set(property: StringName, value: consuming Variant?) -> Bool {
        return false
    }

    /// Override this if you want to have a property with special handling, perhaps the actual value gets stored elsewhere. For properties stored in the
    /// standard way (such as `@Export` properties) there is no need to override default behavior and you should treat those as unhandled.
    /// - Parameters:
    ///     - property: The name of the property to get
    /// - Returns:
    /// Returns the value retieved, or `GetPropertyResult.unhandledProperty` if there is no special handling for this property. Returning
    /// `.unhandledProperty` does not neccesarily mean that the property doesn't exist, and Godot will apply its standard behavior for get() if you return this.
    open func _get(property: StringName) -> GetPropertyResult {
        return .unhandledProperty
    }

    /// Override this method if your object has non-standard properties, such as any that are dynamically created at runtime. The list of properties
    /// returned here is treats as *additional* to any standard properties (including `@Export` properties), and you cannot hide existing properties with this method.
    /// If you return any properties here, you almost certainly need to also override `_get()`, `_set()` to handle your special properties, and should consider overriding
    /// `_propertyGetRevert()` and `_propertyCanRevert()`
    ///  - Returns:
    ///    An array of PropInfos representing all the extra properties your object supports. If any of these properties clash with standard properties, the result is undefined.
    open func _getPropertyList() -> [PropInfo]? {
        return nil
    }
    
    /// Override if you want to allow reverting for the named property. You should also override `_propertyGetRevert()` Note that you do NOT have to return
    /// `true` for any properties that you are not applying special handling to. Standard properties and any `@Export` properties will be handled appropriately even
    /// if you return `false` here.
    ///  - Returns:
	/// `.unhandledProperty` if the method does not recognize the named property or chooses not to act on it. This doesn't imply the property doesn't exist,
    ///                 and it's still possible the revert can happen if another implementation in the chain responds to allow it.
    ///  `.handledProperty` if the method recognizes and handles the named property. The value will be:
    ///   `true` if the named property supports reverting - this will almost always result in a subsequent call to `_propertyGetRevert()`
    ///  `false` if the property does not support reverting.
    open func _propertyCanRevert(property: StringName) -> PropertyCanRevertResult {
		return .unhandledProperty
    }

    /// Override to return the revert value for any special properties in your class. Note that if you do not also override `_propertyCanRevert()`for the same property,
    /// this method will never be called.
    /// - Returns:
    /// If you do not handle the named property, return .unhandledProperty. If it's a standard or `@Export` property, Godot will still revert it so you don't need to worry
    /// about any of those. Otherwise return the revert value as a Variant.
    open func _propertyGetRevert(property: StringName) -> GetPropertyResult {
        return .unhandledProperty
    }

    /// Checks if this object has a script with the given method.
    /// - Parameter method: StringName identifying the method.
    /// - Returns: `true` if the object has a script and that script has a method with the given name.
    /// `false` if the object has no script.
    public func hasScript (method: StringName) -> Bool {
        guard let objectHasScriptMethod = gi.object_has_script_method else {
            fatalError("Godot interface method 'object_has_script_method' was not available at runtime.")
        }
        return objectHasScriptMethod(handle, &method.content) != 0
    }
    
    /// Invokes the specified method on the object
    /// - Parameters:
    ///  - method: the method to invoke on the target
    ///  - arguments: variable list of arguments
    /// - Returns: if there is an error, this function raises an error, otherwise, a Variant with the result is returned
    public func callScript (method: StringName, _ arguments: Variant?...) throws -> Variant? {
        try callScript(method: method, arguments: arguments)
    }

    /// Invokes the specified method on the object, taking its arguments as an array.
    ///
    /// Same as ``callScript(method:_:)``, for callers that already have the arguments in
    /// a collection and so cannot use the variadic form.
    /// - Parameters:
    ///  - method: the method to invoke on the target
    ///  - arguments: the arguments to pass
    /// - Returns: if there is an error, this function raises an error, otherwise, a Variant with the result is returned
    public func callScript (method: StringName, arguments: [Variant?]) throws -> Variant? {
        var args: [UnsafeRawPointer?] = []
        let cptr = UnsafeMutableBufferPointer<Variant.ContentType>.allocate(capacity: arguments.count)
        defer { cptr.deallocate () }
        
        for idx in 0..<arguments.count {
            cptr [idx] = arguments[idx].content
            args.append (cptr.baseAddress! + idx)
        }
        var result = Variant.zero
        var error = GDExtensionCallError()
        guard let objectCallScriptMethod = gi.object_call_script_method else {
            fatalError("Godot interface method 'object_call_script_method' was not available at runtime.")
        }
        objectCallScriptMethod(handle, &method.content, &args, Int64(args.count), &result, &error)
        if error.error != GDEXTENSION_CALL_OK {
            throw toCallErrorType(error.error)
        }
        
        return Variant(takingOver: result)
    }
    
    /// For use by the framework, you should not need to call this.
    public required init(_ context: InitContext) {
        handle = context.handle
        instanceId = extensionInterface.objectInstanceId(for: context.handle)
        domainId = extensionInterface.getCurrenDomain()
        extensionInterface.objectInited(object: self)
        bindSwiftObject(self, context)
    }
    
    /// This property indicates if the instance is valid or not.
    ///
    /// In Godot, some objects can be freed manually, and in particular
    /// when you call the ``Node/queueFree()`` which might queue the object
    /// for disposal
    public var isValid: Bool {
        guard let handle else {
            return false
        }
        return extensionInterface.objectIsValid(handle: handle, instanceId: instanceId, domainId: domainId)
    }

    /// Use this to release objects that are neither Nodes or RefCounted subclasses.
    ///
    /// To release a ``Node`` or a Node subclass, call ``Node.queueFree()``,
    /// ``RefCounted`` objects are destroyed automatically when the last reference
    /// is gone, so it is not necessary to call ``free`` on those.
    public func free() {
        if let handle, ClassDB.isParentClass(StringName(objectClassName(handle)), inherits: "Node") {
            print ("SwiftGodot: Cannot call free() on Nodes; queueFree() should be used instead.")
            return
        }
        guard !(self is RefCounted) else  {
            print ("SwiftGodot: Cannot call free() on RefCounted; release all references to it instead.")
            return
        }
        guard isValid else {
            print ("SwiftGodot: free() called on an invalid object.")
            return
        }
        guard extensionInterface.objectShouldDeinit(object: self) else {
            print ("SwiftGodot: free() called with an invalid instance.")
            return
        }

        gi.object_destroy(handle)
    }
    
    open class var godotClassName: StringName {
        fatalError("Subclasses of Wrapped must override godotClassName")
    }
    
    open class var classInitializer: Void { () }

    /// Internal API. Godot class reference XML for this class, generated by the `@Godot` macro
    /// from its documentation comments when SwiftGodot is built with the `with_editor_documentation`
    /// trait and the class's module defines `SWIFTGODOT_INCLUDE_EDITOR_DOCUMENTATION`.
    /// The editor loads it when the class is registered.
    open class var _editorDocumentation: String? { nil }
    
    /// Indicates during which engine initialization stage this class is registered. `.scene` is default. This value is taken into consideration when using `#initSwiftExtension(cdecl:types:)`  or `EntryPointGeneratorPlugin`.
    open class var classInitializationLevel: ExtensionInitializationLevel { .scene }
}

/// We can't simply extend `Wrapped`, because `convenience init` do not keep polymorphic `Self`.
public extension _GodotBridgeable where Self: Object {
    /// Initialize a new object.
    init() {
        guard let nativeHandle = gi.classdb_construct_object3(&Self.godotClassName.content) else {
            fatalError("SWIFT: It was not possible to construct a \(Self.godotClassName.description)")
        }
       
        self.init(InitContext(handle: nativeHandle, origin: .swift))
        // Let the most-derived Swift initializer finish before entering user code.
        notification(what: Int32(Object.notificationPostinitialize))
    }
    
    /// Delicate API.
    /// Initialize a new object from a raw handle.
    init(nativeHandle: GodotNativeObjectPointer) {
        self.init(InitContext(handle: nativeHandle, origin: .adoptedHandle))
    }
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
func bindSwiftObject(_ object: some Wrapped, _ context: InitContext) {
    let type = Swift.type(of: object)
    let thisTypeName = StringName (stringLiteral: String (describing: type))
    let frameworkType = isFrameworkWrapper(type)

    var callbacks: GDExtensionInstanceBindingCallbacks = Wrapped.bindingCallback

    // bindingCreate returns only a pointer. Keep that wrapper strong until
    // getOrInitSwiftObject can take it. Direct creation already has a Swift
    // owner and construct_object3 no longer causes a compensating unreference.
    let count = (object as? RefCounted)?.getReferenceCount()
    if let count, count < 1 {
        fatalError("Attempting to wrap an unreferenced RefCounted")
    }
    let strong = context.origin == .godot || count != 1

    // Godot can keep objects alive even after our last wrapper has died. When it does, it still has that wrapper's
    // reference as its binding. Therefore, we need to reuse that binding. (see `WrappedReference.rebind`).
    var reboundDeadUserType = false
    let reference: WrappedReference = tableLock.withLock {
        guard let handle = object.handle else {
            return WrappedReference(object, strong: strong)
        }
        // Read the entry directly from the global table. A local copy of the dictionary makes the
        // insert below copy all the storage (copy-on-write).
        let existing = frameworkType ? liveFrameworkObjects[handle] : liveSubtypedObjects[handle]
        if let existing, existing.value == nil {
            if !frameworkType {
                reboundDeadUserType = true
            }
            existing.rebind(object, strong: strong)
            return existing
        }
        let reference = WrappedReference(object, strong: strong)
        if frameworkType {
            liveFrameworkObjects[handle] = reference
        } else {
            liveSubtypedObjects[handle] = reference
        }
        return reference
    }

    if reboundDeadUserType {
        print("SwiftGodot: rebinding dead user subclass wrapper \(type) for handle \(context.handle); prior Swift state was lost")
    }

    object.wrapper = reference

    let unmanaged = Unmanaged<WrappedReference>.passUnretained(reference)

    if !frameworkType {
        withUnsafeMutablePointer(to: &thisTypeName.content) { ptr in
            gi.object_set_instance(context.handle, ptr, unmanaged.retain().toOpaque())
        }
    }

    if context.origin.constructedHere {
        gi.object_set_instance_binding(context.handle, extensionInterface.getLibrary(), unmanaged.toOpaque(), &callbacks)
    } else if context.origin != .godot {
        // Someone else's object: record the wrapper in this runtime's own binding slot.  The
        // `.godot` origin does not come through here - that wrapper is built inside
        // `bindingCreate`, which the engine is calling from `object_get_instance_binding`, and
        // it records the binding by returning it.
        recordAdoptedInstanceBinding(context.handle, expecting: unmanaged.toOpaque(), &callbacks)
    }
}
#else
func bindSwiftObject(_ instance: some Wrapped, _ context: InitContext) {
    let handle = context.handle
    let type = Swift.type(of: instance)
    let thisTypeName = StringName (stringLiteral: String (describing: type))
    let frameworkType = isFrameworkWrapper(type)
    
    var callbacks: GDExtensionInstanceBindingCallbacks
    if frameworkType {
        callbacks = Wrapped.frameworkTypeBindingCallback
    } else {
        callbacks = Wrapped.userTypeBindingCallback
    }

    let strong: Bool
    if let refCounted = instance as? RefCounted, refCounted.getReferenceCount() <= 1 {
        strong = false
    } else {
        strong = true
    }

    // Godot can keep objects alive even after our last wrapper has died. When it does, it still has that wrapper's
    // reference as its binding. Therefore, we need to reuse that binding. (see `WrappedReference.rebind`).
    var reboundDeadUserType = false
    let reference: WrappedReference = tableLock.withLock {
        // Read the entry directly from the global table. A local copy of the dictionary makes the
        // insert below copy all the storage (copy-on-write).
        let existing = frameworkType ? liveFrameworkObjects[handle] : liveSubtypedObjects[handle]
        if let existing, existing.value == nil {
            if !frameworkType {
                reboundDeadUserType = true
            }
            existing.rebind(instance, strong: strong)
            return existing
        }
        let reference = WrappedReference(instance, strong: strong)
        if frameworkType {
            liveFrameworkObjects[handle] = reference
        } else {
            liveSubtypedObjects[handle] = reference
        }
        return reference
    }

    if reboundDeadUserType {
        print("SwiftGodot: rebinding dead user subclass wrapper \(type) for handle \(handle); prior Swift state was lost")
    }
    
    instance.wrapper = reference

    let unmanaged = Unmanaged<WrappedReference>.passUnretained(reference)

    // This I believe should only be set for user subclasses, and not anything else.
    if frameworkType {
        //pd ("Skipping object registration, this is a framework type")
    } else {
        //pd ("Registering instance with Godot")
        // Retain an additional unmanaged reference that will be released in freeFunc().
        withUnsafeMutablePointer(to: &thisTypeName.content) { ptr in
            gi.object_set_instance(handle, ptr, unmanaged.retain().toOpaque())
        }
    }

    if context.origin.constructedHere {
        gi.object_set_instance_binding(handle, extensionInterface.getLibrary(), unmanaged.toOpaque(), &callbacks)
    } else {
        // We did not create this object - it surfaced from Godot, or was adopted from a raw
        // handle - so its creating extension may already own the slot `set` writes.  Record the
        // wrapper in this runtime's own slot instead.
        recordAdoptedInstanceBinding(handle, expecting: unmanaged.toOpaque(), &callbacks)
    }
}
#endif

/// Records the wrapper this runtime just built for an object it did not create, as this
/// runtime's instance binding for that object.
///
/// `object_set_instance_binding` is reserved for the extension that creates the object: it
/// writes that extension's slot and refuses a second live write, so a runtime that merely wraps
/// somebody else's object must not call it.  `object_get_instance_binding` is the multi-tenant
/// half of the pair - it keys by extension token and appends - and it materializes a missing
/// binding by calling back into our create callback, which finds the wrapper in the live tables
/// that `bindSwiftObject` has already populated by this point.
///
/// The call is made for the recording side effect.  It hands back the binding this runtime ends
/// up with, which is the wrapper passed in unless this object still carries a binding from a
/// wrapper that died without Godot having destroyed the object yet - the one case where the
/// tables and the engine can disagree, and previously the case where `set` reported
/// `ERR_FAIL_COND` and left the stale binding in place.
func recordAdoptedInstanceBinding(
    _ handle: GodotNativeObjectPointer,
    expecting binding: UnsafeMutableRawPointer,
    _ callbacks: inout GDExtensionInstanceBindingCallbacks
) {
    let recorded = gi.object_get_instance_binding(handle, extensionInterface.getLibrary(), &callbacks)
    if recorded != binding {
        print("SWIFT ERROR: an older binding for \(handle) is still registered, so this wrapper will not be told when Godot destroys the object")
    }
}

/// The `WrappedReference` this runtime holds for a native object, if it has one.
///
/// Unlike ``existingSwiftObject(for:)`` this does not require the wrapper itself to still be
/// alive: the reference is what a binding records, and it outlives a weakified wrapper.
func liveWrappedReference(for nativeHandle: GodotNativeObjectPointer) -> WrappedReference? {
    tableLock.withLock {
        liveFrameworkObjects[nativeHandle] ?? liveSubtypedObjects[nativeHandle]
    }
}

/// The registry owns the callback data until native unregistration succeeds.
/// ClassDB borrows this pointer, including during registration and removal.
private final class UserRegistration {
    let type: Object.Type
    let library: OpaquePointer
    var initialized = false
    var methods: [BridgedFunctionInfo] = []

    init(type: Object.Type, library: OpaquePointer) {
        self.type = type
        self.library = library
    }

    static func registeredType(_ data: UnsafeMutableRawPointer?) -> Object.Type? {
        guard let data else { return nil }
        return Unmanaged<UserRegistration>.fromOpaque(data).takeUnretainedValue().type
    }
}

/// Swift String equality folds canonically equivalent spellings. Godot keeps
/// them distinct. A byte key also works when no native StringName may be built
/// (for example during teardown). Use the same identity for editor records.
struct RegistrationName: Hashable, Comparable {
    private let name: String

    init(_ name: String) { self.name = name }

    func hash(into hasher: inout Hasher) {
        // Canonical spellings can share a hash. Equality still checks the exact bytes.
        hasher.combine(name)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        if lhs.name.isTriviallyIdentical(to: rhs.name) { return true }
        var a = lhs.name
        var b = rhs.name
        return a.withUTF8 { left in
            b.withUTF8 { right in
                guard left.count == right.count else { return false }
                return left.isEmpty || memcmp(left.baseAddress!, right.baseAddress!, left.count) == 0
            }
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.name.utf8.lexicographicallyPrecedes(rhs.name.utf8)
    }
}

private let userTypes = LockedState<[RegistrationName: UserRegistration]>([:])

/// Macro-generated initializers also visit their superclass. Run each once per
/// successful registration, even when dyld keeps the Swift type across reloads.
public func swiftGodotShouldInitializeClass(type: AnyClass) -> Bool {
    let key = RegistrationName(String(describing: type))
    return userTypes.withLock { types in
        guard let registration = types[key], registration.type === type,
              !registration.initialized else { return false }
        registration.initialized = true
        return true
    }
}

/// Godot borrows method userdata until the owning class is removed.
func retainMethod(_ method: BridgedFunctionInfo, for name: StringName) -> UnsafeMutableRawPointer? {
    let key = RegistrationName(name.description)
    let owner = OpaquePointer(extensionInterface.getLibrary())
    return userTypes.withLock { types in
        guard let registration = types[key], registration.library == owner else { return nil }
        registration.methods.append(method)
        return Unmanaged.passUnretained(method).toOpaque()
    }
}

@_spi(SwiftGodotRuntimePrivate) public
var duplicateClassNameDetected: (_ name: StringName, _ type: Object.Type) -> Void {
    get { duplicateHandler.withLock { $0 } }
    set { duplicateHandler.withLock { $0 = newValue } }
}

private let duplicateHandler = LockedState<(StringName, Object.Type) -> Void> { name, type in
    GD.printErr(
        "Godot already has a class named \(name); skipping registration of \(type). Rename the class or remove the other extension."
    )
}

@_spi(SwiftGodotRuntimePrivate) public
func register<T: Object>(type name: StringName, parent: StringName, type: T.Type) {
    var nameContent = name.content

    if ClassDB.classExists(class: name) {
        duplicateClassNameDetected(name, type)
        // Godot rejects the class, so initializing its @Callable methods and properties would
        // send registrations for a class this extension does not own. Do not record it as ours.
        return
    }

    func getVirtual(_ userData: UnsafeMutableRawPointer?, _ name: GDExtensionConstStringNamePtr?, _ hash: UInt32) -> GDExtensionClassCallVirtual? {
        guard let type = UserRegistration.registeredType(userData), let name else { return nil }
        return type.getVirtualDispatcher(name: StringName(fromPtr: name), hash: hash)
    }
    
    var info = GDExtensionClassCreationInfo6()
    info.create_instance_func = createFunc
    info.free_instance_func = freeFunc(_:_:)
    info.get_virtual_func = getVirtual
    info.notification_func = notificationFunc
    info.recreate_instance_func = recreateFunc
    info.validate_property_func = validatePropertyFunc
    info.get_property_list_func = propertyListFunc
    info.free_property_list_func = propertyListFreeFunc
    info.set_func = setFunc
    info.get_func = getFunc
    info.property_can_revert_func = canRevertFunc
    info.property_get_revert_func = getRevertFunc
    info.is_exposed = 1
    
    // `type`, not `T.self`: when registration is driven from an array of metatypes - as
    // `#initSwiftExtension(types:)` and the entry-point generator do - `T` binds to the array's
    // static element type, so `T.self` would record every class as `Object`.
    let key = RegistrationName(name.description)
    let library = extensionInterface.getLibrary()
    let registration = UserRegistration(type: type, library: OpaquePointer(library))
    info.class_userdata = Unmanaged.passUnretained(registration).toOpaque()
    withExtendedLifetime(registration) {
        gi.classdb_register_extension_class6(library, &nameContent, &parent.content, &info)
    }
    guard ClassDB.classExists(class: name) else { return }
    userTypes.withLock { $0[key] = registration }
    EditorInterop.loadClassDocumentation(name: key, type: type)
    if var interface = extensionInterface {
        if interface.classDBReady {
            _ = type.classInitializer
        } else {
            interface.pendingInitializers.append { [weak registration] in
                guard let registration, userTypes.withLock({ $0[key] === registration }) else { return }
                // Another library can reach the scene level first.
                let previous = extensionInterface.getLibrary()
                extensionInterface.setLibrary(UnsafeMutableRawPointer(registration.library))
                defer { extensionInterface.setLibrary(previous) }
                _ = type.classInitializer
            }
        }
    }
}

@_spi(SwiftGodotRuntimePrivate) public final class WrappedReference {
    public init(_ val: Wrapped, strong: Bool = true) {
        self.ref = val
        if strong {
            _ = strongify()
        }
    }
    
    deinit {
        _ = weakify()
    }

    @discardableResult
    public final func strongify() -> Self {
        if strong {
            return self
        }
        if let value {
            _ = Unmanaged<Wrapped>.passUnretained(value).retain()
        }
        strong = true
        return self
    }

    @discardableResult
    public final func weakify() -> Self {
        if !strong {
            return self
        }
        if let value {
            Unmanaged<Wrapped>.passUnretained(value).release()
        }
        strong = false
        return self
    }
    
    public final func isStrong() -> Bool {
        return strong
    }

    /// Points this reference at a new wrapper for the same native object.
    ///
    /// Godot keeps a reference's address as the object's instance binding until it destroys the
    /// object, so a new wrapper for an object Godot kept alive must reuse the reference rather than
    /// replace it. If we were to replace it like normal, then the reference we replaced would get unexpectedly freed
	/// in the binding callbacks leading to a crash.
    ///
    /// - Parameters:
    ///   - val: The new wrapper.
    ///   - strong: Whether the reference keeps the wrapper alive.
    public final func rebind(_ val: Wrapped, strong: Bool) {
        weakify()
        ref = val
        if strong {
            strongify()
        }
    }
    
    public var value: Wrapped? {
        return ref
    }

    private weak var ref: Wrapped?
    private var strong: Bool = false
}

/// Registers the user-type specified with the Godot system, and allows it to
/// receive any of the calls from Godot virtual methods (those that are prefixed
/// with an underscore)
public func register<T: Object>(type: T.Type) {
    guard let superType = Swift._getSuperclass (type) else {
        print ("You can not register the root class")
        return
    }
    let typeStr = String (describing: type)
    let superStr = String(describing: superType)
    register (type: StringName (typeStr), parent: StringName (superStr), type: type)
}

/// Register the enumeration, the enumeration must be nested into a type
public func registerEnum<T>(_ type: T.Type)
where T: RawRepresentable & CaseIterable, T.RawValue == Int64 {
    let fullname = String(reflecting: type)
    let split = fullname.split(separator: ".")
    if split.count != 3 {
        GD.print("Could not register enum \(fullname) it needs 3 components")
        return
    }

    let className = StringName(split[1])
    let enumName  = StringName(split[2])

    withUnsafePointer(to: &className.content) { classPtr in
        withUnsafePointer(to: &enumName.content) { enumPtr in
            for v in type.allCases {
                let keyString = String(describing: v)          // e.g. "foo", "bar"
                let key   = StringName(keyString)
                let value = v.rawValue                         // Int64

                withUnsafePointer(to: &key.content) { keyPtr in
                    gi.classdb_register_extension_class_integer_constant(
                        extensionInterface.getLibrary(),
                        classPtr,
                        enumPtr,
                        keyPtr,
                        value,
                        0)
                }
            }
        }
    }
}

/// Register the enumeration, the enumeration must be nested into a type
public func registerEnum<T>(_ type: T.Type)
where T: RawRepresentable & CaseIterable, T.RawValue == Int {
    let fullname = String(reflecting: type)
    let split = fullname.split(separator: ".")
    if split.count != 3 {
        GD.print("Could not register enum \(fullname) it needs 3 components")
        return
    }

    let className = StringName(split[1])
    let enumName  = StringName(split[2])

    withUnsafePointer(to: &className.content) { classPtr in
        withUnsafePointer(to: &enumName.content) { enumPtr in
            for v in type.allCases {
                let keyString = String(describing: v)          // e.g. "foo", "bar"
                let key   = StringName(keyString)
                let value = v.rawValue                         // Int64

                withUnsafePointer(to: &key.content) { keyPtr in
                    gi.classdb_register_extension_class_integer_constant(
                        extensionInterface.getLibrary(),
                        classPtr,
                        enumPtr,
                        keyPtr,
                        Int64(value),
                        0)
                }
            }
        }
    }
}

/// Internal API. Emitted by the `@Godot` macro for every nested enum declaration.
///
/// When the enum is `CaseIterable` and `RawRepresentable` with a `BinaryInteger`
/// raw value, its cases are registered with Godot as integer constants grouped
/// under the enum's name. The disfavored overload below makes this a no-op for
/// any enum that does not satisfy those constraints, so the macro can emit an
/// unconditional call without inspecting the enum's conformances.
public func _registerEnumIfPossible<T>(_ type: T.Type)
where T: RawRepresentable & CaseIterable, T.RawValue: BinaryInteger {
    let fullname = String(reflecting: type)
    let split = fullname.split(separator: ".")
    if split.count != 3 {
        GD.print("Could not register enum \(fullname) it needs 3 components")
        return
    }

    let className = StringName(split[1])
    let enumName  = StringName(split[2])

    withUnsafePointer(to: &className.content) { classPtr in
        withUnsafePointer(to: &enumName.content) { enumPtr in
            for v in type.allCases {
                let keyString = String(describing: v)          // e.g. "foo", "bar"
                let key   = StringName(keyString)
                let value = Int64(v.rawValue)

                withUnsafePointer(to: &key.content) { keyPtr in
                    gi.classdb_register_extension_class_integer_constant(
                        extensionInterface.getLibrary(),
                        classPtr,
                        enumPtr,
                        keyPtr,
                        value,
                        0)
                }
            }
        }
    }
}

/// Internal API. No-op fallback for enums that are not `CaseIterable` &
/// `RawRepresentable` with a `BinaryInteger` raw value. See the constrained
/// overload above.
@_disfavoredOverload
public func _registerEnumIfPossible<T>(_ type: T.Type) {
    // Nothing to register: the enum cannot be mapped to Godot integer constants.
}

public func unregister<T: Object>(type: T.Type) {
    let typeStr = String (describing: type)
    let name = StringName (typeStr)
    let library = extensionInterface.getLibrary()
    let owner = OpaquePointer(library)
    // Duplicate, rejected and foreign registrations have no teardown work here.
    let key = RegistrationName(typeStr)
    guard let record = userTypes.withLock({ $0[key] }),
          record.type === type, record.library == owner else { return }

    pd ("Unregistering \(typeStr)")
    gi.classdb_unregister_extension_class(library, &name.content)
    // Godot can refuse to remove a parent with active children. Keep its Swift
    // type and documentation available until native removal actually succeeds.
    guard !ClassDB.classExists(class: name) else { return }
    // Releasing a captured closure can call SwiftGodot again. Keep the record
    // alive through removal so arbitrary user code runs outside the lock.
    withExtendedLifetime(record) {
        userTypes.withLock { types in
            if types[key] === record { types.removeValue(forKey: key) }
        }
        EditorInterop.forgetClassDocumentation(name: key)
    }
}

/// Currently contains all instantiated objects, but might want to separate those
/// (or find a way of easily telling appart) framework objects from user subtypes
// These two maps are protected together by tableLock.
private nonisolated(unsafe) var liveFrameworkObjects: [GodotNativeObjectPointer: WrappedReference] = [:]
private nonisolated(unsafe) var liveSubtypedObjects: [GodotNativeObjectPointer: WrappedReference] = [:]

public func printSwiftGodotStats() {
    let counts = tableLock.withLock { (liveFrameworkObjects.count, liveSubtypedObjects.count) }
    print("User types: \(userTypes.withLock { $0.count })")
    print("Framework: \(counts.0)")
    print("LiveSubTyped: \(counts.1)")

}

// Lock for accessing the above
private let tableLock = NIOLock()

// Lock for the pending free list
private let freeLock = NIOLock()

// Every access to the following release state is serialized by freeLock.

#if SWIFTGODOT_WITH_MULTI_PROCESS
/// Domains whose Godot instance is shutting down and can no longer safely accept `callDeferred` releases.
private nonisolated(unsafe) var deferredReleaseDisabledDomains: Set<UInt8> = []
private nonisolated(unsafe) var pendingReleaseHandles: [UInt8: [GodotNativeObjectPointer]] = [:]
private nonisolated(unsafe) var pendingReleaseCallables: [UInt8: Callable] = [:]
#else
/// Whether a RefCounted wrapper's deinit can safely queue the release of its native reference with `callDeferred`
private nonisolated(unsafe) var canDeferRelease = true
private nonisolated(unsafe) var pendingReleaseHandles: [GodotNativeObjectPointer] = []
#endif

func isReleaseAllowed() -> Bool {
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    let domain = extensionInterface.getCurrenDomain()
    return freeLock.withLock { !deferredReleaseDisabledDomains.contains(domain) }
    #else
    return freeLock.withLock { canDeferRelease }
    #endif
}

func setCanDeferRelease(_ allowed: Bool) {
    #if SWIFTGODOT_WITH_MULTI_PROCESS
    let domain = extensionInterface.getCurrenDomain()
    freeLock.withLockVoid {
        if allowed {
            deferredReleaseDisabledDomains.remove(domain)
        } else {
            deferredReleaseDisabledDomains.insert(domain)
        }
    }
    #else
    freeLock.withLockVoid {
        canDeferRelease = allowed
    }
    #endif
}

// object_get_class_name constructs a new StringName on success. In contrast,
// arguments to virtual callbacks are borrowed and must be copied before escape.
private func nativeClassName(_ handle: GodotNativeObjectPointer) -> StringName? {
    var storage = StringName.zero
    guard gi.object_get_class_name(handle, extensionInterface.getLibrary(), &storage) != 0 else {
        return nil
    }
    return StringName(takingOver: storage)
}

private func objectClassName(_ handle: GodotNativeObjectPointer) -> String {
    if let name = nativeClassName(handle) { return String(name) }
    let result = GString()
    gi.object_method_bind_ptrcall(Object.method_get_class, handle, nil, &result.content)
    return result.description
}

#if DEBUG
// No wrapper may survive here. Use the generated binding and the native int64_t
// return slot, even though get_reference_count exposes an Int32 in Swift.
private func currentRefCount(_ handle: GodotNativeObjectPointer) -> Int64 {
    var count: Int64 = 0
    gi.object_method_bind_ptrcall(RefCounted.method_get_reference_count, handle, nil, &count)
    return count
}
#endif

@inline(__always)
private func isTrackedHandle(_ handle: GodotNativeObjectPointer) -> Bool {
    tableLock.withLock {
        liveFrameworkObjects[handle] != nil || liveSubtypedObjects[handle] != nil
    }
}

@inline(__always)
private func removePendingReleaseHandle(_ handle: GodotNativeObjectPointer) {
    freeLock.withLockVoid {
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        for key in pendingReleaseHandles.keys {
            pendingReleaseHandles[key]?.removeAll { $0 == handle }
            if pendingReleaseHandles[key]?.isEmpty == true {
                pendingReleaseHandles.removeValue(forKey: key)
            }
        }
        #else
        pendingReleaseHandles.removeAll { $0 == handle }
        #endif
    }
}

/// Use this function to force the disposing of any objects that were queued for destruction
/// this is called automatically by Godot's main loop iteration, but it is expose for the sake
/// of the test suite that wants to release objects without waiting for Godot to run the queue
public func releasePendingObjects() {
    // Loop until empty so cascading RefCounted releases (for example, an object whose
    // destruction drops the last reference to a GDScript or another RefCounted) finish
    // in the same flush rather than spilling into a later MessageQueue flush.
    while true {
        var copy: [GodotNativeObjectPointer] = []

        freeLock.withLock {
            #if SWIFTGODOT_WITH_MULTI_PROCESS
            let id = extensionInterface.getCurrenDomain()
            copy = pendingReleaseHandles[id] ?? []
            pendingReleaseHandles.removeValue(forKey: id)
            #else
            copy = pendingReleaseHandles
            pendingReleaseHandles = []
            #endif
        }
        if copy.isEmpty {
            break
        }
        for handle in copy {
            // During shutdown, Godot may destroy RefCounted objects before the deferred
            // queue is flushed; if so, our instance binding free callbacks will remove
            // the handle from the live tables. In that case, don't call back into Godot
            // with a stale pointer.
            guard isTrackedHandle(handle) else {
                continue
            }

#if DEBUG
            precondition(currentRefCount(handle) > 0, "Deferred release received a zero reference count")
#endif

            var result: Bool = false
            gi.object_method_bind_ptrcall(RefCounted.method_unreference, handle, nil, &result)
            if result {
                gi.object_destroy(handle)
            }
        }
    }
}

/// Clears deferred releases that belong to `id` during extension shutdown.
public func clearPendingReleaseState(forDomain id: UInt8) {
    freeLock.withLockVoid {
        #if SWIFTGODOT_WITH_MULTI_PROCESS
        pendingReleaseHandles.removeValue(forKey: id)
        pendingReleaseCallables.removeValue(forKey: id)
        #else
        pendingReleaseHandles.removeAll()
        Wrapped.deferred = nil
        #endif
    }
}
 
 ///
 /// Looks into the liveSubtypedObjects table if we have an object registered for it,

///
/// Looks into the liveSubtypedObjects table if we have an object registered for it,
/// and if we do, we returned that existing instance.
///
/// The idioms is that we only need to look up subtyped objects, because those
/// are the only ones that would keep state
func lookupLiveObject (handleAddress: GodotNativeObjectPointer) -> Wrapped? {
    tableLock.withLock {
        return liveSubtypedObjects [handleAddress]?.value
    }
}

///
/// Looks into the liveSubtypedObjects table if we have an object registered for it,
/// and if we do, we returned that existing instance.
///
/// We are surfacing this, so that when we recreate an object resurfaced in a collection
/// we do not get the base type, but the most derived one
func lookupFrameworkObject (handleAddress: GodotNativeObjectPointer) -> Wrapped? {
    tableLock.withLock {
        return liveFrameworkObjects [handleAddress]?.value
    }
}

func existingSwiftObject(for nativeHandle: GodotNativeObjectPointer) -> Wrapped? {
    tableLock.withLock {
        if let o = (liveFrameworkObjects [nativeHandle]?.value ?? liveSubtypedObjects [nativeHandle]?.value) {
            return o
        }
        
        return nil
    }
}

/// Return value for methods which may or may not return a value for a named property
public enum GetPropertyResult: ~Copyable {
	/// The method doesn't recognize or chooses not to operate on the named property. This does not neccesarily mean the property doesn't exist.
	case unhandledProperty
	/// The method handled the named property and has returned a value corresponding to it.
	case variant(FastVariant?)
	
	/// Convenience function for constructing a `GetPropertyResult` from any VariantConvertible value
	static public func from(_ value: some VariantConvertible) -> Self {
		.variant(value.toFastVariant())
	}
}

/// Return value for methods which may or may not return a value for a named property
public enum PropertyCanRevertResult: ~Copyable {
	/// The method doesn't recognize or chooses not to operate on the named property. This does not neccesarily mean the property doesn't exist.
	case unhandledProperty
	/// The method recognizes the property in question and is providing an answer as to whether revert is allowed.
	case handledProperty(canRevert: Bool)
}


/// Describes the lifetime contract of an object pointer surfaced to Swift.
///
/// This enum is about refcount behavior, not construction context.
/// It determines what is the native ownership for the pointer.
///
/// Use this when reconciling Swift wrapper identity with Godot native lifetime.
/// Do not use it to distinguish whether the wrapper was initialized from Swift,
/// from Godot, or from a GDScript-created user type. That is handled by
/// ``InitOrigin``.
public enum ReturnedObjectOwnership {
    /// The object pointer is borrowed, so a new Swift wrapper must retain its own native ref.
    case borrowed

    /// Godot returned an owned `Ref<T>` wrapper that SwiftGodot should consume.
    case refWrapper

    /// Godot returned an object pointer directly from the API return slot.
    ///
    /// Swift should adopt this lifetime as-is. In particular, this path should
    /// neither add a fresh native reference nor consume an extra owned `Ref<>`.
    case godotApiReturn
}

// The following function makes the reference count of RefCounted objects consistent
// with the semantics of the source that surfaced them to Swift:
// - borrowed: Swift must acquire a native reference when creating the first wrapper.
// - refWrapper: Godot returned an owned Ref<> wrapper that Swift must consume.
// - godotApiReturn: Godot returned the object through a standard API return slot.
//   A new wrapper adopts that reference. An existing wrapper releases it.
//   A user-subclass Resource leaves ResourceCache when its wrapper dies, so a reload
//   before the deferred flush does not reuse a native handle whose Swift state is gone.
func handleReturnedObject<T: Wrapped>(
    staticType: T.Type,
    object: Wrapped?,
    ownership: ReturnedObjectOwnership,
    isExistingWrapper: Bool
) {
    switch ownership {
    case .godotApiReturn:
        // A `Ref<T>` return slot holds one owned reference for each call.
        // A new wrapper adopts that reference.
        // An existing wrapper has its own reference, so release the extra one.
        guard isExistingWrapper, staticType is RefCounted.Type else {
            return
        }
        guard let refCounted = object as? RefCounted else {
            return
        }
        refCounted.unreference()

    case .borrowed:
        if !isExistingWrapper, let refCounted = object as? RefCounted {
            refCounted.reference()
        }

    case .refWrapper:
        guard let refCounted = object as? RefCounted else { return }

        if staticType is RefCounted.Type {
            refCounted.unreference()
        } else if !isExistingWrapper {
            refCounted.reference()
        }
    }
}

/// Get an existing Swift object which is bound to Godot `nativeHandle` or initialize a new one and bind it
// @_spi(SwiftGodotRuntimePrivate)
/// The name this module was compiled under: "SwiftGodotRuntime", or an alias
/// such as "XogotSwiftGodotRuntime" when the package is vendored with renamed
/// modules (see the switches in Package.swift).
let runtimeModuleName = String(reflecting: Wrapped.self).split(separator: ".", maxSplits: 1).first.map(String.init) ?? "SwiftGodotRuntime"

/// The name of the API module that sits on top of this one. That module cannot
/// be referenced from here, so its name is derived from ours: by construction
/// (Package.swift) it is this module's name without the "Runtime" suffix.
private let godotModuleName = runtimeModuleName.hasSuffix("Runtime")
    ? String(runtimeModuleName.dropLast("Runtime".count))
    : runtimeModuleName

let SwiftGodot_has_instance_binding = "\(runtimeModuleName)_has_instance_binding"

@_spi(SwiftGodotRuntimePrivate)
public func isFrameworkWrapper(_ type: Wrapped.Type) -> Bool {
    String(describing: type) == type.godotClassName.description
}

private func matchesNativeClass(_ handle: GodotNativeObjectPointer, _ type: Wrapped.Type) -> Bool {
    // Ask the native object before a Swift wrapper exists, using the generated method bind.
    let name = type.godotClassName
    var matches = false
    withUnsafePointer(to: &name.content) { argument in
        var pointer: UnsafeRawPointer? = UnsafeRawPointer(argument)
        gi.object_method_bind_ptrcall(Object.method_is_class, handle, &pointer, &matches)
    }
    return matches
}

private func matchesFrameworkType(_ type: Object.Type, className: String, handle: GodotNativeObjectPointer) -> Bool {
    guard isFrameworkWrapper(type) else { return false }
    let native = StringName(className)
    return ClassDB.isParentClass(native, inherits: type.godotClassName)
        || (!ClassDB.classExists(class: native) && matchesNativeClass(handle, type))
}

private func releaseUnadoptedReturn<T: Object>(
    nativeHandle: GodotNativeObjectPointer,
    className: String,
    requestedType: T.Type,
    ownership: ReturnedObjectOwnership
) {
    if ownership == .borrowed {
        return
    }
    print("SwiftGodot: cannot wrap native class '\(className)' as \(requestedType)")
    if requestedType is RefCounted.Type, matchesNativeClass(nativeHandle, RefCounted.self) {
        var shouldDestroy = false
        gi.object_method_bind_ptrcall(RefCounted.method_unreference, nativeHandle, nil, &shouldDestroy)
        if shouldDestroy {
            gi.object_destroy(nativeHandle)
        }
    }
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
final class ReferenceArray<Element> {
    var items: [Element]

    init(_ items: [Element] = []) {
        self.items = items
    }
}

public func getOrInitSwiftObject<T: Object>(nativeHandle: GodotNativeObjectPointer, ownership: ReturnedObjectOwnership) -> T? {
    var hasInstanceBinding = Foundation.Thread.current.threadDictionary.object(forKey: SwiftGodot_has_instance_binding) as? ReferenceArray<Bool>
    if hasInstanceBinding == nil {
        hasInstanceBinding = ReferenceArray<Bool>()
        Foundation.Thread.current.threadDictionary[SwiftGodot_has_instance_binding] = hasInstanceBinding
    }
    hasInstanceBinding?.items.append(true)

    var callbacks = Wrapped.bindingCallback
    let binding = gi.object_get_instance_binding(nativeHandle, extensionInterface.getLibrary(), &callbacks)
    // A failed lookup must pop its frame too. Binding creation can recurse.
    guard let exists = hasInstanceBinding?.items.popLast() else {
        fatalError("Corrupt has_instance_binding.")
    }
    guard let binding else { return nil }
    let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    let object = reference.value
    handleReturnedObject(staticType: T.self, object: object, ownership: ownership, isExistingWrapper: exists)

    if let refCounted = object as? RefCounted, refCounted.getReferenceCount() <= 1 {
        reference.weakify()
    }

    return object as? T
}

func createSwiftObject<T: Object>(nativeHandle: GodotNativeObjectPointer) -> T? {
    let className = objectClassName(nativeHandle)
    if let type = typeOfClassOrNearestKnownParent(named: className) {
        let created = type.init(InitContext(handle: nativeHandle, origin: .godot))
        return created as? T
    }

    if matchesFrameworkType(T.self, className: className, handle: nativeHandle) {
        return T(InitContext(handle: nativeHandle, origin: .godot))
    }

    print("Object of class \(className) could not be created")
    return nil
}
#else
public func getOrInitSwiftObject<T: Object>(nativeHandle: GodotNativeObjectPointer, ownership: ReturnedObjectOwnership) -> T? {
    if let object = existingSwiftObject(for: nativeHandle) {
        handleReturnedObject(staticType: T.self, object: object, ownership: ownership, isExistingWrapper: true)
        return object as? T
    }
    
    let className = objectClassName(nativeHandle)
    // Find the most derived Swift wrapper for `className`.
    // This checks registered user types, generated classes, and ClassDB parents.
    if let ctor = typeOfClassOrNearestKnownParent(named: className) {
        if let typedCtor = ctor as? T.Type {
            let result = typedCtor.init(InitContext(handle: nativeHandle, origin: .godot))
            handleReturnedObject(staticType: T.self, object: result, ownership: ownership, isExistingWrapper: false)
            return result
        }

        // Allow a hand-written framework wrapper that derives from `ctor`.
        // Verify with ClassDB so an unrelated or parent native object returns nil.
        let nativeClass = StringName(className)
        if isFrameworkWrapper(T.self),
           T.godotClassName != ctor.godotClassName,
           ClassDB.isParentClass(T.godotClassName, inherits: ctor.godotClassName),
           ClassDB.isParentClass(nativeClass, inherits: T.godotClassName) {
            let result = T(InitContext(handle: nativeHandle, origin: .godot))
            handleReturnedObject(staticType: T.self, object: result, ownership: ownership, isExistingWrapper: false)
            return result
        }

        releaseUnadoptedReturn(
            nativeHandle: nativeHandle,
            className: className,
            requestedType: T.self,
            ownership: ownership
        )
        return nil
    }

    // Fallback when ClassDB has no known Swift ancestor for `className`.
    // Wrap as `T` only when `T` is a framework class matching the native object.
    if matchesFrameworkType(T.self, className: className, handle: nativeHandle) {
        let result = T(InitContext(handle: nativeHandle, origin: .godot))
        handleReturnedObject(staticType: T.self, object: result, ownership: ownership, isExistingWrapper: false)
        return result
    }

    releaseUnadoptedReturn(
        nativeHandle: nativeHandle,
        className: className,
        requestedType: T.self,
        ownership: ownership
    )
    return nil
}
#endif

func referenceFunc(_ userData: UnsafeMutableRawPointer) {
    fatalError()
}

func unreferenceFunc(_ userData: UnsafeMutableRawPointer) {
    fatalError()
}

/// Called by ClassDB when the engine constructs a registered Swift class.
func createFunc(_ userData: UnsafeMutableRawPointer?, _ notifyPostinitialize: GDExtensionBool) -> GodotNativeObjectPointer? {
    guard let type = UserRegistration.registeredType(userData),
          let handle = gi.classdb_construct_object3(&type.godotClassName.content) else { return nil }

    let object = type.init(InitContext(handle: handle, origin: .gdscript))
    if notifyPostinitialize != 0 {
        object.notification(what: Int32(Object.notificationPostinitialize))
    }

    // construct_object3 supplies the wrapper's reference. CreateInstance3 must
    // also hand ClassDB its own reference. Godot may convert that one into a
    // pending initial reference for GDScript via deinit_ref() on return.
    if let resource = object as? RefCounted, !resource.reference() {
        fatalError("Cannot retain a newly constructed RefCounted")
    }
    guard let wrapper = object.wrapper else {
        fatalError("SwiftGodot.createFunc: missing instance binding")
    }
    wrapper.strongify()
    return handle
}

func recreateFunc(_ userData: UnsafeMutableRawPointer?, godotObjectHandle: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    guard let type = UserRegistration.registeredType(userData), let godotObjectHandle else { return nil }
    let object = type.init(InitContext(handle: godotObjectHandle, origin: .recreated))
    guard let wrapper = object.wrapper else { return nil }

    // Create returns the Godot object.  Recreate returns the *instance data*, which Godot assigns
    // straight to `_extension_instance` (`Object::reset_internal_extension`).  Every callback in
    // this file - `notificationFunc`, `validatePropertyFunc`, `freeFunc`, the virtual dispatchers -
    // reads that pointer back as an `Unmanaged<WrappedReference>`.
    //
    // Returning `godotObjectHandle` here therefore left `_extension_instance` holding an
    // `Object *`, and the first notification after a hot reload - `NOTIFICATION_EXTENSION_RELOADED`,
    // sent by `GDExtension::finish_reload` - read it as a `WrappedReference` and jumped through a
    // garbage vtable.  That crash was the whole reason GDExtension hot reload did not work for
    // SwiftGodot.
    //
    // `bindSwiftObject` has already installed exactly this pointer via `object_set_instance`, with
    // the retain that `freeFunc` balances, so returning it unretained leaves ownership identical to
    // the create path: Godot writes back the value that is already there.
    return Unmanaged.passUnretained(wrapper).toOpaque()
}

//
// This is invoked to release any Subtyped objects we created
//
func freeFunc (_ userData: UnsafeMutableRawPointer?, _ objectHandle: UnsafeMutableRawPointer?) {
    guard let objectHandle else { return }
    // Balance the instance data retained in bindSwiftObject.
    Unmanaged<WrappedReference>.fromOpaque(objectHandle).release()
}

func notificationFunc (ptr: UnsafeMutableRawPointer?, code: Int32, reversed: UInt8) {
    guard let ptr else { return } 
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return }
    instance._notification(code: Int(code), reversed: reversed != 0)
}

func validatePropertyFunc(ptr: UnsafeMutableRawPointer?, _info: UnsafeMutablePointer<GDExtensionPropertyInfo>?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    guard let info = _info?.pointee else { return 0 }
    guard let namePtr = info.name,
          let classNamePtr = info.class_name,
          let infoHintPtr = info.hint_string else {
        return 0
    }
    guard let ptype = Variant.GType(rawValue: Int64(info.type.rawValue)) else { return 0 }
    let pname = StringName(fromPtr: namePtr)
    let className = StringName(fromPtr: classNamePtr)
    let hint = PropertyHint(rawValue: Int64(info.hint)) ?? .none
    let hintStr = GString(content: infoHintPtr.load(as: Int64.self))
    let usage = PropertyUsageFlags(rawValue: Int(info.usage))

    var pinfo = PropInfo(propertyType: ptype, propertyName: pname, className: className, hint: hint, hintStr: hintStr, usage: usage)
    if instance._validateProperty(&pinfo) {
        // The problem with the code below is that it does not make a copy of the StringName and String,
        // and passes a reference that we will destroy right away when `pinfo` goes out of scope.
        //
        // For now, we just update the usage, type and hint but we need to find a solution for those other fields
        //let native = pinfo.makeNativeStruct()
        _info?.pointee.usage = UInt32(pinfo.usage.rawValue)
        _info?.pointee.hint = UInt32(pinfo.hint.rawValue)
        _info?.pointee.type = GDExtensionVariantType(GDExtensionVariantType.RawValue (pinfo.propertyType.rawValue))

        return 1
    }
    return 0
}

/// Allows subclasses to override the behavior of `set()` via our own `_set()` function.
/// - Returns:
/// Returns 0 if there is no special handling of the named property. This allows the normal behavior of get() to work, so classes which subclass `_set()` don't have to (and indeed,
/// should NOT) respond with 1 for standard properties.  When 1 is returned, you are indicating that the value passed in valuePtr was stored/retained.
func setFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?, valuePtr: UnsafeRawPointer? ) -> UInt8
{
    guard let ptr,
        let valuePtr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)
    
    if let variant = Variant(copying: valuePtr.bindMemory(to: VariantContent.self, capacity: 1).pointee),
       instance._set(property: pname, value: variant) {
        return 1
    }
    
    return 0
}

/// Allows subclasses to override the behavior of `get()` via our own `_get()` function.
/// - Returns:
/// Returns 0 if there is no special handling of the named property. This allows the normal behavior of get() to work, so classes which subclass `_get()` don't have to (and indeed,
/// should NOT) respond with 1 for standard properties.  When 1 is returned, retValuePtr will point to a Variant representing the value of the property.
func getFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?, retValuePtr: UnsafeMutableRawPointer?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)

    let result = instance._get(property: pname)
    switch consume result {
        case .unhandledProperty:
            return 0
        case let .variant(fastVariant):
            if let fastVariant {
                retValuePtr?.storeBytes(of: fastVariant.content, as: VariantContent.self)
                fastVariant.unsafelyForget() // Godot assumed ownership over `fastVariant.content`
                return 1
            }
    }
    return 0
}

fileprivate final class NativePropertyList {
    private let storage: [PropertyInfoStorage]
    private let buffer: UnsafeMutableBufferPointer<GDExtensionPropertyInfo>

    init(_ values: [PropInfo]) {
        let properties = values.map { $0.makeOwnedNativeStruct() }
        storage = properties.map { $0.0 }
        buffer = .allocate(capacity: properties.count)
        _ = buffer.initialize(from: properties.lazy.map { $0.1 })
    }

    var count: Int { buffer.count }

    var pointer: UnsafePointer<GDExtensionPropertyInfo> {
        UnsafePointer(buffer.baseAddress!)
    }

    deinit {
        buffer.deinitialize()
        buffer.deallocate()
    }
}

func propertyListFunc(ptr: UnsafeMutableRawPointer?, countPtr: UnsafeMutablePointer<UInt32>?) -> UnsafePointer<GDExtensionPropertyInfo>? {
    countPtr?.pointee = 0
    guard let ptr else { return nil }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value, let values = instance._getPropertyList(), !values.isEmpty else { return nil }
    let list = NativePropertyList(values)
    instance.propertyLists[list.pointer] = list
    countPtr?.pointee = UInt32(values.count)
    return list.pointer
}

func propertyListFreeFunc(ptr: UnsafeMutableRawPointer?, list: UnsafePointer<GDExtensionPropertyInfo>?, count: UInt32) {
    guard let ptr, let list else { return }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let owned = original.value?.propertyLists.removeValue(forKey: list) else { return }
    // The allocation owns the borrowed strings too. Release the actual buffer
    // even if the engine ever returns an inconsistent size.
    assert(owned.count == Int(count), "Mismatched extension property list count")
}

/// Allows subclasses to override the behavior of `propertyCanRevert()` via our own `_propertyCanRevert()` function.
/// - Returns:
/// Returns 0 if the property doesn't support reverting, or 1 if it does. Note that Godot doesn't treat this response as definitive, instead if it finds any 1 response
/// in its known hierarchy then it treats the overall response as a 1/true.
func canRevertFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)
    
    switch instance._propertyCanRevert(property: pname)
    {
        case .unhandledProperty:
            return 0
        case .handledProperty(let result):
            return result ? 1 : 0
    }

}

/// Allows subclasses to override the behavior of `propertyGetRevert()` via our own `_propertyGetRevert()` function.
/// - Returns:
/// Returns 0 if no there is no revert available for the named property. If there is, returns 1 and supplies a Variant in the retValuePtr parameter, representing the
/// reverted value for the named property.
func getRevertFunc(ptr: UnsafeMutableRawPointer?, namePtr: UnsafeRawPointer?, retValuePtr: UnsafeMutableRawPointer?) -> UInt8 {
    guard let ptr else { return 0 }
    let original = Unmanaged<WrappedReference>.fromOpaque(ptr).takeUnretainedValue()
    guard let instance = original.value else { return 0 }
    let pname = StringName(fromPtr: namePtr)

    let result = instance._propertyGetRevert(property: pname)
    switch consume result {
        case .unhandledProperty:
            return 0
        case let .variant(fastVariant):
            if let fastVariant {
                retValuePtr?.storeBytes(of: fastVariant.content, as: VariantContent.self)
                fastVariant.unsafelyForget() // Godot assumed ownership over `fastVariant.content`
                return 1
            }
    }
    
    return 0
}

#if SWIFTGODOT_WITH_MULTI_PROCESS
// This is invoked to take a reference on the object and ensure our Swift-land object
// does not go away while the object is in use.
func bindingReference(_ token: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?, _ reference: UInt8) -> UInt8 {
    guard let binding else { return 0 }
    let ref = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    // Keep the wrapper valid while changing how its binding holds it.
    guard let object = ref.value as? RefCounted, object.handle != nil else {
        // A wrapper that is already deinitializing must not prevent destruction.
        return 1
    }

    let count = object.getReferenceCount()
    if reference != 0 && count == 2 {
        ref.strongify()
    } else if reference == 0 && count == 1 {
        ref.weakify()
    }

    // As long as the Wrapped's deinit is not called, we do not allow the object to be destroyed.
    return 0
}

func bindingCreate (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    guard let instance else { return nil }

    // Adoption (`init(nativeHandle:)`): the wrapper exists already and is in the live tables,
    // and this call is only how it gets recorded as this runtime's binding.  Return before the
    // `has_instance_binding` bookkeeping below, which belongs to `getOrInitSwiftObject` and has
    // no frame on this thread here.
    if let reference = liveWrappedReference(for: instance) {
        return Unmanaged<WrappedReference>.passUnretained(reference).toOpaque()
    }

    guard let object: Object = createSwiftObject(nativeHandle: instance) else { return nil }
    guard let reference = object.wrapper else {
        fatalError("WrappedReference is not created for object.")
    }

    if let handle = object.handle {
        let type = Swift.type(of: object)
        let frameworkType = String(describing: type) == type.godotClassName.description
        tableLock.withLockVoid {
            if frameworkType {
                liveFrameworkObjects[handle] = reference
            } else {
                liveSubtypedObjects[handle] = reference
            }
        }
    }

    guard let hasInstanceBinding = Foundation.Thread.current.threadDictionary.object(forKey: SwiftGodot_has_instance_binding) as? ReferenceArray<Bool> else {
        fatalError("has_instance_binding is not found.")
    }
    hasInstanceBinding.items[hasInstanceBinding.items.count - 1] = false

    return Unmanaged<WrappedReference>.passUnretained(reference).toOpaque()
}

func bindingFree (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?) {
    ObjectFreeObservers.objectFreed(instance)
    guard let binding else { return }
    let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()

    if let obj = reference.value {
        if let handle = obj.handle {
            tableLock.withLockVoid {
                if liveFrameworkObjects.removeValue(forKey: handle) == nil {
                    _ = liveSubtypedObjects.removeValue(forKey: handle)
                }
            }
            removePendingReleaseHandle(handle)
        }
        obj.handle = nil
    } else if let instance {
        tableLock.withLockVoid {
            if liveFrameworkObjects.removeValue(forKey: instance) == nil {
                _ = liveSubtypedObjects.removeValue(forKey: instance)
            }
        }
        removePendingReleaseHandle(instance)
    } else {
        print("bindingFree: instance was nil")
    }
}
#else
func userTypeBindingCreate (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    // Reached when this runtime records a binding for an object it did not create (see
    // `recordAdoptedInstanceBinding`); the wrapper is already in the live tables.  Godot-cpp
    // returns nothing here, and so do we when there is no wrapper of ours to record.
    guard let instance, let reference = liveWrappedReference(for: instance) else { return nil }
    return Unmanaged<WrappedReference>.passUnretained(reference).toOpaque()
}

func userTypeBindingFree (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?) {
    ObjectFreeObservers.objectFreed(instance)
    if let binding {
        let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
        if let obj = reference.value {
            let handle = obj.handle

            tableLock.withLockVoid {
                if let handle {
                    let removed = liveSubtypedObjects.removeValue(forKey: handle)
                    if removed == nil {
                        print ("SWIFT ERROR: attempt to release user object we were not aware of: \(obj))")
                    }
                } else {
                    print ("SWIFT ERROR: the object being released already had a nil handle")
                }
            }

            // If the object was queued for destruction, remove it from that queue
            if let handle {
                removePendingReleaseHandle(handle)
            }
            obj.handle = nil
        } else if let instance {
            // For RefCounted objects, `reference.value` is already nil once the Swift wrapper
            // has deinitialized; remove the stale table entry and any queued deferred release.
            tableLock.withLockVoid {
                let removed = liveSubtypedObjects.removeValue(forKey: instance)
                if removed == nil {
                    print ("SWIFT ERROR: attempt to release user object we were not aware of: \(instance))")
                }
            }
            removePendingReleaseHandle(instance)
        } else {
            print("userTypeBindingFree: instance was nil")
        }
    }
}

// This is invoked to take a reference on the object and ensure our Swift-land object
// does not go away while the object is in use.
func userTypeBindingReference(_ token: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?, _ reference: UInt8) -> UInt8 {
    guard let binding else { return 0 }
    let ref = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    let refCounted = ref.value as? RefCounted

    guard let rc = refCounted?.getReferenceCount() else {
        // unreference() was called by Wrapped.deinit, so we allow the object to be destroyed.
        return 1
    }
    
    if reference != 0 {
        // In addition to a reference by SwiftGodot, Godot also retained a reference.
        if rc == 2 {
            if let refCounted, refCounted.handle != nil {
                ref.strongify()
            }
        }
    } else {
        // Only SwiftGodot holds a reference, so we make the Wrapped's deinit available.
        if rc == 1 {
            if let refCounted, refCounted.handle != nil {
                ref.weakify()
            }
        }
    }
    
    // As long as the Wrapped's deinit is not called, we do not allow the object to be destroyed.
    return 0
}

func frameworkTypeBindingReference(_ token: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?, _ reference: UInt8) -> UInt8 {
    guard let binding else { return 0 }

    let ref = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()
    let refCounted = ref.value as? RefCounted
    guard let rc = refCounted?.getReferenceCount() else {
        // unreference() was called by Wrapper.deinit, so we allow the object to be destroyed.
        return 1
    }
    
    if reference != 0 {
        // In addition to a reference by SwiftGodot, Godot also retained a reference.
        if rc == 2 {
            if let refCounted, refCounted.handle != nil {
                ref.strongify()
            }
        }
    } else {
        // Only SwiftGodot holds a reference, so we make the Wrapped's deinit available.
        if rc == 1 {
            if let refCounted, refCounted.handle != nil {
                ref.weakify()
            }
        }
    }
    
    // As long as the Wrapped's deinit is not called, we do not allow the object to be destroyed.
    return 0
}

func frameworkTypeBindingCreate (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer? {
    // This is called from object_get_instance_binding, which is how this runtime records a
    // binding for an object it did not create (see `recordAdoptedInstanceBinding`).  The wrapper
    // is in the live tables by then, and it - not the object pointer - is what the free and
    // reference callbacks expect to be handed back.
    guard let instance, let reference = liveWrappedReference(for: instance) else { return nil }
    return Unmanaged<WrappedReference>.passUnretained(reference).toOpaque()
}

func frameworkTypeBindingFree (_ token: UnsafeMutableRawPointer?, _ instance: UnsafeMutableRawPointer?, _ binding: UnsafeMutableRawPointer?) {
    ObjectFreeObservers.objectFreed(instance)
    if let binding {
        let reference = Unmanaged<WrappedReference>.fromOpaque(binding).takeUnretainedValue()

        if let obj = reference.value {
            let handle = obj.handle
            tableLock.withLockVoid {
                if let handle {
                    let removed = liveFrameworkObjects.removeValue(forKey: handle)
                    if removed == nil {
                        print ("SWIFT ERROR: attempt to release framework object we were not aware of: \(obj))")
                    }
                } else {
                    print ("SWIFT ERROR: the object being released already had a nil handle")
                }
            }

            // We use this opportunity to clear the handle on the object, to make sure we do not accidentally
            // invoke methods for objects that have been disposed by Godot.
            if let handle {
                removePendingReleaseHandle(handle)
            }
            obj.handle = nil
        } else if let instance {
            // For RefCounted objects, the call to `reference.value` will already be nil,
            // we can just remove the handle.
            tableLock.withLockVoid {
                let removed = liveFrameworkObjects.removeValue(forKey: instance)
                if removed == nil {
                    print ("SWIFT ERROR: attempt to release object we were not aware of: \(instance))")
                }
            }
            removePendingReleaseHandle(instance)
        } else {
            print("frameworkTypeBindingFree: instance was nil")
        }
    }
}
#endif

/// This function is called by Godot to invoke our callable, and contains our context in `userData`,
/// pointer to Variants, an argument count, and a way of returing an error.
/// We extract the arguments and call  the CallableWrapper.invoke.
func invokeWrappedCallable(wrapperPtr: UnsafeMutableRawPointer?, pargs: UnsafePointer<UnsafeRawPointer?>?, argc: Int64, retPtr: UnsafeMutableRawPointer?, err: UnsafeMutablePointer<GDExtensionCallError>?) {
    guard let wrapperPtr else { return }
    
    withArguments(pargs: pargs, argc: argc) { arguments in
        wrapperPtr
            .assumingMemoryBound(to: CallableWrapper.self)
            .pointee
            .invoke(arguments: arguments, retPtr: retPtr, err: err)
    }
}

func freeCallableWrapper(wrapperPtr: UnsafeMutableRawPointer?) {
    guard let wrapperPtr = wrapperPtr?.assumingMemoryBound(to: CallableWrapper.self) else { return }
    wrapperPtr.deinitialize(count: 1)
    wrapperPtr.deallocate()
}

/// Equality, hashing and ordering for a wrapper that carries an `identity`: two such
/// callables compare equal when they share the identity object, even though each owns a
/// separate wrapper.  This lets a caller build an equal `Callable` later - to disconnect
/// - without keeping the connected one alive.
func callableWrapperIdentityEqual(a: UnsafeMutableRawPointer?, b: UnsafeMutableRawPointer?) -> GDExtensionBool {
    guard let a, let b else { return 0 }
    let ia = a.assumingMemoryBound(to: CallableWrapper.self).pointee.identity
    let ib = b.assumingMemoryBound(to: CallableWrapper.self).pointee.identity
    return ia != nil && ia === ib ? 1 : 0
}

func callableWrapperIdentityLessThan(a: UnsafeMutableRawPointer?, b: UnsafeMutableRawPointer?) -> GDExtensionBool {
    guard let a, let b else { return 0 }
    let ia = a.assumingMemoryBound(to: CallableWrapper.self).pointee.identity.map { ObjectIdentifier($0) }
    let ib = b.assumingMemoryBound(to: CallableWrapper.self).pointee.identity.map { ObjectIdentifier($0) }
    guard let ia, let ib else { return 0 }
    return ia < ib ? 1 : 0
}

func callableWrapperIdentityHash(wrapperPtr: UnsafeMutableRawPointer?) -> UInt32 {
    guard let identity = wrapperPtr?.assumingMemoryBound(to: CallableWrapper.self).pointee.identity else { return 0 }
    return UInt32(truncatingIfNeeded: ObjectIdentifier(identity).hashValue)
}

struct CallableWrapper {
    let function: (borrowing Arguments) -> Variant?

    /// When set, the callable's equality and hash come from this object rather than from
    /// the wrapper's address, and the wrapper keeps the object alive for as long as Godot
    /// keeps the callable.
    var identity: AnyObject? = nil
        
    func invoke(arguments: borrowing Arguments, retPtr: UnsafeMutableRawPointer?, err: UnsafeMutablePointer<GDExtensionCallError>?) {
        if let methodRet = function(arguments) {
            gi.variant_new_copy(retPtr, &methodRet.content)            
        }
        err?.pointee.error = GDEXTENSION_CALL_OK
    }
    
    @available(*, deprecated, message: "Use version taking `@escaping (borrowing Arguments) -> Variant?` instead.")    
    static func callableVariantContent(wrapping function: @escaping ([Variant?]) -> Variant?) -> Callable.ContentType {
        callableVariantContent { (arguments: borrowing Arguments) in
            let array = Array(arguments)
            let result = function(array)
            return result
        }
    }
    
    static func callableVariantContent(wrapping function: @escaping (borrowing Arguments) -> Variant?, identity: AnyObject? = nil) -> Callable.ContentType {
        let wrapperPtr = UnsafeMutablePointer<Self>.allocate(capacity: 1)
        wrapperPtr.initialize(to: Self(function: function, identity: identity))

        var cci = GDExtensionCallableCustomInfo2(
            callable_userdata: wrapperPtr,
            token: extensionInterface.getLibrary(),
            object_id: 0,
            call_func: invokeWrappedCallable,
            is_valid_func: nil,
            free_func: freeCallableWrapper,
            hash_func: nil,
            equal_func: nil,
            less_than_func: nil,
            to_string_func: nil,
            // The closure accepts a variable argument list and has no fixed arity.
            get_argument_count_func: nil)
        if identity != nil {
            cci.hash_func = callableWrapperIdentityHash
            cci.equal_func = callableWrapperIdentityEqual
            cci.less_than_func = callableWrapperIdentityLessThan
        }
        var content: Callable.ContentType = Callable.zero
        gi.callable_custom_create2(&content, &cci)
        return content
    }
}

// This is a temporary hack until we get proper WeakReference support
// so we can clear the internal dictionaries when a domain is shut down.
///
public func getActiveHandles() -> [GodotNativeObjectPointer] {
    tableLock.lock()
    defer { tableLock.unlock() }
    var handles: [GodotNativeObjectPointer] = []
    for x in liveFrameworkObjects {
        handles.append(x.key)
    }
    for x in liveSubtypedObjects {
        handles.append(x.key)
    }
    return handles
}

public func clearHandles(_ handles: [GodotNativeObjectPointer]) {
    // Releasing a wrapper can call back into the table.
    let removed = tableLock.withLock {
        handles.compactMap { handle in
            liveFrameworkObjects.removeValue(forKey: handle) ?? liveSubtypedObjects.removeValue(forKey: handle)
        }
    }
    withExtendedLifetime(removed) {}
}

/// Looks up the class at runtime
func mangledGodotTypeNames(for className: String) -> [String] {
    [godotModuleName, runtimeModuleName].map { moduleName in
        "\(moduleName.count)\(moduleName)\(className.count)\(className)C"
    }
}

fileprivate func lookupGodotType(named className: String) -> AnyClass? {
    // The format is:
    // MODULE: LENGHT + String
    // Type: LENGHT + String
    // C
    //
    // So "SwiftGodot.Node" becomes "10SwiftGodot4NodeC".
    //
    let candidates = mangledGodotTypeNames(for: className)
    for typeCode in candidates {
#if canImport(UIKit) || canImport(AppKit)
        if let ctor = NSClassFromString(typeCode) {
            return ctor
        }
#else
        if let ctor = _typeByName(typeCode) {
            return ctor as? AnyClass
        }
#endif
    }
    return nil
}
/// Find existing Godot or User `Wrapped.Type` having a `className`
func typeOfClass(named className: String) -> Object.Type? {
    if let userType = registeredUserType(named: className) {
        return userType
    }
    if let type = lookupGodotType(named: className) as? Object.Type {
        return type
    }
    return nil
}

/// Returns the Swift type registered with Godot under `className`, if any.
///
/// Only types registered from Swift via `register(type:)` are considered; built-in Godot
/// classes are not returned. Script languages built on ``ScriptExtension`` use this to
/// resolve a script class name to its compiled Swift type.
public func registeredUserType(named className: String) -> Object.Type? {
    let key = RegistrationName(className)
    return userTypes.withLock { $0[key]?.type }
}

/// Bind a registered Swift script to a compatible live native object.
/// Repeating the same attachment returns its existing wrapper. A conflicting
/// extension instance must not be overwritten because Godot still owns its
/// callback data. An incompatible or unregistered request returns nil.
public func bindScriptInstance(ofType type: Object.Type, to handle: GodotNativeObjectPointer) -> Object? {
    guard registeredUserType(named: String(describing: type)) === type,
          matchesNativeClass(handle, type) else { return nil }
    if let current = tableLock.withLock({ liveSubtypedObjects[handle] }) {
        guard let object = current.value as? Object, Swift.type(of: object) === type else { return nil }
        return object
    }

    let previous = tableLock.withLock { liveFrameworkObjects[handle] }
    if let previous {
        // The free callback invalidates the old wrapper, cancels any queued
        // release and removes its table entry. Keep callback data alive until
        // Godot finishes using the borrowed pointer.
        withExtendedLifetime(previous) {
            gi.object_free_instance_binding(handle, extensionInterface.getLibrary())
        }
    }

    // A detached wrapper transfers its reference. Otherwise acquire one from
    // the borrower. Both need get_instance_binding to append a real slot after
    // free_instance_binding decremented Godot's binding count.
    let origin: InitOrigin = previous == nil ? .adoptedHandle : .transferred
    return type.init(InitContext(handle: handle, origin: origin))
}

func typeOfClassOrNearestKnownParent(named className: String) -> Object.Type? {
    var current = StringName(className)

    while current != "" {
        if let type = typeOfClass(named: current.description) {
            return type
        }

        current = ClassDB.getParentClass(current)
    }

    return nil
}

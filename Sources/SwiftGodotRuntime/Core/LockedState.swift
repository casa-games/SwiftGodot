/// The storage never escapes this wrapper. Callbacks into Godot and user
/// code must run after releasing the lock to permit reentrant registration.
/// This lock protects the container only. Payloads retain their own isolation.
final class LockedState<State>: @unchecked Sendable {
    private let storage: LockStorage<State>

    init(_ initial: State) {
        storage = .create(value: initial)
    }

    func withLock<Result>(_ body: (inout State) throws -> Result) rethrows -> Result {
        try storage.withLockedValue(body)
    }
}

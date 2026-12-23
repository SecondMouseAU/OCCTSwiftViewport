// ChangeWakers.swift
// OCCTSwiftViewport
//
// How something that changes without publishing tells a paused view to look again (#343).

import os

/// Callbacks to make at the next change of what holds this, each called once.
///
/// A paused view sets one where it would otherwise have to poll: on the redraw signal and on
/// each heightfield it draws. Whoever holds this calls `wakeAll()` after every change, from any
/// thread, which costs one uncontended lock while no view is paused.
final class ChangeWakers: Sendable {
    private let wakers = OSAllocatedUnfairLock(
        initialState: [ObjectIdentifier: @Sendable () -> Void]())

    /// Sets what to call at the next change, in place of what `owner` set before.
    func set(for owner: AnyObject, _ waker: @escaping @Sendable () -> Void) {
        let id = ObjectIdentifier(owner)
        wakers.withLock { $0[id] = waker }
    }

    /// Forgets what `owner` set, and returns it if it had not been called.
    @discardableResult
    func remove(for owner: AnyObject) -> (@Sendable () -> Void)? {
        let id = ObjectIdentifier(owner)
        return wakers.withLock { $0.removeValue(forKey: id) }
    }

    /// Calls every waker set, on this thread, and forgets them.
    func wakeAll() {
        let due = wakers.withLock { wakers -> [@Sendable () -> Void] in
            guard !wakers.isEmpty else { return [] }
            defer { wakers.removeAll() }
            return Array(wakers.values)
        }
        for waker in due { waker() }
    }
}

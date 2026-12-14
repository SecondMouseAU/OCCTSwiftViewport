// PointerPress.swift
// ViewportKit
//
// The click-or-drag decision for one press of the pointer, and the pick that waits on it (#313).

/// One press of the primary button, until it is known to be a click or a drag (#313).
///
/// The pick is read back as the button goes down. A click's pick is published on release and a
/// drag's never is; the readback and the release arrive in either order. A press whose release
/// never arrives publishes nothing.
@MainActor
final class PointerPress {

    private enum State {
        /// The button is down and no drag is active.
        case down
        /// Released without a drag.
        case clicked
        /// A drag became active.
        case dragged
    }

    private var state = State.down
    private var held: (() -> Void)?

    /// Takes the publication of this press's pick, once the pick is read back.
    ///
    /// - Parameters:
    ///   - publishesAtPress: Publish now, whatever the press turns out to be: a widget hit,
    ///     which a gizmo drag starts from.
    ///   - publish: Publishes the pick.
    func pickRead(publishesAtPress: Bool, publish: @escaping () -> Void) {
        if publishesAtPress {
            publish()
            return
        }
        switch state {
        case .down: held = publish
        case .clicked: publish()
        case .dragged: break
        }
    }

    /// A drag became active, so this press is not a click.
    func dragBegan() {
        guard state == .down else { return }
        state = .dragged
        held = nil
    }

    /// The button came up.
    func released() {
        guard state == .down else { return }
        state = .clicked
        let publish = held
        held = nil
        publish?()
    }
}

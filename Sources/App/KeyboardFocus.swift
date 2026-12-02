// Focus rings only for keyboard use, like :focus-visible on the web: Tab (or Shift-Tab)
// shows them, a mouse click hides them again, and windows open without them.

import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class KeyboardFocus {
    static let shared = KeyboardFocus()

    /// True after Tab, until the next click.
    private(set) var visible = false

    @ObservationIgnored private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .keyDown:
                // Tab and Shift-Tab; also arrow keys in lists and menus once rings are on.
                if event.keyCode == 48, !self.visible { self.visible = true }
            default:
                if self.visible { self.visible = false }
            }
            return event
        }
    }
}

extension View {
    /// Focus rings here only after the keyboard was used (see `KeyboardFocus`).
    func keyboardFocusRings() -> some View {
        modifier(KeyboardFocusRings())
    }
}

private struct KeyboardFocusRings: ViewModifier {
    @State private var focus = KeyboardFocus.shared
    func body(content: Content) -> some View {
        content.focusEffectDisabled(!focus.visible)
    }
}

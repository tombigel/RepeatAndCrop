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

/// A thin accent outline just outside a control's own rounded shape, shown while it has
/// keyboard focus and rings are on (after Tab). Used inside button styles, where
/// `isFocused` is the button's own focus.
struct SubtleFocusRing: View {
    var cornerRadius: CGFloat
    @Environment(\.isFocused) private var focused
    @State private var keyboard = KeyboardFocus.shared

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius + 2, style: .continuous)
            .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5)
            .padding(-2)
            .opacity(focused && keyboard.visible ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Like `.plain`, with the subtle ring instead of the system's thick one.
struct RingedPlainButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 10
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .overlay(SubtleFocusRing(cornerRadius: cornerRadius))
    }
}

// MARK: - Tooltips

/// A tooltip set on its own AppKit view, the size of the control. SwiftUI's `.help` loses
/// track inside a toolbar item that holds several buttons (it shows a neighbour's text,
/// or nothing); a plain `NSView.toolTip` per control is handled by AppKit itself.
private struct NativeToolTip: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSView { let v = TipView(); v.toolTip = text; return v }
    func updateNSView(_ view: NSView, context: Context) { if view.toolTip != text { view.toolTip = text } }

    /// Never takes clicks: they go to the control under it.
    final class TipView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// A tooltip for toolbar and bar controls (see `NativeToolTip`).
    func toolTip(_ text: String) -> some View {
        overlay(NativeToolTip(text: text).accessibilityHidden(true))
    }
}

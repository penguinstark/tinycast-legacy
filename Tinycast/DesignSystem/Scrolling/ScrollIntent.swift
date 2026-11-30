import AppKit
import SwiftUI

/// A scroll request; reset and follow need different ops, so the caller states which.
struct ScrollIntent: Equatable {
    enum Kind {
        /// Reset to the content origin; the anchor sits at offset 0, so nothing is guessed.
        case top
        /// Keyboard nav: minimal scroll-to-visible, leaving a visible row where it is.
        case follow
        /// Landing past the first row: centre it, so the rows above it stay in view.
        case center
    }

    var kind: Kind
    /// Distinguishes back-to-back intents of the same kind so `onChange` still fires.
    var nonce = UUID()
}

/// Installed by the scroll origin anchor, which is the only child that can reach the scroll view.
@MainActor
final class ScrollOriginControl {
    /// Nil until the anchor joins an `NSScrollView`; the closure sets the exact resting offset.
    var reset: (() -> Void)?
}

private struct ScrollOriginControlKey: EnvironmentKey {
    static let defaultValue: ScrollOriginControl? = nil
}

extension EnvironmentValues {
    var scrollOriginControl: ScrollOriginControl? {
        get { self[ScrollOriginControlKey.self] }
        set { self[ScrollOriginControlKey.self] = newValue }
    }
}

extension View {
    /// Marks the content top and installs the exact-origin reset for `SelectionFollowing`.
    func scrollOriginAnchor() -> some View {
        ScrollOriginAnchor()
    }
}

private struct ScrollOriginAnchor: View {
    @Environment(\.scrollOriginControl) private var control

    var body: some View {
        Color.clear.frame(height: 0).id(ScrollOrigin.id)
            .background(ScrollOriginInstaller(control: control).frame(width: 0, height: 0))
    }
}

private enum ScrollOrigin {
    nonisolated static let id = "scroll-origin-anchor"
}

/// Sets the clip view to the offset AppKit considers the top, which includes the bars' insets.
private struct ScrollOriginInstaller: NSViewRepresentable {
    let control: ScrollOriginControl?

    func makeNSView(context: Context) -> Installer { Installer(control: control) }

    func updateNSView(_ nsView: Installer, context: Context) { nsView.control = control }

    final class Installer: NSView {
        var control: ScrollOriginControl?

        init(control: ScrollOriginControl?) {
            self.control = control
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, let scrollView = enclosingScrollView else {
                control?.reset = nil
                return
            }
            let clip = scrollView.contentView
            control?.reset = { [weak clip, weak scrollView] in
                guard let clip, let scrollView else { return }
                var top = clip.bounds
                top.origin.y = -1_000_000_000
                clip.scroll(to: clip.constrainBoundsRect(top).origin)
                scrollView.reflectScrolledClipView(clip)
            }
        }
    }
}

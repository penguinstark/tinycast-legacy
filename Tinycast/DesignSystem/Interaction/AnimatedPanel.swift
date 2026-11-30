import AppKit

/// A panel that opens and closes with AppKit's document-window animation while Tinycast animates.
@MainActor
protocol AnimatedPanel: NSPanel {
    /// Panels that opt out keep their contents animated but open without the native zoom.
    var isOpeningAnimated: Bool { get }
}

extension AnimatedPanel {
    var isOpeningAnimated: Bool { true }

    func followMotion() {
        animationBehavior = isOpeningAnimated && Motion.isEnabled ? .documentWindow : .none
    }
}

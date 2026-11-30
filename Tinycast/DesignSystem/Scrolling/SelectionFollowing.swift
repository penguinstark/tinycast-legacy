import SwiftUI

extension View {
    /// Publishes the selected row's frame for `scrollFollowsSelection`; only that row measures.
    func selectionFrame(_ selected: Bool) -> some View {
        overlay {
            if selected {
                GeometryReader { geometry in
                    Color.clear
                        .preference(
                            key: SelectionFrameKey.self, value: geometry.frame(in: .scrollView))
                }
            }
        }
    }

    /// Keeps the keyboard selection in the band between the bars; needs `selectionFrame` on rows.
    func scrollFollowsSelection(
        _ scroll: ScrollIntent, row: String?, atOrigin: Bool, proxy: ScrollViewProxy
    ) -> some View {
        modifier(SelectionFollowing(scroll: scroll, row: row, atOrigin: atOrigin, proxy: proxy))
    }
}

private struct SelectionFrameKey: PreferenceKey {
    static var defaultValue: CGRect? { nil }

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = value ?? nextValue()
    }
}

private struct SelectionFollowing: ViewModifier {
    let scroll: ScrollIntent
    let row: String?
    let atOrigin: Bool
    let proxy: ScrollViewProxy

    @State private var band = Band(insetTop: 0, height: 0, offset: 0)
    @State private var selection: CGRect?
    /// Where the selection is still owed a place; nil once it has one, and the pointer owns it.
    @State private var target: Target?
    @State private var originControl = ScrollOriginControl()
    /// A top landing is held until the measured offset matches AppKit's resting origin.
    @State private var originOwed = false
    @State private var originAttempts = 0
    @State private var originRelease: Task<Void, Never>?

    private struct Band: Equatable {
        var insetTop: CGFloat
        var height: CGFloat
        var offset: CGFloat
    }

    private enum Target {
        /// Anywhere inside the band, by the least movement.
        case band
        /// The band's middle, which needs the row's measured frame to land exactly.
        case middle
    }

    func body(content: Content) -> some View {
        content
            .environment(\.scrollOriginControl, originControl)
            .onScrollGeometryRead(for: Band.self) {
                Band(
                    insetTop: $0.contentInsets.top, height: $0.containerSize.height,
                    offset: $0.contentOffset.y)
            } action: { old, new in
                band = new
                // SwiftUI's anchor cannot reach the inset-adjusted origin; AppKit's bounds can.
                if originOwed {
                    if abs(new.offset + new.insetTop) <= 0.5 || originAttempts >= 4 {
                        releaseOrigin()
                    } else {
                        originAttempts += 1
                        originControl.reset?()
                    }
                }
                // The inset settles after mount and moves the resting offset: restate a landing.
                if old.insetTop != new.insetTop, scroll.kind != .follow {
                    return begin(scroll.kind)
                }
                align()
            }
            .onPreferenceChange(SelectionFrameKey.self) { frame in
                MainActor.assumeIsolated {
                    selection = frame
                    align()
                }
            }
            .onChange(of: scroll) { _, scroll in begin(scroll.kind) }
            // A screen swapped in under an already-set intent never sees the change above.
            .onAppear { begin(scroll.kind) }
            .onDisappear { originRelease?.cancel() }
    }

    private func begin(_ kind: ScrollIntent.Kind) {
        originRelease?.cancel()
        originRelease = nil
        switch kind {
        case .top:
            target = nil
            originOwed = true
            originAttempts = 0
            originControl.reset?()
            // The installer may attach a frame later; let the geometry check settle it.
            originRelease = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                originOwed = false
                originAttempts = 0
            }
        case .follow:
            originOwed = false
            target = .band
            align()
        case .center:
            originOwed = false
            target = .middle
            align()
        }
    }

    private func releaseOrigin() {
        originRelease?.cancel()
        originRelease = nil
        originOwed = false
        originAttempts = 0
    }

    private func align() {
        guard let target, let row else { return }
        // Origin, not the row's top, so the first row's section header stays on screen.
        if atOrigin {
            self.target = nil
            originControl.reset?()
            return
        }
        // The lazy stack dropped the selected row: bring it back by id, then re-check its frame.
        guard let selection else {
            return proxy.scrollTo(row, anchor: target == .middle ? .center : nil)
        }
        // A measured row centres exactly, so there is nothing left to watch for.
        if target == .middle {
            self.target = nil
            return proxy.scrollTo(row, anchor: .center)
        }
        guard
            let edge = SelectionReveal.edge(
                rowTop: selection.minY, rowBottom: selection.maxY, band: band.height)
        else {
            self.target = nil
            return
        }
        proxy.scrollTo(row, anchor: edge == .top ? .top : .bottom)
    }
}

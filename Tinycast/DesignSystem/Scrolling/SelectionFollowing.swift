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

    @State private var band = Band(insetTop: 0, height: 0)
    @State private var selection: CGRect?
    /// True from a `follow` until the selection is in the band; the pointer owns it after that.
    @State private var following = false
    @State private var landingRetry: Task<Void, Never>?

    private struct Band: Equatable {
        var insetTop: CGFloat
        var height: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryRead(for: Band.self) {
                Band(insetTop: $0.contentInsets.top, height: $0.containerSize.height)
            } action: { old, new in
                band = new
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
            .onDisappear { landingRetry?.cancel() }
    }

    private func begin(_ kind: ScrollIntent.Kind) {
        landingRetry?.cancel()
        landingRetry = nil
        switch kind {
        case .top:
            following = false
            proxy.scrollToOrigin()
            // The first call can precede the anchor's layout; restate it before the first frame.
            landingRetry = Task { @MainActor in
                await Task.yield()
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollToOrigin()
            }
        case .follow:
            following = true
            align()
        }
    }

    private func align() {
        guard following, let row else { return }
        // Origin, not the row's top, so the first row's section header stays on screen.
        if atOrigin {
            following = false
            return proxy.scrollToOrigin()
        }
        // The lazy stack dropped the selected row: bring it back by id, then re-check its frame.
        guard let selection else {
            return proxy.scrollTo(row, anchor: nil)
        }
        guard
            let edge = SelectionReveal.edge(
                rowTop: selection.minY, rowBottom: selection.maxY, band: band.height)
        else {
            following = false
            return
        }
        proxy.scrollTo(row, anchor: edge == .top ? .top : .bottom)
    }
}

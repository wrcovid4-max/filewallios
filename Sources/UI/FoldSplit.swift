import SwiftUI

/// iPhone Duo inner display (iOS 27.1): two panes that follow the fold. Elsewhere, the usual layout.
struct FoldSplit<Main: View, Side: View>: View {
    /// On narrow screens: show both stacked, or only the main pane.
    var stacksWhenNarrow = false
    @ViewBuilder var main: Main
    @ViewBuilder var side: Side
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
#if os(iOS)
        if #available(iOS 27.1, *), width == .regular, height == .regular {
            ArrangementView { main } secondary: { side }
                .arrangementViewStyle(.split)
        } else {
            narrow
        }
#else
        narrow
#endif
    }

    @ViewBuilder private var narrow: some View {
        if stacksWhenNarrow {
            VStack(spacing: 16) { main; side }
        } else {
            main
        }
    }
}

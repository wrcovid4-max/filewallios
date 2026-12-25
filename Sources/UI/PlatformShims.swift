import SwiftUI

/// Liquid Glass on iPhone and iPad; standard styles on Vision Pro.
extension View {
    @ViewBuilder func appButton(prominent: Bool = false) -> some View {
#if os(visionOS)
        if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
#else
        if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
#endif
    }

    @ViewBuilder func appPanel(in shape: some Shape) -> some View {
#if os(visionOS)
        background(.regularMaterial, in: shape)
#else
        glassEffect(.regular, in: shape)
#endif
    }

    @ViewBuilder func appStatusBar(hidden: Bool) -> some View {
#if os(visionOS)
        self
#else
        statusBarHidden(hidden)
#endif
    }

    @ViewBuilder func appTranslation(isPresented: Binding<Bool>, text: String) -> some View {
#if os(iOS)
        translationPresentation(isPresented: isPresented, text: text)
#else
        self
#endif
    }
}

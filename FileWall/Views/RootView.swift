import UniformTypeIdentifiers
import SwiftUI
import FileWallKit

/// The app's root. Adaptive: a three-column `NavigationSplitView` on the roomy
/// iPad/Mac canvas (sidebar → grid → **live preview**), and a `TabView` on the
/// iPhone. Because the choice keys off the horizontal size class, iPad Split View
/// / Slide Over (which report a compact width) automatically fall back to the
/// phone layout — no separate multitasking handling needed.
struct RootView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    @AppStorage(Pref.appearance) private var appearanceRaw = Appearance.system.rawValue
    @AppStorage(Pref.allowScreenshots) private var allowScreenshots = false

    private var appearance: Appearance { Appearance(rawValue: appearanceRaw) ?? .system }

    var body: some View {
        adaptiveContent
            // Match Android's app-wide idle timer: every user interaction while the
            // hidden vault is open restarts the inactivity countdown. Simultaneous
            // recognition keeps buttons, scrolling and navigation fully interactive.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in app.noteActivity() }
            )
            .preferredColorScheme(appearance.colorScheme)
            .languageSelection()
            .overlay { screenObscuringOverlay }
             .onReceive(NotificationCenter.default.publisher(for: VaultStore.didMutateNotification).receive(on: DispatchQueue.main)) { _ in
                SyncCoordinator.shared.scheduleMutationSync()
            }
            .onChange(of: scenePhase) { phase in
                switch phase {
                case .active:     app.isObscured = shouldObscure(captured: isScreenCaptured); app.noteActivity()
                                  Task { await SyncCoordinator.shared.syncIfDue() }
                case .inactive:   app.isObscured = shouldObscure(captured: true)   // app-switcher snapshot
                case .background: app.isObscured = shouldObscure(captured: true); app.handleBackgrounding()
                @unknown default: break
                }
            }
            .task { VaultService.wipePreviewCache() }
            #if os(iOS)
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                app.isObscured = shouldObscure(captured: isScreenCaptured)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
                if !allowScreenshots { app.showScreenshotAlert = true }
            }
            .alert("Screenshot saved to Photos", isPresented: $app.showScreenshotAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("iOS can’t block screenshots. A picture of what was on screen now exists in your photo library.")
            }
            #endif
    }

    @ViewBuilder
    private var adaptiveContent: some View {
        #if os(iOS)
        if horizontalSizeClass == .regular {
            SplitRootView()          // iPad full-screen / large canvas
        } else {
            phoneTabs                // iPhone, or iPad multitasking (compact width)
        }
        #else
        SplitRootView()             // macOS: always the big-canvas layout
        #endif
    }

    private var phoneTabs: some View {
        TabView {
            NavigationStack { VaultGridView(side: .standard) }
                .tabItem { Label("Vault", systemImage: "lock.rectangle.stack") }

            NavigationStack { HiddenView() }
                .tabItem { Label("Hidden", systemImage: "eye.slash") }

            NavigationStack { ConvertLandingView() }
                .tabItem { Label("Convert", systemImage: "arrow.triangle.2.circlepath") }

            NavigationStack { SecurityView() }
                .tabItem { Label("Security", systemImage: "shield.lefthalf.filled") }
        }
    }

    @ViewBuilder
    private var screenObscuringOverlay: some View {
        if app.isObscured {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
            }
            .ignoresSafeArea()
            .transition(.opacity)
        }
    }

    /// Obscure the screen only when the user hasn't opted to allow screenshots.
    private func shouldObscure(captured: Bool) -> Bool {
        allowScreenshots ? false : captured
    }

    private var isScreenCaptured: Bool {
        #if os(iOS)
        UIScreen.main.isCaptured
        #else
        false
        #endif
    }
}

/// Standalone converter, matching Android's dedicated Convert tab. The selected
/// document stays security-scoped while the conversion sheet reads it; converted
/// output is saved back into the standard encrypted vault.
struct ConvertLandingView: View {
    @State private var showPicker = false
    @State private var showConverter = false
    @State private var selectedURL: URL?
    @State private var hasSecurityScope = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "arrow.triangle.2.circlepath.circle")
                .font(.system(size: 58))
                .foregroundStyle(.tint)
            Text("Convert files")
                .font(.title2.weight(.semibold))
            Text("Extract text from PDFs, Word and PowerPoint files, or create a PDF from supported text documents. Conversions run on this device and are saved to your vault.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Button {
                showPicker = true
            } label: {
                Label("Choose a file", systemImage: "doc.badge.plus")
                    .frame(minWidth: 180)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Convert")
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.data],
                      allowsMultipleSelection: false) { result in
            guard case .success(let url) = result else { return }
            hasSecurityScope = url.startAccessingSecurityScopedResource()
            selectedURL = url
            showConverter = true
        }
        .sheet(isPresented: $showConverter, onDismiss: releaseSelectedFile) {
            if let selectedURL {
                ConvertView(sourceURL: selectedURL, folderID: nil, side: .standard)
            }
        }
    }

    private func releaseSelectedFile() {
        if hasSecurityScope, let selectedURL {
            selectedURL.stopAccessingSecurityScopedResource()
        }
        hasSecurityScope = false
        selectedURL = nil
    }
}


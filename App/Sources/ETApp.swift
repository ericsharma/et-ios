import SwiftUI

@main
struct ETApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            root
                .environment(model)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { model.receive($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            model.scenePhaseChanged(phase)
        }
    }

    /// A debug build launched with `--review <file.json>` shows only that
    /// review page, for layout checks (`DebugReview`).
    @ViewBuilder private var root: some View {
        #if DEBUG
        if let review = DebugReview(CommandLine.arguments) { review } else { RootView() }
        #else
        RootView()
        #endif
    }
}

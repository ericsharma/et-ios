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
    /// review page, `--board <file.json>` only that Board, `--changes
    /// <file.json>` only an agent's Changes, `--logbook-search <file.json>`
    /// only the Logbook's Archive, for layout checks (`DebugReview`,
    /// `DebugBoard`, `DebugChanges`, `DebugLogbookSearch`).
    @ViewBuilder private var root: some View {
        #if DEBUG
        if let review = DebugReview(CommandLine.arguments) {
            review
        } else if let board = DebugBoard(CommandLine.arguments) {
            board
        } else if let changes = DebugChanges(CommandLine.arguments) {
            changes
        } else if let logbook = DebugLogbookSearch(CommandLine.arguments) {
            logbook
        } else if let opinion = DebugSecondOpinion(CommandLine.arguments) {
            opinion
        } else if let watches = DebugWatches(CommandLine.arguments) {
            watches
        } else {
            RootView()
        }
        #else
        RootView()
        #endif
    }
}

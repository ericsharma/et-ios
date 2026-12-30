import Combine
import ETCore
import Sparkle
import SwiftUI

/// Updates of E.T. for Mac with Sparkle 2 (plans/007), from the appcast this
/// build names (SUFeedURL) and signed with the owner's key (SUPublicEDKey).
/// Without both no updater exists, not even at launch (plans/007 STOP): the
/// owner names the appcast and makes the key first.
@MainActor @Observable
final class Updates {
    static let shared = Updates()

    /// Why this build has no updates; nil: it has.
    let unavailable: String?
    /// Sparkle can check now (not while a check runs).
    private(set) var canCheck = false
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var watch: AnyCancellable?

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        unavailable = UpdateFeed.problem(feed: info["SUFeedURL"] as? String, publicKey: info["SUPublicEDKey"] as? String)
        guard unavailable == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        watch = controller.updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main).sink { [weak self] can in
            MainActor.assumeIsolated { self?.canCheck = can }
        }
    }

    /// Settings → Check for Updates….
    func check() {
        controller?.checkForUpdates(nil)
    }
}

/// Settings → About: Check for Updates…, or why there are none.
struct UpdatesRow: View {
    @State private var updates = Updates.shared

    var body: some View {
        VStack(spacing: 4) {
            Button("Check for Updates…") { updates.check() }
                .disabled(!updates.canCheck)
            if let why = updates.unavailable {
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

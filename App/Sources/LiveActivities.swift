import ActivityKit
import Foundation

/// The push-to-start token for the Board's Live Activities (PLAN-board T6,
/// §6.1): etd starts an agent's activity with it, and the activity joins
/// its agent's broadcast channel. It goes into the device file next to the
/// alert token (`SessionController.registerPushToken`).
@MainActor
final class LiveActivities {
    static let shared = LiveActivities()

    /// Hex push-to-start token, once iOS hands it out.
    private var startToken: String?
    private let authorization = ActivityAuthorizationInfo()
    /// Settings → E.T. → Live Activities.
    private lazy var enabled = authorization.areActivitiesEnabled
    private var started = false

    /// Called when `token` changes (a new token, or Live Activities turned
    /// on or off): the device file needs writing again.
    var onChange: ((String?) -> Void)?

    /// What the device file gets: nil with no token or Live Activities off
    /// (that phone gets no Live Activities).
    var token: String? { enabled ? startToken : nil }

    /// From launch on: iOS can hand out a new token at any time.
    func start() {
        guard !started else { return }
        started = true
        if let data = Activity<BoardAgentAttributes>.pushToStartToken { startToken = Self.hex(data) }
        Task {
            for await data in Activity<BoardAgentAttributes>.pushToStartTokenUpdates {
                let hex = Self.hex(data)
                guard hex != startToken else { continue }
                startToken = hex
                onChange?(token)
            }
        }
        Task {
            for await on in authorization.activityEnablementUpdates {
                guard on != enabled else { continue }
                enabled = on
                onChange?(token)
            }
        }
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

import BackgroundTasks
import Observation

/// Keeps the Board widget fresh with the app closed (PLAN-board T6): iOS
/// wakes the app now and then (20 min at the earliest; iOS picks when), it
/// connects, reads the overview, and lets go again. Also the ⋯ button's
/// count.
@MainActor @Observable
final class BoardRefresh {
    static let shared = BoardRefresh()
    static let taskID = "xyz.ericsharma.et.board-refresh"

    /// Open tasks for you at the last read; nil: not read yet.
    var forYou: Int?
    /// Set by AppModel: connects if needed and returns the Board's machine.
    @ObservationIgnored var wake: (() async -> IrohHost?)?
    /// Set by AppModel: closes the connection again if the app is still in
    /// the background.
    @ObservationIgnored var sleep: (() -> Void)?

    /// Before the end of launch (AppDelegate).
    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskID, using: .main) { task in
            MainActor.assumeIsolated { BoardRefresh.shared.run(task) }
        }
    }

    /// When the app goes to the background.
    func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 20 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    private func run(_ task: BGTask) {
        schedule()
        nonisolated(unsafe) let task = task
        let work = Task {
            let host = await wake?()
            await BoardModel.updateWidget(host: host)
            sleep?()
            task.setTaskCompleted(success: host != nil)
        }
        task.expirationHandler = { work.cancel() }
    }
}

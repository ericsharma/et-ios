import Foundation
import Observation

/// Work the owner can cancel and start again: the Copilot's runs, a summary
/// read aloud, Tighten (Board #187). A cancelled run ends only when its
/// remote call comes back, and by then a new one may run: only the run that
/// is still current clears the state. Else the old run's end hid the new
/// one's spinner and Cancel, and a third could start next to it.
@MainActor @Observable
public final class CurrentRun {
    public private(set) var isRunning = false
    /// When the current run started, if it shows its time.
    public private(set) var started: Date?
    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private var runs = ConnectRuns()

    public init() {}

    /// Runs `body` as the current run; a run before it is cancelled.
    /// `timed`: `started` is set, for a spinner with seconds.
    public func start(timed: Bool = true, _ body: @escaping @MainActor () async -> Void) {
        task?.cancel()
        let run = runs.start()
        isRunning = true
        started = timed ? Date() : nil
        task = Task { [weak self] in
            await body()
            guard let self, runs.isCurrent(run) else { return }
            clear()
        }
    }

    /// Cancels the current run; its end changes nothing from now on.
    public func cancel() {
        task?.cancel()
        runs.stop()
        clear()
    }

    private func clear() {
        task = nil
        isRunning = false
        started = nil
    }
}

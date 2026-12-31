import ETCore
import UIKit
import UserNotifications

/// Push notifications: a machine with `ETD_NOTIFY_COMMAND` (the owner's
/// et-notify, nixos-config) sends them to APNs with the owner's key, for
/// the devices in ~/.config/et/devices, where `SessionController` writes
/// this one's token through etd. No gateway yet (docs/PLAN-iroh.md §10.3).
@MainActor @Observable
final class Push: NSObject {
    static let shared = Push()

    /// Hex APNs token, once iOS hands it out.
    private(set) var token: String?
    /// A manymux session from a tapped notification; the session opens it.
    var pendingManymux: ManymuxTarget?

    /// `"manymux": {"machine": …, "session": …}` in a push (et-notify
    /// --manymux). `machine` is the network's name for the machine (the
    /// hub's own sessions carry the hub's name); SessionController maps it.
    struct ManymuxTarget: Equatable, Sendable {
        var machine: String
        var session: String
    }

    /// What a tapped notification points at (sent by et-notify).
    struct OpenRequest {
        var server: UUID?
        /// A Board push's Confirm, task or the Board; else its session. Nil:
        /// it names nothing.
        var route: AppRoute?
    }

    /// A Board push in category `review` (PLAN-autopilot §3.6): Accept, or
    /// Revise with typed text, without opening the app.
    static let reviewCategory = "review"
    /// A Board push in category `confirm` (PLAN-autopilot §4.1): an
    /// owner-only change a shell asked for; Confirm or Deny without opening.
    static let confirmCategory = "confirm"

    /// An agent's push in category `ask-yes` (Yes, Reply) or `ask` (Reply):
    /// it carries the question's id (`"ask"`), docs/PLAN-focus.md §3.4.
    static let askYesCategory = "ask-yes"
    static let askCategory = "ask"

    /// Yes or Reply on an agent's push.
    struct Answer: Sendable {
        var target: ManymuxTarget
        var askID: String
        var text: String
    }

    /// Set by AppModel: sends the answer.
    var onAnswer: ((Answer) -> Void)? {
        didSet {
            if let onAnswer, let answer = pendingAnswer {
                pendingAnswer = nil
                onAnswer(answer)
            }
        }
    }
    private var pendingAnswer: Answer?

    func answer(_ answer: Answer) {
        Push.trace("answer to \(answer.target.machine)/\(answer.target.session) handler=\(onAnswer != nil)")
        if let onAnswer { onAnswer(answer) } else { pendingAnswer = answer }
    }

    /// The answer in a push's button; nil for a tap.
    nonisolated static func answer(for response: UNNotificationResponse) -> Answer? {
        let info = response.notification.request.content.userInfo
        guard let askID = info["ask"] as? String,
              case .session(let machine, let session)? = AppRoute(push: info) else { return nil }
        let target = ManymuxTarget(machine: machine, session: session)
        switch response.actionIdentifier {
        case "yes": return Answer(target: target, askID: askID, text: "Yes")
        case "reply":
            guard let text = (response as? UNTextInputNotificationResponse)?.userText else { return nil }
            return Answer(target: target, askID: askID, text: text)
        default: return nil
        }
    }

    /// An answer that did not arrive: a tap opens the session.
    func answerFailed(_ answer: Answer, _ why: String) {
        let content = UNMutableNotificationContent()
        content.title = "“\(answer.text.prefix(40))” not sent to \(answer.target.session)"
        content.body = why
        content.userInfo = ["manymux": ["machine": answer.target.machine, "session": answer.target.session]]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// An action on a push: the Board op to send, and what it is ("Accept
    /// #12", "Confirm #3") for the log and a failure notice.
    struct BoardAction: Sendable {
        var op: BoardOp
        var what: String
    }

    /// Set by AppModel: sends the Board op for an action on a push.
    var onBoardAction: ((BoardAction) -> Void)? {
        didSet {
            if let onBoardAction, let action = pendingAction {
                pendingAction = nil
                onBoardAction(action)
            }
        }
    }
    private var pendingAction: BoardAction?

    func boardAction(_ action: BoardAction) {
        Push.trace("board action \(action.what) handler=\(onBoardAction != nil)")
        if let onBoardAction { onBoardAction(action) } else { pendingAction = action }
    }

    /// The Board op for Accept / Revise on a review push (`"task": N`) or
    /// Confirm / Deny on a confirm push (`"confirm": N`); nil for a tap.
    nonisolated static func boardAction(for response: UNNotificationResponse) -> BoardAction? {
        let info = response.notification.request.content.userInfo
        let task = (info["task"] as? NSNumber)?.uint32Value
        let confirm = (info["confirm"] as? NSNumber)?.uint32Value
        switch response.actionIdentifier {
        case "accept":
            guard let task else { return nil }
            return BoardAction(op: .change(task, .accept(tip: nil)), what: "Accept #\(task)")
        case "revise":
            guard let task, let text = (response as? UNTextInputNotificationResponse)?.userText else { return nil }
            return BoardAction(op: .change(task, .revise(text, tip: nil)), what: "Revise #\(task)")
        case "confirm", "deny":
            guard let confirm else { return nil }
            let yes = response.actionIdentifier == "confirm"
            let shown = BoardConfirm.what(push: response.notification.request.content.body)
            return BoardAction(op: .confirm(confirm, yes: yes, what: shown, text: nil), what: "\(yes ? "Confirm" : "Deny") #\(confirm)")
        default:
            return nil
        }
    }

    /// A push action that failed (expired, already answered, not
    /// connected): said in a notification, since no screen is open.
    func actionFailed(_ action: BoardAction, _ why: String) {
        let content = UNMutableNotificationContent()
        content.title = "\(action.what) failed"
        content.body = why
        // The typed note is not lost (Board #214): it is said here, and the
        // task page's reply field starts with it.
        if case .change(let task, .revise(let note, _)) = action.op {
            KeptReply.keep(note, task: task)
            content.body += "\n\nYour note is kept on task #\(task): \(note)"
        }
        // A tap opens its task or Confirm on the Board.
        switch action.op {
        case .change(let task, _): content.userInfo = ["kind": "board", "task": task]
        case .confirm(let id, _, _, _): content.userInfo = ["kind": "board", "confirm": id]
        default: content.userInfo = ["kind": "board"]
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Set by AppModel; until then a tap is kept in `pendingOpen`.
    var onOpen: ((OpenRequest) -> Void)? {
        didSet {
            if let onOpen, let request = pendingOpen {
                pendingOpen = nil
                onOpen(request)
            }
        }
    }
    private var pendingOpen: OpenRequest?

    func open(_ request: OpenRequest) {
        Push.trace("open " + (request.route.map { $0.url.absoluteString } ?? "nothing") + " handler=\(onOpen != nil)")
        if let onOpen { onOpen(request) } else { pendingOpen = request }
    }

    /// The notification payload → what to open.
    nonisolated static func request(from info: [AnyHashable: Any]) -> OpenRequest {
        OpenRequest(server: (info["server"] as? String).flatMap(UUID.init(uuidString:)), route: AppRoute(push: info))
    }

    /// Sandbox for Xcode builds, production for TestFlight / App Store.
    static var environment: String {
        #if DEBUG
        "development"
        #else
        "production"
        #endif
    }

    /// Notification steps, kept across launches (the tap that launches the
    /// app happens before anything else can log). Shown in the debug log.
    static func trace(_ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        var lines = UserDefaults.standard.stringArray(forKey: "pushTrace") ?? []
        lines.append("\(stamp) \(line)")
        UserDefaults.standard.set(Array(lines.suffix(30)), forKey: "pushTrace")
    }

    static var traceLines: [String] { UserDefaults.standard.stringArray(forKey: "pushTrace") ?? [] }

    /// Must run before launch finishes, or a tap that launches the app is
    /// not delivered to us.
    func becomeDelegate() {
        UNUserNotificationCenter.current().delegate = self
        let accept = UNNotificationAction(identifier: "accept", title: "Accept", options: [.authenticationRequired])
        let revise = UNTextInputNotificationAction(identifier: "revise", title: "Revise", options: [.authenticationRequired],
                                                   textInputButtonTitle: "Send", textInputPlaceholder: "What to change")
        let confirm = UNNotificationAction(identifier: "confirm", title: "Confirm", options: [.authenticationRequired])
        let deny = UNNotificationAction(identifier: "deny", title: "Deny", options: [.authenticationRequired])
        let yes = UNNotificationAction(identifier: "yes", title: "Yes", options: [.authenticationRequired])
        let reply = UNTextInputNotificationAction(identifier: "reply", title: "Reply", options: [.authenticationRequired],
                                                  textInputButtonTitle: "Send", textInputPlaceholder: "Your answer")
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: Push.askYesCategory, actions: [yes, reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: Push.askCategory, actions: [reply], intentIdentifiers: []),
            UNNotificationCategory(identifier: Push.reviewCategory, actions: [accept, revise], intentIdentifiers: []),
            UNNotificationCategory(identifier: Push.confirmCategory, actions: [confirm, deny], intentIdentifiers: []),
        ])
    }

    func register() {
        Task {
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            if granted { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    func didRegister(token data: Data) {
        token = data.map { String(format: "%02x", $0) }.joined()
    }
}

extension Push: UNUserNotificationCenterDelegate {
    // Completion-handler versions on purpose: with the `async` versions the
    // completion runs on a Swift concurrency thread, and UIKit aborts
    // (main-thread assertion) when the user taps a notification.

    /// E.T. is open: trigkey normally skips the push then; if one arrives
    /// anyway, show it.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        let request = Push.request(from: info)
        nonisolated(unsafe) let done = completionHandler
        // Accept / Revise on a review push, Confirm / Deny on a confirm
        // push: no window to open.
        if let action = Push.boardAction(for: response) {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Push.shared.boardAction(action) }
                done()
            }
            return
        }
        if let answer = Push.answer(for: response) {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Push.shared.answer(answer) }
                done()
            }
            return
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                Push.trace("didReceive tap")
                Push.shared.open(request)
            }
            done()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let fromPush = launchOptions?[.remoteNotification] != nil
        MainActor.assumeIsolated {
            Push.trace("launch fromNotification=\(fromPush)" + (application.applicationState == .background ? " background" : ""))
            // A tap is delivered to `didReceive` (the delegate is set before
            // launch finishes). The push in the launch options is not opened:
            // each push has `content-available`, so it is also there when iOS
            // starts the app in the background for it, with no tap (Board #173).
            Push.shared.becomeDelegate()
        }
        return true
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        MainActor.assumeIsolated {
            #if DEBUG
            // A layout check of one review page or Board asks for no permission.
            if ["--review", "--board", "--changes", "--logbook-search", "--second-opinion", "--watch"].contains(where: CommandLine.arguments.contains) {
                return
            }
            #endif
            Push.shared.register()
            WidgetRefresh.shared.register()
        }
        return true
    }

    /// Every push of et-notify asks for this (`content-available`): the widget
    /// gets the news with the app closed. With the app open, Home has them.
    func application(_ application: UIApplication, didReceiveRemoteNotification info: [AnyHashable: Any],
                     fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        guard application.applicationState == .background else { return done(.noData) }
        WidgetRefresh.shared.refresh(question: info["ask"] as? String) { done($0 ? .newData : .failed) }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MainActor.assumeIsolated { Push.shared.didRegister(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("push registration failed: \(error)")
    }
}

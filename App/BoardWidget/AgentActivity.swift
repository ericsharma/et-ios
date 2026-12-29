import ActivityKit
import SwiftUI
import WidgetKit

/// A working agent on the Lock Screen and in the Dynamic Island (PLAN-board
/// T6, §6.1): its state, its task and how long it has been in that state.
/// etd starts, updates and ends it by push; a tap opens the agent's session.
struct AgentActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BoardAgentAttributes.self) { context in
            AgentLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(context.state.state == "needs-you" ? Color.orange.opacity(0.35) : nil)
                .activitySystemActionForegroundColor(.primary)
                .widgetURL(context.attributes.openURL)
        } dynamicIsland: { context in
            let look = AgentLook(context.state.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(look.label, systemImage: look.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(look.color)
                        .lineLimit(1)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ElapsedText(since: context.state.sinceDate)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(look.loud ? look.color : .secondary)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.attributes.agent).font(.headline.monospaced()).lineLimit(1)
                        TaskLine(task: context.state.task, project: context.attributes.project)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: look.symbol).foregroundStyle(look.color)
            } compactTrailing: {
                ElapsedText(since: context.state.sinceDate)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(look.color)
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: look.symbol).foregroundStyle(look.color)
            }
            .keylineTint(look.color)
            .widgetURL(context.attributes.openURL)
        }
    }
}

/// The Lock Screen banner.
struct AgentLockScreenView: View {
    let attributes: BoardAgentAttributes
    let state: BoardAgentAttributes.ContentState

    var body: some View {
        let look = AgentLook(state.state)
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: look.symbol)
                .font(.title2)
                .foregroundStyle(look.color)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(attributes.agent).font(.headline.monospaced()).lineLimit(1)
                    Spacer(minLength: 8)
                    ElapsedText(since: state.sinceDate)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 72, alignment: .trailing)
                }
                StateBadge(look: look)
                TaskLine(task: state.task, project: attributes.project)
            }
        }
        .padding(14)
    }
}

/// How a state looks: `needs-you` is the loud one.
struct AgentLook {
    let label: String
    let symbol: String
    let color: Color
    let loud: Bool

    init(_ state: String) {
        loud = state == "needs-you"
        switch state {
        case "working": (label, symbol, color) = ("Working", "bolt.fill", .green)
        case "needs-you": (label, symbol, color) = ("Needs you", "hand.raised.fill", .orange)
        case "failed": (label, symbol, color) = ("Stopped by an error", "exclamationmark.triangle.fill", .red)
        case "done": (label, symbol, color) = ("Done", "checkmark.circle.fill", .blue)
        case "idle": (label, symbol, color) = ("Idle", "moon.zzz.fill", .gray)
        case "gone": (label, symbol, color) = ("Gone", "xmark.circle.fill", .gray)
        default: (label, symbol, color) = (state.capitalized, "circle.fill", .gray)
        }
    }
}

private struct StateBadge: View {
    let look: AgentLook

    var body: some View {
        if look.loud {
            Label(look.label, systemImage: look.symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(look.color, in: Capsule())
        } else {
            Text(look.label).font(.subheadline.weight(.semibold)).foregroundStyle(look.color)
        }
    }
}

private struct TaskLine: View {
    let task: String
    let project: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(task.isEmpty ? "No task" : task)
                .font(.subheadline)
                .foregroundStyle(task.isEmpty ? .secondary : .primary)
                .lineLimit(2)
            if !project.isEmpty {
                Text(project).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// Time in the state, counting up (`since` is the machine's clock: never
/// ahead of now).
private struct ElapsedText: View {
    let since: Date

    var body: some View {
        Text(timerInterval: min(since, .now)...Date.distantFuture, countsDown: false)
            .multilineTextAlignment(.trailing)
    }
}

#if DEBUG
#Preview("Lock Screen", as: .content, using: BoardAgentAttributes.preview) {
    AgentActivityWidget()
} contentStates: {
    BoardAgentAttributes.ContentState(state: "working", task: "#26 PLAN-board T6: Live Activity per working agent", since: Int(Date.now.timeIntervalSince1970) - 754)
    BoardAgentAttributes.ContentState(state: "needs-you", task: "#26 PLAN-board T6: Live Activity per working agent", since: Int(Date.now.timeIntervalSince1970) - 42)
    BoardAgentAttributes.ContentState(state: "done", task: "", since: Int(Date.now.timeIntervalSince1970) - 3700)
}

extension BoardAgentAttributes {
    static let preview = BoardAgentAttributes(agent: "trigkey/task-26", machine: "trigkey", session: "task-26", project: "et-ios")
}
#endif

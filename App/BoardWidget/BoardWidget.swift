import SwiftUI
import WidgetKit

/// The Board's "For you" on the Home Screen and Lock Screen (PLAN-board
/// T6). It shows the app's last snapshot: the app refreshes it when it
/// runs; the widget never connects to a machine itself. The Live Activity
/// per working agent comes by push (`AgentActivityWidget`).
@main
struct ETWidgets: WidgetBundle {
    var body: some Widget {
        BoardWidget()
        AgentActivityWidget()
    }
}

struct BoardWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: BoardSnapshot.widgetKind, provider: Provider()) { entry in
            BoardWidgetView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(BoardSnapshot.openURL)
        }
        .configurationDisplayName("For you")
        .description("The Board's tasks that wait on you.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct Entry: TimelineEntry {
    var date: Date
    var snapshot: BoardSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: .now, snapshot: BoardSnapshot(updated: .now, forYou: [
            .init(id: 1, title: "Test the new build", project: "et-ios"),
            .init(id: 2, title: "Approve the deploy", project: "nixos-config"),
        ], unread: 1, working: 2))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: .now, snapshot: BoardSnapshot.load()))
    }

    /// One entry; the app reloads the timeline when the Board changes.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now, snapshot: BoardSnapshot.load())], policy: .never))
    }
}

struct BoardWidgetView: View {
    let snapshot: BoardSnapshot?
    @Environment(\.widgetFamily) private var family

    private var count: Int { snapshot?.forYou.count ?? 0 }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: 0) { Text("E.T.") } currentValueLabel: { Text("\(count)") }
                .gaugeStyle(.accessoryCircularCapacity)
        case .accessoryInline:
            Text(count == 0 ? "Nothing for you" : "\(count) for you")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("\(count) for you").font(.headline)
                ForEach((snapshot?.forYou ?? []).prefix(2)) { Text($0.title).font(.caption).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            home
        }
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(count)").font(.system(.largeTitle, design: .rounded).weight(.bold))
                Text("for you").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            }
            if let snapshot {
                if snapshot.forYou.isEmpty {
                    Text("Nothing waits on you").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(snapshot.forYou.prefix(family == .systemSmall ? 2 : 3)) { item in
                    Text(item.title).font(.caption).lineLimit(family == .systemSmall ? 2 : 1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    if let review = snapshot.review, review > 0 { Label("\(review)", systemImage: "checkmark.seal.fill") }
                    if snapshot.working > 0 { Label("\(snapshot.working)", systemImage: "bolt.fill") }
                    if snapshot.unread > 0 { Label("\(snapshot.unread)", systemImage: "text.bubble.fill") }
                    Spacer()
                    Text(snapshot.updated, style: .relative)
                }
                .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Open E.T. to load the Board").font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

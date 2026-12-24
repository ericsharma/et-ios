import ETCore
import SwiftUI
import WidgetKit

@main
struct ETWidgets: WidgetBundle {
    var body: some Widget {
        HomeWidget()
        AgentActivityWidget()
    }
}

/// Who waits for you, on the Home Screen and the Lock Screen: the top of Home
/// (docs/PLAN-focus.md §3.1), as the app last saw it. The widget never
/// connects to a machine; `WidgetRefresh` keeps it fresh with the app closed.
struct HomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: HomeSnapshot.widgetKind, provider: Provider()) { entry in
            HomeWidgetView(snapshot: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(entry.snapshot?.url ?? HomeSnapshot.home)
        }
        .configurationDisplayName("Who waits for you")
        .description("The agents that wait for your answer first, then the ones at work.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct Entry: TimelineEntry {
    var date: Date
    var snapshot: HomeSnapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, snapshot: .example) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Entry(date: .now, snapshot: HomeSnapshot.load()?.at(.now)))
    }

    /// Now, and when something no longer waits. The app reloads it with news.
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let (now, all) = (Date.now, HomeSnapshot.load())
        let times = [now] + (all?.changes(after: now) ?? [])
        completion(Timeline(entries: times.map { Entry(date: $0, snapshot: all?.at($0)) }, policy: .never))
    }
}

struct HomeWidgetView: View {
    let snapshot: HomeSnapshot?
    @Environment(\.widgetFamily) private var family

    private var waiting: [HomeSnapshot.Item] { snapshot?.items.filter(\.kind.waits) ?? [] }

    var body: some View {
        switch family {
        case .accessoryCircular: circle
        case .accessoryInline: line
        case .accessoryRectangular: rectangle
        default: list
        }
    }

    // MARK: - Home Screen

    private var list: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(snapshot?.headline ?? "E.T.")
                    .font(family == .systemSmall ? .headline : .title3.weight(.bold))
                    .foregroundStyle(waiting.isEmpty ? Color.primary : .orange)
                    .widgetAccentable()
                    .lineLimit(1).minimumScaleFactor(0.7)
                if family != .systemSmall {
                    Spacer(minLength: 8)
                    foot
                }
            }
            if let snapshot, !snapshot.items.isEmpty {
                ViewThatFits(in: .vertical) {
                    ForEach(Array(tries.enumerated()), id: \.offset) { rows($1.rows, lines: $1.lines) }
                }
            } else {
                Text(snapshot == nil ? "Open E.T. to see your agents here." : "No agent waits, works or has just finished.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if family == .systemSmall { foot }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The best first: everything that waits, with its question, and as many
    /// of the others as there is room for; else fewer rows.
    private var tries: [(rows: Int, lines: Int)] {
        let most = min(family == .systemLarge ? 7 : 3, snapshot?.items.count ?? 0)
        guard most > 0 else { return [] }
        let asks = max(1, min(waiting.count, most))
        var tries: [(rows: Int, lines: Int)] = []
        for lines in [4, 3, 2] {
            for rows in (asks...most).reversed() { tries.append((rows, lines)) }
        }
        for rows in (1...asks).reversed() { tries += [(rows, 2), (rows, 1)] }
        return tries + [(1, 0)]
    }

    private func rows(_ most: Int, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 6) {
            ForEach((snapshot?.items ?? []).prefix(most)) { item in
                // In the small widget a tap goes to the whole widget's link.
                Link(destination: item.url) {
                    ItemRow(item: item, lines: item.kind.waits ? lines : min(lines, 1), small: family == .systemSmall)
                }
            }
        }
    }

    /// The Board's tasks, and how old all this is.
    private var foot: some View {
        HStack(spacing: 8) {
            if let snapshot {
                if snapshot.tasks > 0 {
                    Link(destination: HomeSnapshot.board) { Label("\(snapshot.tasks)", systemImage: "checklist") }
                        .accessibilityLabel("\(snapshot.tasks) Board tasks for you")
                }
                // "5 min. ago"; it counts on by itself.
                Text(.currentDate, format: .reference(to: snapshot.updated, allowedFields: [.day, .hour, .minute], maxFieldCount: 1,
                                                      thresholdField: .year))
                    .lineLimit(1)
                    .multilineTextAlignment(family == .systemSmall ? .leading : .trailing)
            }
        }
        .font(.caption2).foregroundStyle(Color.secondary)
    }

    // MARK: - Lock Screen

    private var circle: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: waiting.isEmpty ? "checkmark" : AgentLook(HomeSnapshot.Item.Kind.asks).symbol).font(.caption2)
                Text("\(waiting.count)").font(.system(.title2, design: .rounded).weight(.bold)).widgetAccentable()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot?.headline ?? "E.T.")
    }

    private var line: some View {
        Label(waiting.count == 1 ? "\(waiting[0].title) waits" : snapshot?.headline ?? "E.T.",
              systemImage: waiting.isEmpty ? "checkmark" : AgentLook(HomeSnapshot.Item.Kind.asks).symbol)
    }

    private var rectangle: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(waiting.count == 1 ? waiting[0].title : snapshot?.headline ?? "E.T.").font(.headline).widgetAccentable().lineLimit(1)
            if waiting.count == 1 {
                Text(waiting[0].text ?? "").font(.caption).lineLimit(2).privacySensitive()
            } else {
                ForEach((waiting.isEmpty ? snapshot?.items ?? [] : waiting).prefix(2)) { Text($0.title).font(.caption).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row: what it is, where it runs, and its question or last words. Plain
/// colors: `.primary` in a `Link` is the tint.
private struct ItemRow: View {
    let item: HomeSnapshot.Item
    let lines: Int
    let small: Bool

    var body: some View {
        let look = AgentLook(item.kind)
        let color = item.kind.waits ? Color.primary : Color.secondary
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: look.symbol).font(.caption2).foregroundStyle(look.color).frame(width: 14)
                .accessibilityLabel(look.label)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title).font(small ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(color).lineLimit(1).layoutPriority(1)
                    if !small, let place = item.place {
                        Spacer(minLength: 4)
                        Text(place).font(.caption2).foregroundStyle(Color.secondary).lineLimit(1)
                    }
                }
                if lines > 0, let text = item.text {
                    Text(text).font(.caption).foregroundStyle(color).lineLimit(lines).privacySensitive()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension AgentLook {
    /// The Live Activity's look of the same state.
    init(_ kind: HomeSnapshot.Item.Kind) {
        switch kind {
        case .confirm, .asks, .review: self.init("needs-you")
        case .working: self.init("working")
        case .done: self.init("done")
        }
    }
}

extension HomeSnapshot {
    /// In the widget gallery.
    static let example = HomeSnapshot(updated: .now, items: [
        Item(id: "a", kind: .asks, title: "App icon sizes", text: "The large icon has no dark version. Shall I make one?", place: "et-ios on mac-mini"),
        Item(id: "b", kind: .working, title: "Update the packages", place: "nixos-config on trigkey"),
        Item(id: "c", kind: .done, title: "Fix the login test", text: "The test is green again. Pushed.", place: "etd on gmktec"),
    ], tasks: 1)
}

#if DEBUG
#Preview("Medium", as: .systemMedium) { HomeWidget() } timeline: { Entry(date: .now, snapshot: .example) }
#Preview("Small", as: .systemSmall) { HomeWidget() } timeline: { Entry(date: .now, snapshot: .example) }
#Preview("Large", as: .systemLarge) { HomeWidget() } timeline: { Entry(date: .now, snapshot: .example) }
#endif

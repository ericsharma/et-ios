import AVFoundation
import ETCore
import SwiftUI

/// "Since you left" (Board #351): by project, the questions that wait first,
/// then failed checks, decisions and delivered work since the owner last read
/// that project on any device. A tap opens the task, its changes or the
/// session. Mark Read moves the project's position to its newest news, for
/// every device; questions stay until they are answered.
struct CatchUpView: View {
    @Environment(\.dismiss) private var dismiss
    let feed: CatchUpFeed
    /// A task, its changes or a session.
    let open: (AppRoute) -> Void
    @State private var voice = BriefingVoice.shared

    var body: some View {
        NavigationStack {
            List {
                Section { status }
                if feed.groups.isEmpty, feed.loaded != nil {
                    Section {
                        Text("Nothing new since you left. Questions stay here until they are answered.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(feed.groups) { group in
                    Section {
                        ForEach(group.items) { item in
                            Button {
                                voice.stop()
                                dismiss()
                                open(item.route)
                            } label: {
                                CatchUpItemRow(item: item)
                            }
                            .tint(.primary)
                        }
                        if group.more > 0 {
                            Text("\(group.more) more").font(.subheadline).foregroundStyle(.secondary)
                        }
                        if group.news > 0 {
                            Button("Mark Read", systemImage: "checkmark.circle") { feed.markRead(group) }
                        }
                    } header: {
                        Text(group.project.isEmpty ? "No project" : group.project)
                    } footer: {
                        Text(since(group))
                    }
                }
            }
            .navigationTitle("Since You Left")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        voice.stop()
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        voice.speaking ? voice.stop() : voice.speak(CatchUp.briefing(feed.groups))
                    } label: {
                        Label(voice.speaking ? "Stop" : "Read Aloud", systemImage: voice.speaking ? "stop.fill" : "speaker.wave.2")
                    }
                    .help("A short briefing: the questions first, then each project")
                    Button("Mark All Read", systemImage: "checkmark.circle") { feed.markAllRead() }
                        .disabled(feed.news == 0)
                }
            }
            .refreshable { await feed.refresh(force: true) }
            .task { await feed.refresh() }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 620)
        #endif
    }

    @ViewBuilder private var status: some View {
        if let failure = feed.failure {
            // The list stays as it was, and so does every place.
            Label {
                Text("Not refreshed: \(failure)." + (feed.loaded.map { " As of \($0.formatted(date: .omitted, time: .shortened))." } ?? ""))
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            .font(.subheadline)
        } else if let loaded = feed.loaded {
            Text("Updated \(loaded.formatted(date: .omitted, time: .shortened))").font(.subheadline).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("Asking the Board…").foregroundStyle(.secondary)
            }
        }
        if feed.loaded != nil, !feed.read.shared {
            Text("Read on this device only: the Board's machine needs an etd after 0.0.53 to keep it for the others.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func since(_ group: CatchUp.Group) -> String {
        guard let since = group.since else { return "Never read here: the last 3 days" }
        let date = Date(timeIntervalSince1970: Double(since))
        return "Read up to " + date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

/// One item: what kind, the task or session, what happened, how long ago.
struct CatchUpItemRow: View {
    let item: CatchUp.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(2)
                if !item.detail.isEmpty {
                    Text(item.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            Text(boardAgo(item.at)).font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(word): \(item.title). \(item.detail)")
    }

    private var symbol: String {
        switch item.kind {
        case .question: "questionmark.bubble.fill"
        case .failedCheck: "xmark.octagon.fill"
        case .decision: "checkmark.seal"
        case .delivered: "shippingbox"
        }
    }

    private var color: Color {
        switch item.kind {
        case .question: .orange
        case .failedCheck: .red
        case .decision: .blue
        case .delivered: .green
        }
    }

    private var word: String {
        switch item.kind {
        case .question: "Waits for you"
        case .failedCheck: "Check failed"
        case .decision: "Decided"
        case .delivered: "Delivered"
        }
    }
}

/// Reads the briefing with the device's voice, on the iPhone, the iPad and
/// the Mac. On the iPhone and iPad it is the speaker's voice, which also
/// knows the server's (Speaker).
@MainActor @Observable
final class BriefingVoice: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = BriefingVoice()

    /// The Mac's: the iPhone's and iPad's is the speaker's own.
    private var saying = false
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()

    var speaking: Bool {
        #if os(iOS)
        Speaker.shared.isSpeaking
        #else
        saying
        #endif
    }

    private override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        #if os(iOS)
        Speaker.shared.speak(text)
        #else
        synthesizer.stopSpeaking(at: .immediate)
        saying = true
        synthesizer.speak(AVSpeechUtterance(string: text))
        #endif
    }

    func stop() {
        #if os(iOS)
        if Speaker.shared.isSpeaking { Speaker.shared.stop() }
        #else
        synthesizer.stopSpeaking(at: .immediate)
        saying = false
        #endif
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.saying = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.saying = false }
    }
}

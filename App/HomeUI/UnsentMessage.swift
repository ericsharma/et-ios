import ETCore
import SwiftUI

// A message that did not get to its session (Board #343): its notice over the
// field, or an alert when the field is not on the screen.

/// Over the message field, which has the text too unless the owner changed it.
struct UnsentNotice: View {
    let field: MessageField
    let unsent: MessageField.Unsent
    /// nil: nothing can be sent now.
    let again: (() -> Void)?
    let forget: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Label(unsent.unsure ? "The connection broke while this was sent. Look in the terminal: it can be there already."
                        : "Not sent. Your text is still here.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
                Spacer(minLength: 0)
                Button("Close", systemImage: "xmark.circle.fill", action: forget)
                    .labelStyle(.iconOnly).foregroundStyle(.secondary)
            }
            if field.text != unsent.text {
                Text(unsent.text).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack(spacing: 18) {
                Button(copied ? "Copied" : "Copy") {
                    Clipboard.copy(unsent.text)
                    copied = true
                }
                if let again { Button(unsent.unsure ? "Type it again, without Return" : "Try again", action: again) }
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .onChange(of: unsent) { copied = false }
    }
}

struct LostMessage: Equatable {
    /// Its title.
    let session: String
    let message: MessageField.Unsent
}

extension View {
    /// `isFront`: false in a window behind another one.
    func lostMessageAlert(_ reader: Reader, isFront: Bool = true) -> some View {
        alert(reader.lost.map { $0.message.unsure ? "Did “\($0.session)” get your message?" : "Not sent to “\($0.session)”" } ?? "",
              isPresented: Binding(get: { isFront && reader.lost != nil }, set: { if !$0 { reader.lost = nil } }),
              presenting: reader.lost) { lost in
            Button("Copy the text") { Clipboard.copy(lost.message.text) }
            Button("OK", role: .cancel) {}
        } message: { lost in
            Text("“\(lost.message.text.prefix(160))\(lost.message.text.count > 160 ? "…" : "")”\n\n"
                 + (lost.message.unsure ? "The connection broke while it was sent. " : "")
                 + "The session's message field keeps it.")
        }
    }
}

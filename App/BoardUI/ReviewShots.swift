import ETCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The pictures a delivery brings (Board #449), under what the agent says:
/// each with its device and the commit it was made on, said in orange when
/// that is not the delivered one. A tap shows them full screen, to swipe
/// between; on an iPad and the Mac a "before" stands beside its "after".
struct ReviewShotsSection: View {
    let board: BoardModel
    let id: UInt32
    let shots: [BoardShot]
    /// The delivery's commit; empty: it named none.
    let delivered: String
    @State private var pictures = ShotPictures()
    @State private var shown: ShownPage?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var wide: Bool {
        #if os(iOS)
        sizeClass == .regular
        #else
        true
        #endif
    }

    /// Full screen, a page each: a picture, or a before and its after.
    private var pages: [[Int]] {
        wide ? ReviewShots.rows(shots.map(\.name)) : shots.indices.map { [$0] }
    }

    var body: some View {
        Section {
            // One row, which also holds the full screen: a cover on a
            // Section of a List does not show.
            gallery
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .task(id: shots.map(\.hash)) { await appeared() }
            #if os(iOS)
                .fullScreenCover(item: $shown) { viewer($0) }
            #else
                .sheet(item: $shown) { viewer($0).frame(minWidth: 900, minHeight: 640) }
            #endif
        } header: {
            Text("Pictures (\(shots.count))")
        } footer: {
            Text("The agent's pictures: etd does not look into them. Tap one for full screen.")
        }
    }

    @ViewBuilder private var gallery: some View {
        if wide {
            VStack(spacing: 16) {
                ForEach(ReviewShots.rows(shots.map(\.name)), id: \.self) { row in
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(row, id: \.self) { tile($0, height: 360) }
                    }
                }
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(shots.indices, id: \.self) { tile($0, height: 240) }
                }
            }
        }
    }

    private func appeared() async {
        #if DEBUG
        // `--review-shot N` (with `--review`): page N full screen, for a simulator.
        let args = CommandLine.arguments
        if let at = args.firstIndex(of: "--review-shot"), args.indices.contains(at + 1), let page = Int(args[at + 1]) {
            shown = ShownPage(page: min(page, pages.count - 1))
        }
        #endif
        await pictures.load(shots, task: id, board: board)
    }

    private func viewer(_ start: ShownPage) -> some View {
        ShotViewer(shots: shots, delivered: delivered, pages: pages, pictures: pictures, page: start.page)
    }

    private func tile(_ index: Int, height: CGFloat) -> some View {
        let shot = shots[index]
        let label = ReviewShots.label(name: shot.name, caption: shot.caption, commit: shot.commit, delivered: delivered)
        return Button {
            shown = ShownPage(page: pages.firstIndex { $0.contains(index) } ?? 0)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ShotPicture(shot: shot, pictures: pictures)
                    .frame(maxHeight: height)
                    .frame(maxWidth: wide ? .infinity : nil, alignment: .leading)
                ShotLabel(label: label)
            }
            .frame(maxWidth: wide ? .infinity : 200, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label.caption), \(label.commit)")
    }
}

/// Which page of the viewer to open.
private struct ShownPage: Identifiable {
    let page: Int
    var id: Int { page }
}

/// The caption, and the commit it was made on.
private struct ShotLabel: View {
    let label: ReviewShots.Label

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.caption).font(.caption).lineLimit(2)
            Label(label.commit, systemImage: label.otherCommit ? "exclamationmark.triangle.fill" : "number")
                .font(.caption2)
                .foregroundStyle(label.otherCommit ? .orange : .secondary)
                .lineLimit(2)
        }
    }
}

/// One picture, as large as it fits: while it loads, a box of its shape.
private struct ShotPicture: View {
    let shot: BoardShot
    let pictures: ShotPictures

    private var ratio: CGFloat? {
        shot.width > 0 && shot.height > 0 ? CGFloat(shot.width) / CGFloat(shot.height) : nil
    }

    var body: some View {
        if let image = pictures.images[shot.hash] {
            image.resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(.quaternary.opacity(0.5))
                .aspectRatio(ratio ?? 0.5, contentMode: .fit)
                .overlay {
                    if let error = pictures.errors[shot.hash] {
                        Label(error, systemImage: "photo.badge.exclamationmark")
                            .font(.caption).foregroundStyle(.secondary).padding(8)
                    } else {
                        ProgressView()
                    }
                }
        }
    }
}

/// The pictures full screen: swipe (on the Mac the arrows) between pages,
/// a before beside its after on a wide screen.
private struct ShotViewer: View {
    let shots: [BoardShot]
    let delivered: String
    let pages: [[Int]]
    let pictures: ShotPictures
    @State var page: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            pager
                .navigationTitle(pages.count > 1 ? "\(page + 1) of \(pages.count)" : shots.count > 1 ? "Pictures" : "Picture")
                .boardInlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }

    @ViewBuilder private var pager: some View {
        #if os(iOS)
        TabView(selection: $page) {
            ForEach(pages.indices, id: \.self) { content($0).tag($0) }
        }
        .tabViewStyle(.page(indexDisplayMode: pages.count > 1 ? .always : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        #else
        content(page)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .disabled(page == 0)
                    Button { page += 1 } label: { Image(systemName: "chevron.right") }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(page + 1 >= pages.count)
                }
            }
        #endif
    }

    private func content(_ page: Int) -> some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(pages.indices.contains(page) ? pages[page] : [], id: \.self) { index in
                let shot = shots[index]
                VStack(spacing: 8) {
                    ShotPicture(shot: shot, pictures: pictures).frame(maxWidth: .infinity, maxHeight: .infinity)
                    ShotLabel(label: ReviewShots.label(name: shot.name, caption: shot.caption, commit: shot.commit, delivered: delivered))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding()
        .padding(.bottom, 24)
    }
}

/// The pictures of one review, from the device's cache or the Board.
@MainActor @Observable final class ShotPictures {
    var images: [String: Image] = [:]
    var errors: [String: String] = [:]
    private let cache = ShotCache.standard

    func load(_ shots: [BoardShot], task: UInt32, board: BoardModel) async {
        for shot in shots where images[shot.hash] == nil {
            errors[shot.hash] = nil
            if let data = cache.data(shot.hash), let image = Self.image(data) {
                images[shot.hash] = image
                continue
            }
            do {
                let reply = try await board.ask(.shot(task, hash: shot.hash))
                if let error = reply.error { throw BoardError(message: error) }
                guard let data = Data(base64Encoded: reply.data ?? "") else { throw BoardError(message: "No picture in the answer") }
                guard let kept = cache.keep(data, hash: shot.hash) ?? ReviewShots.verified(data, hash: shot.hash) else {
                    throw BoardError(message: "These bytes are not that picture")
                }
                guard let image = Self.image(kept) else { throw BoardError(message: "Not a picture this device can show") }
                images[shot.hash] = image
            } catch {
                errors[shot.hash] = Self.text(error)
            }
        }
    }

    /// An older Board's etd does not know op `shot`.
    private static func text(_ error: any Error) -> String {
        let text = error.localizedDescription
        return text.contains("unknown variant") ? "The Board's etd is older than 0.0.53: it has no pictures" : text
    }

    private static func image(_ data: Data) -> Image? {
        #if os(macOS)
        NSImage(data: data).map { Image(nsImage: $0) }
        #else
        UIImage(data: data).map { Image(uiImage: $0) }
        #endif
    }
}

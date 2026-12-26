import Foundation

/// What the linked files need of the app's `Logbook`.
enum Logbook {
    static func describe(_ error: any Error) -> String { "\(error)" }
}

/// An archive with one transcript, which answers as etd does
/// (`logbook/serve.rs` follow, `store.rs` read_lines): from the byte asked
/// for to the next line start, whole lines in chunks, then what comes.
actor SimulatedArchive: TranscriptSource {
    private var file: [UInt8] = []
    /// A line longer than a frame is not sent.
    private let frame: Int
    private(set) var asked: [UInt64] = []
    private var closed: Set<Int> = []

    init(_ lines: [String], frame: Int = 16 * 1024 * 1024) {
        self.frame = frame
        file = Self.bytes(lines)
    }

    var size: UInt64 { UInt64(file.count) }

    func append(_ line: String) { file += Self.bytes([line]) }

    func follow(_ key: LogbookKey, from: UInt64) async throws -> any TranscriptFeed {
        asked.append(from)
        // Never more than a few steps back: a loop ends the test.
        guard asked.count < 40 else { throw Stuck() }
        return Feed(archive: self, id: asked.count, at: Place(min(Int(from), file.count)))
    }

    struct Stuck: Error {}

    private static func bytes(_ lines: [String]) -> [UInt8] { lines.flatMap { Array($0.utf8) + [0x0A] } }

    actor Place {
        var offset: Int
        var isLive = false
        init(_ offset: Int) { self.offset = offset }
        func move(to offset: Int, live: Bool) {
            self.offset = offset
            isLive = isLive || live
        }
    }

    struct Feed: TranscriptFeed {
        let archive: SimulatedArchive
        let id: Int
        let at: Place

        func next() async throws -> (offset: UInt64, lines: [String], live: Bool) {
            while true {
                try Task.checkCancellation()
                if let chunk = await archive.chunk(from: await at.offset, live: await at.isLive) {
                    await at.move(to: Int(chunk.offset), live: chunk.live)
                    return chunk
                }
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        func close() {}
    }

    private func chunk(from: Int, live: Bool) -> (offset: UInt64, lines: [String], live: Bool)? {
        var start = from
        if start > 0, start < file.count, file[start - 1] != 0x0A {
            start = file[start...].firstIndex(of: 0x0A).map { $0 + 1 } ?? file.count
        }
        var lines: [String] = [], end = start
        while end < file.count, end - start < 256 * 1024 {
            guard let newline = file[end...].firstIndex(of: 0x0A) else { break }
            if newline - end < frame {
                lines.append(String(decoding: file[end..<newline], as: UTF8.self))
            } else if lines.isEmpty {
                start = newline + 1
            } else {
                break
            }
            end = newline + 1
        }
        guard !lines.isEmpty || !live else { return nil }
        return (UInt64(end), lines, end >= file.count)
    }
}

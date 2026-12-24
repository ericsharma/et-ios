import Foundation

/// What the screen shows of a page that keeps to its end while the reader
/// is there: the Read view, a live Logbook transcript. Measured from the
/// scroll geometry: a marker at the end of a VStack that is not lazy gets no
/// onAppear or onDisappear on scroll (Board #191).
public struct ScrollPlace: Equatable, Sendable {
    /// The top of what the screen shows.
    public var top: Double
    /// The screen shows the end, or nearly.
    public var isEnd: Bool

    /// `slack`: points before the end that count as the end.
    public init(top: Double, bottom: Double, height: Double, slack: Double = 80) {
        self.top = top
        isEnd = bottom >= height - slack
    }

    /// Whether the page still keeps to the end, now that the screen went
    /// from `old` to here. Only the reader goes up: new lines move the end,
    /// and the keyboard moves the lower side.
    public func follows(_ follows: Bool, from old: ScrollPlace) -> Bool {
        if isEnd { return true }
        return top < old.top ? false : follows
    }
}

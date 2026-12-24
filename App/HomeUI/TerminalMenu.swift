import ETCore
import SwiftTerm

extension Terminal {
    /// A menu with numbered choices is on the screen. The empty lines under
    /// it do not count: `AgentScreen` looks at the last ones.
    var showsMenu: Bool {
        var lines = (0..<rows).map { getLine(row: $0)?.translateToString(trimRight: true) ?? "" }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return AgentScreen.showsMenu(lines)
    }
}

import Foundation
import FloSystem

public enum TrackMoveDirection: Sendable { case earlier, later }

public enum TrackMoveResult: Equatable, Sendable {
    case noSelection
    case atBoundary
    case moved(count: Int, position: Int)
}

enum TrackMovePlacement {
    case step(TrackMoveDirection)
    case before(String)
}

/// A native drag gathers selected tracks into one block, preserving their relative order.
struct TrackMovePlan: Equatable {
    let startRow: Int
    let dropEdge: TrackMoveDirection
    let neighbor: Int
    let expectedOrder: [Int]
    let expectedSelection: [Int]

    init?(count: Int, selected: [Int], direction: TrackMoveDirection) throws {
        let source = try Self.sourceRange(count: count, selected: selected)
        let neighbor = direction == .earlier ? source.lowerBound - 1 : source.upperBound + 1
        guard (0..<count).contains(neighbor) else { return nil }
        self.init(count: count, selected: selected,
                  startRow: direction == .earlier ? source.lowerBound : source.upperBound,
                  neighbor: neighbor, dropEdge: direction)
    }

    init?(count: Int, selected: [Int], before destination: Int) throws {
        let source = try Self.sourceRange(count: count, selected: selected)
        guard (0..<count).contains(destination), !selected.contains(destination) else {
            throw FloError.unexpectedValue("the Track List destination")
        }
        // Grabbing the row directly above the destination leaves too little travel
        // to start a drag. Use the nearest selected row with adequate travel.
        let startRow = selected.filter { $0 != destination - 1 }.min {
            abs(destination - $0) < abs(destination - $1)
        } ?? source.lowerBound
        self.init(count: count, selected: selected, startRow: startRow,
                  neighbor: destination, dropEdge: .earlier)
        if expectedOrder == Array(0..<count) { return nil }
    }

    private init(count: Int, selected: [Int], startRow: Int,
                 neighbor: Int, dropEdge: TrackMoveDirection) {
        self.startRow = startRow
        self.neighbor = neighbor
        self.dropEdge = dropEdge
        let chosen = Set(selected)
        var order = (0..<count).filter { !chosen.contains($0) }
        let edge = dropEdge == .earlier ? neighbor : neighbor + 1
        let insertion = edge - selected.prefix { $0 < edge }.count
        order.insert(contentsOf: selected, at: insertion)
        expectedOrder = order
        expectedSelection = Array(insertion..<(insertion + selected.count))
    }

    private static func sourceRange(count: Int, selected: [Int]) throws -> ClosedRange<Int> {
        guard let first = selected.first, let last = selected.last,
              first >= 0, last >= first, last < count,
              selected == selected.sorted(), Set(selected).count == selected.count else {
            throw FloError.unexpectedValue("the selected Track List row indices")
        }
        return first...last
    }

    /// `x` is in the name column, where a press grabs the row.
    static func dragPoints(source: Int, neighbor: Int, direction: TrackMoveDirection, rowHeight: CGFloat,
                           x: CGFloat, viewport: CGRect, offset: CGFloat) -> (start: CGPoint, end: CGPoint) {
        let sourceY = viewport.minY + CGFloat(source) * rowHeight - offset
        let neighborY = viewport.minY + CGFloat(neighbor) * rowHeight - offset
        let start = CGPoint(x: x, y: sourceY + rowHeight / 2)
        let end = CGPoint(x: start.x, y: direction == .earlier ? neighborY + 0.75 : neighborY + rowHeight - 0.75)
        return (start, end)
    }

    /// Track numbers count shown tracks, not Track List rows; hidden rows have a blank number column.
    static func name(_ label: String, numbered: Bool, shown: Bool) throws -> String {
        guard numbered else { return label }
        if !shown {
            guard label.hasPrefix(" ") else { throw FloError.unexpectedValue("the hidden track's blank number column") }
            return String(label.dropFirst())
        }
        guard let space = label.firstIndex(of: " "), let number = Int(label[..<space]), number > 0 else {
            throw FloError.unexpectedValue("the shown track's number")
        }
        return String(label[label.index(after: space)...])
    }
}

struct TrackMoveRow: Equatable, Sendable {
    let name: String
    let isShown: Bool
    let folder: TrackMoveFolder?
}

enum TrackMoveFolder: Equatable, Sendable { case open, closed }

struct TrackMoveState: Equatable, Sendable {
    let rows: [TrackMoveRow]
    let selected: [Int]
    var names: [String] { rows.map(\.name) }
}

/// Closing a selected folder exposes it as one draggable row, including all its members.
struct TrackMoveFold: Equatable {
    let folder: TrackMoveRow
    let members: [TrackMoveRow]

    init(before: [TrackMoveRow], after: [TrackMoveRow], name: String) throws {
        guard let index = before.firstIndex(where: { $0.name == name }), before[index].folder == .open,
              after.indices.contains(index), after[index] == TrackMoveRow(name: name, isShown: before[index].isShown, folder: .closed) else {
            throw FloError.couldNot("identify the closed folder's members")
        }
        let next = after.indices.contains(index + 1) ? after[index + 1].name : nil
        let end = next.flatMap { next in before[(index + 1)...].firstIndex(where: { $0.name == next }) } ?? before.endIndex
        guard after == Array(before[..<index]) + [after[index]] + Array(before[end...]) else {
            throw FloError.couldNot("identify the closed folder's members")
        }
        folder = before[index]
        members = Array(before[(index + 1)..<end])
    }

    func expanding(_ rows: [TrackMoveRow]) -> [TrackMoveRow] {
        rows.flatMap { $0.name == folder.name ? [folder] + members : [$0] }
    }
}

/// A chooser's source selection and destination names, tied to the original window.
public struct TrackMoveDestinations: Sendable {
    let reorder: TrackReorder
    let original: TrackMoveState

    public var hasSelection: Bool { !original.selected.isEmpty }

    public var names: [String] {
        let selected = Set(original.selected)
        return original.names.enumerated().compactMap { selected.contains($0.offset) ? nil : $0.element }
    }

    @AccessibilityActor
    public func move(before name: String) async throws -> TrackMoveResult {
        try await reorder.move(.before(name), matching: original)
    }
}

extension ProToolsApp {
    @AccessibilityActor
    public func trackMoveDestinations() throws -> TrackMoveDestinations {
        let reorder = try trackReorder()
        return TrackMoveDestinations(reorder: reorder, original: try reorder.snapshotForMove())
    }

    @AccessibilityActor
    public func moveSelectedTracks(_ direction: TrackMoveDirection) async throws -> TrackMoveResult {
        try await trackReorder().move(.step(direction))
    }

    @AccessibilityActor
    private func trackReorder() throws -> TrackReorder {
        let window = try frontWindow()
        switch try window.name.map(ProToolsWindowKind.init(title:)) {
        case .mix, .edit: break
        default: throw FloError.couldNot("move tracks outside the Mix or Edit window")
        }
        let numbered = try control(.menuItem(menu: "View", .is("Track Number"))).isOn
        return TrackReorder(window: window, pid: pid, numbered: numbered)
    }
}

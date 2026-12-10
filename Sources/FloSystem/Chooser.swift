import AppKit

/// A list to pick items from, like AppleScript's `choose from list`, which the KM version used: a window with a prompt, a list, Cancel and a named OK button. VoiceOver reads it as a normal window with a table.
@MainActor
public enum Chooser {
    /// What to show. `title` is the window title, `prompt` the text above the list.
    public struct Request: Sendable {
        public var title: String
        public var prompt: String
        public var items: [String]
        public var okTitle: String
        public var allowsMultipleSelection: Bool
        public var searchLabel: String?
        /// Optional alternative accessibility text, in the same order as the displayed items.
        public var accessibilityItems: [String]?

        public init(title: String, prompt: String, items: [String], okTitle: String = "OK", allowsMultipleSelection: Bool = true, searchLabel: String? = nil, accessibilityItems: [String]? = nil) {
            self.title = title
            self.prompt = prompt
            self.items = items
            self.okTitle = okTitle
            self.allowsMultipleSelection = allowsMultipleSelection
            self.searchLabel = searchLabel
            self.accessibilityItems = accessibilityItems
        }
    }

    /// The index of the first item that starts with `typed`, ignoring case and diacritics.
    nonisolated static func firstMatch(_ typed: String, in items: [String]) -> Int? {
        items.firstIndex { $0.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Shows the list and returns the indices of the chosen items in list order, or an empty array when the user cancels. Cancelling the calling task closes the window. The app that was in front gets the focus back.
    public static func choose(_ request: Request) async -> [Int] {
        let window = ChooserWindow(request)
        return await withTaskCancellationHandler {
            await window.run()
        } onCancel: {
            Task { @MainActor in window.finish(with: []) }
        }
    }
}

/// One chooser window. It keeps itself alive until it finishes.
@MainActor
private final class ChooserWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let request: Chooser.Request
    private let table = NSTableView()
    private var searchField: NSSearchField?
    private var visibleIndices: [Int]
    private var window: NSWindow?
    private var continuation: CheckedContinuation<[Int], Never>?
    private var finished = false

    init(_ request: Chooser.Request) {
        self.request = request
        visibleIndices = Array(request.items.indices)
    }

    func run() async -> [Int] {
        // A run cancelled before the window opened shows nothing.
        guard !finished, !Task.isCancelled else { return [] }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            let window = makeWindow()
            self.window = window
            BorrowedFocus.take()
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(searchField as NSView? ?? table)
            if !request.items.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        }
    }

    func finish(with indices: [Int]) {
        guard !finished else { return }
        finished = true
        window?.delegate = nil
        window?.close()
        if window != nil { BorrowedFocus.giveBack() }
        continuation?.resume(returning: indices)
        continuation = nil
    }

    @objc private func ok() {
        let indices = table.selectedRowIndexes.map { visibleIndices[$0] }
        if searchField == nil || !indices.isEmpty { finish(with: indices) }
    }
    @objc private func cancel() { finish(with: []) }

    /// The close button cancels.
    func windowWillClose(_ notification: Notification) { finish(with: []) }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleIndices.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let index = visibleIndices[row]
        let text = request.items[index]
        let label: NSTextField
        if let accessibilityItems = request.accessibilityItems,
           accessibilityItems.indices.contains(index), accessibilityItems[index] != text {
            let accessibleLabel = ChooserItemLabel(labelWithString: text)
            accessibleLabel.spokenValue = accessibilityItems[index]
            label = accessibleLabel
        } else {
            label = NSTextField(labelWithString: text)
        }
        if searchField != nil { label.toolTip = text }
        return label
    }

    /// Typing a name moves to it, as in `choose from list`.
    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        request.items[visibleIndices[row]]
    }

    /// The first item that starts with the typed text. NSTableView's own search starts after the selected row, so typing the name of the selected item moved away from it (checked live 2026-11-02).
    func tableView(_ tableView: NSTableView, nextTypeSelectMatchFromRow startRow: Int, toRow endRow: Int, for searchString: String) -> Int {
        Chooser.firstMatch(searchString, in: visibleIndices.map { request.items[$0] }) ?? -1
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let searchField else { return }
        let terms = searchField.stringValue.split(whereSeparator: \.isWhitespace)
        visibleIndices = request.items.indices.filter { index in
            let text = request.items[index]
            return terms.allSatisfy { text.localizedStandardContains(String($0)) }
        }
        table.reloadData()
        if !visibleIndices.isEmpty {
            table.selectRowIndexes([0], byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            if !visibleIndices.isEmpty { window?.makeFirstResponder(table) }
        case #selector(NSResponder.insertNewline(_:)): ok()
        case #selector(NSResponder.cancelOperation(_:)): cancel()
        default: return false
        }
        return true
    }

    private func makeWindow() -> NSWindow {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        column.title = request.prompt
        table.addTableColumn(column)
        table.headerView = nil
        table.allowsMultipleSelection = request.allowsMultipleSelection
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(ok)
        // No accessibility label: the prompt above the table already says it, and VoiceOver spoke it twice.

        let scroll = NSScrollView.fixed(document: table, size: CGSize(width: 360, height: 300))
        let prompt = NSTextField(wrappingLabelWithString: request.prompt)
        let buttons = NSStackView.confirmationButtons(okTitle: request.okTitle, target: self, confirm: #selector(ok), cancel: #selector(cancel))

        guard let searchLabel = request.searchLabel else {
            return NSWindow.floating(title: request.title, views: [prompt, scroll, buttons], alignment: .leading, delegate: self)
        }
        let search = NSSearchField()
        search.delegate = self
        search.placeholderString = searchLabel
        search.setAccessibilityLabel(searchLabel)
        searchField = search
        let window = NSWindow.floating(title: request.title, views: [search, scroll, buttons], alignment: .leading, delegate: self)
        search.widthAnchor.constraint(equalTo: scroll.widthAnchor).isActive = true
        search.nextKeyView = table
        return window
    }
}

/// Keeps the displayed text when AppKit asks for the cell's accessibility value.
private final class ChooserItemLabel: NSTextField {
    var spokenValue: String?

    override func accessibilityValue() -> String? {
        spokenValue ?? super.accessibilityValue()
    }
}

/// The `BorrowedFocus` share of a window that stays alive and is shown again, such as the preferences panel: it takes the share the first time the window is shown and gives it back when the window closes.
@MainActor
public struct FocusLoan {
    private var held = false

    public init() {}

    /// Brings Flo Tools to the front, taking the share if the window does not hold it yet.
    public mutating func bringForward() {
        if held {
            BorrowedFocus.bringToFront()
        } else {
            BorrowedFocus.take()
            held = true
        }
    }

    /// Gives the share back, if held. Call it when the window closes.
    public mutating func end() {
        if held { BorrowedFocus.giveBack() }
        held = false
    }
}

/// Brings Flo Tools to the front for windows of its own and later gives the focus back to the app that was in front, usually Pro Tools. Focus belongs to the whole app, so the loan is one shared count: while several of its windows are open, such as Preferences and a chooser, the focus stays with Flo Tools and goes back once, when the last holder returns it.
@MainActor
public enum BorrowedFocus {
    private static var previous: NSRunningApplication?
    private static var holders = 0

    /// Holds the loan and brings Flo Tools to the front. Each call needs one `giveBack()`.
    public static func take() {
        hold()
        bringToFront()
    }

    /// Brings Flo Tools to the front, for a window that already holds the loan.
    public static func bringToFront() {
        // Not the macOS 14 `activate()`: that one is cooperative and stays in the background unless the request follows a user event Flo Tools itself received. A hotkey qualifies; an Accessibility press on the status menu, which is how VoiceOver chooses a menu item, does not (checked live 2026-11-02). The deprecated call still activates.
        NSApp.activate(ignoringOtherApps: true)
    }

    public static func giveBack() {
        guard holders > 0 else { return }
        holders -= 1
        guard holders == 0 else { return }
        previous?.activate()
        previous = nil
    }

    private static func hold() {
        if holders == 0 {
            let front = NSWorkspace.shared.frontmostApplication
            previous = front == .current ? nil : front
        }
        holders += 1
    }
}

import CoreGraphics
import Foundation
import FloSystem

/// What a track's Delay Compensation view in the Mix window shows. Pro Tools does not expose the view to Accessibility (checked 2026-12-27, Pro Tools 2026.11), so it is read from a picture of the window.
public struct DelayReading: Sendable, Equatable {
    /// The color of the track's delay.
    public enum State: Sendable {
        case green, orange, red
        /// The track is inactive, or its delay reporting is bypassed.
        case dimmed

        /// Nil for a color the delay does not take, such as the blue of a compensation value. Measured on a standard display: active text reaches 120 or more, dimmed text stays under 90.
        public init?(_ color: ScreenPicture.Color) {
            let (red, green, blue) = (color.red, color.green, color.blue)
            guard blue < max(red, green) else { return nil }
            if max(red, green) < 105 { self = .dimmed }
            else if green >= red { self = .green }
            else if green * 2 >= red { self = .orange }
            else { self = .red }
        }
    }

    public let state: State
    /// As Pro Tools shows them, in samples or milliseconds.
    public let delay: String
    /// Nil on a master track, which shows only its delay.
    public let adjustment: Adjustment?

    public struct Adjustment: Sendable, Equatable {
        public let offset: String
        public let compensation: String

        public init(offset: String, compensation: String) {
            self.offset = offset
            self.compensation = compensation
        }
    }

    public init(state: State, delay: String, adjustment: Adjustment?) {
        self.state = state
        self.delay = delay
        self.adjustment = adjustment
    }

    /// The kind of the track `name`, for example "VCA", when that kind has no delay compensation. Nil for the others.
    public static func kindWithoutDelay(track name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespaces)
        return ["VCA", "MIDI", "Basic Folder"].first { name.hasSuffix(" - \($0) Track") }
    }

    /// Reads a picture of the view of the track `name`.
    init(_ picture: ScreenPicture, of name: String) throws {
        let isMaster = TrackKind(trackName: name) == .master
        let (rows, texts) = try DelayRows.find(in: picture, delayOnly: isMaster)
        func number(_ row: DelayRows.Row) throws -> String {
            try rows.reading(row, in: picture, texts: texts).orCouldNot("read the \(row) of \(name)")
        }
        // The edges are left out, where the next strip's color can show.
        state = try picture.textColor(in: rows.box(.delay).insetBy(dx: 0.07, dy: 0)).flatMap(State.init).orCouldNot("read the delay color of \(name)")
        delay = try number(.delay)
        adjustment = isMaster ? nil : Adjustment(offset: try number(.offset), compensation: try number(.compensation))
    }
}

/// The "cmp" row of a track's Delay Compensation view: how much compensation Pro Tools applies, and whether it does.
public struct CompensationReading: Sendable, Equatable {
    /// From the color of the row, as the Pro Tools manual explains it.
    public enum State: Sendable {
        /// Green. On an audio track, Pro Tools suspends it while the track records or monitors its input.
        case on
        /// Blue, which audio tracks can have: also applied while recording.
        case alwaysOn
        /// Red: the track's delay exceeds the limit, so none is applied.
        case overLimit
        /// Gray or dimmed.
        case bypassed

        /// Nil for a color the row does not take. `color` is nil when nothing in the row is colored. Measured as for `DelayReading.State`; red has not been seen live.
        init?(_ color: ScreenPicture.Color?) {
            guard let color else { self = .bypassed; return }
            if color.blue >= max(color.red, color.green) {
                self = color.blue < 105 ? .bypassed : .alwaysOn
                return
            }
            switch DelayReading.State(color) {
            case .green: self = .on
            case .red: self = .overLimit
            case .dimmed: self = .bypassed
            case .orange, nil: return nil
            }
        }
    }

    public let state: State
    public let compensation: String

    public init(state: State, compensation: String) {
        self.state = state
        self.compensation = compensation
    }

    /// Reads a picture of the view of the track `name`.
    init(_ picture: ScreenPicture, of name: String) throws {
        let (rows, texts) = try DelayRows.find(in: picture)
        compensation = try rows.reading(.compensation, in: picture, texts: texts).orCouldNot("read the compensation of \(name)")
        // The edges are left out, where the next strip's color can show.
        state = try State(picture.textColor(in: rows.box(.compensation).insetBy(dx: 0.07, dy: 0))).orCouldNot("read the compensation color of \(name)")
    }
}

/// Where the view's three rows are in a picture of it, found by the labels "dly" and "cmp" of the first and last. All boxes are in fractions of the picture.
struct DelayRows: Equatable {
    enum Row: Int, CaseIterable { case delay, offset, compensation }

    static let viewName = "the Delay Compensation view of the track in the Mix window"

    private let first: CGFloat
    private let spacing: CGFloat

    /// Nil unless both labels are there, each in one row and in order, so a covered or cut off view is never read as a track's delay. 
    init?(_ texts: [RecognizedText]) {
        // Dimmed letters may come apart, so the start of "dly" and the end of "cmp" are enough.
        let delay = texts.filter { Self.label($0).hasPrefix("d") || Self.label($0).hasSuffix("ly") }.map(\.box.midY)
        let compensation = texts.filter { Self.label($0).hasSuffix("mp") }.map(\.box.midY)
        guard delay.count == 1, compensation.count == 1 else { return nil }
        first = delay[0]
        spacing = (compensation[0] - first) / 2
        guard spacing > 0.05 else { return nil }
    }

    /// The one row of a master track, from the `line` of text it is on. Nil when that is too low or high for text.
    init?(line: CGRect) {
        guard (0.05...0.4).contains(line.height) else { return nil }
        first = line.midY
        // The row is a little higher than its text.
        spacing = line.height * 1.2
    }

    /// The topmost line in one of the delay's colors, which is the delay's own. A selected folder track's blue strip around the view does not count.
    static func firstLine(in picture: ScreenPicture) -> CGRect? {
        picture.firstColoredLine(in: CGRect(x: 0.07, y: 0, width: 0.86, height: 1)) { DelayReading.State($0) != nil }
    }

    /// The rows in `picture` and the text they were found by, or `FloError.notFound` as when the view is hidden.
    static func find(in picture: ScreenPicture, delayOnly: Bool = false) throws -> (rows: DelayRows, texts: [RecognizedText]) {
        if delayOnly {
            // Text recognition often misses a lone "dly 0", also alone, so the row is found by its color. A line without a number is something else, such as the track's color bar.
            let line = firstLine(in: picture)
            guard let line, let rows = DelayRows(line: line), try rows.reading(.delay, in: picture, texts: []) != nil else {
                Log.info(.accessibility, "no delay row, first line \(line.map { "\($0)" } ?? "none")")
                throw FloError.notFound(viewName)
            }
            return (rows, [])
        }
        let texts = try picture.text()
        guard let rows = DelayRows(texts) else {
            Log.info(.accessibility, "no delay rows in \(texts.map(\.string))")
            throw FloError.notFound(viewName)
        }
        return (rows, texts)
    }

    /// The first word, without a value recognized as part of the same text.
    private static func label(_ text: RecognizedText) -> String {
        text.string.lowercased().split(separator: " ").first.map(String.init) ?? ""
    }

    func box(_ row: Row) -> CGRect {
        CGRect(x: 0, y: first + (CGFloat(row.rawValue) - 0.5) * spacing, width: 1, height: spacing)
    }

    /// The right part of `row`, which holds its value without the label.
    func valueBox(_ row: Row) -> CGRect {
        let row = box(row)
        return CGRect(x: 0.38, y: row.minY, width: 0.55, height: row.height)
    }

    /// The value of `row`, read with the whole view and again alone, because text recognition often misses a lone digit. `texts` is what the whole view was recognized as.
    func reading(_ row: Row, in picture: ScreenPicture, texts: [RecognizedText]) throws -> String? {
        let alone = try picture.word(in: valueBox(row)).flatMap { Self.number(in: [RecognizedText($0, box: .zero)]) }
        return Self.agreed(number(row, in: texts), alone)
    }

    /// Two readings of one value: the one there is, or nil when they differ.
    static func agreed(_ first: String?, _ second: String?) -> String? {
        guard let first, let second else { return first ?? second }
        return first == second ? first : nil
    }

    /// The number shown in `row`, or nil when none, or more than one, was recognized.
    func number(_ row: Row, in texts: [RecognizedText]) -> String? {
        let box = box(row)
        return Self.number(in: texts.filter { $0.box.midY >= box.minY && $0.box.midY < box.maxY })
    }

    /// The one number among `texts`. Digits are never guessed from letters, except a lone "O", which can only be a zero.
    static func number(in texts: [RecognizedText]) -> String? {
        let numbers = texts.flatMap { $0.string.split(separator: " ") }.compactMap { word -> String? in
            if word == "O" || word == "o" { return "0" }
            return word.wholeMatch(of: /[+-]?\d+(\.\d+)?/) == nil ? nil : String(word)
        }
        return numbers.count == 1 ? numbers[0] : nil
    }
}

/// The delays that need attention among the shown tracks.
public struct DelayOverview: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public let track: String
        /// Nil when the number could not be recognized.
        public let delay: String?

        public init(track: String, delay: String?) {
            self.track = track
            self.delay = delay
        }
    }

    /// Tracks whose delay exceeds the compensation limit, in window order.
    public var red: [Entry] = []
    /// The tracks with the longest delay.
    public var orange: [Entry] = []
    /// How many tracks showed no delay to read.
    public var unread = 0

    public init(red: [Entry] = [], orange: [Entry] = [], unread: Int = 0) {
        self.red = red
        self.orange = orange
        self.unread = unread
    }

    /// Adds the track shown in `picture`. Only the delay's color is read, and the number for red and orange, because recognizing text on every track would take many seconds.
    mutating func add(_ picture: ScreenPicture, of track: String) throws {
        guard let line = DelayRows.firstLine(in: picture), let rows = DelayRows(line: line), let state = picture.textColor(in: line).flatMap(DelayReading.State.init) else {
            unread += 1
            return
        }
        func entry() throws -> Entry { Entry(track: track, delay: try rows.reading(.delay, in: picture, texts: [])) }
        switch state {
        case .red: red.append(try entry())
        case .orange: orange.append(try entry())
        case .green, .dimmed: break
        }
    }
}

/// The offset field as it was before it was clicked.
public struct DelayOffsetClick: Sendable {
    /// Nil when it could not be read.
    public let offset: String?
    let picture: ScreenPicture
    let row: CGRect
}

extension ProToolsApp {
    /// Reads the view of `track`, a strip of the Mix window, after bringing the track into view.
    public func delayCompensation(of track: TrackStrip) async throws -> DelayReading {
        let view = try await delayView(of: track)
        return try DelayReading(view.picture, of: track.name)
    }

    /// Fails when Options > Delay Compensation is unchecked, which turns it off for the whole session. Flo Tools leaves it as it is, because switching it changes how the session plays.
    @AccessibilityActor
    public func requireDelayCompensationOn() throws {
        try Self.requireDelayCompensation(isOn: control(.menuItem(menu: "Options", .is("Delay Compensation"))).isOn)
    }

    nonisolated static func requireDelayCompensation(isOn: Bool) throws {
        guard isOn else { throw FloError.couldNot("use Delay Compensation, because it is unchecked in the Options menu") }
    }

    /// The red and orange delays of the Mix window's shown tracks. Pro Tools draws only the strips in view, so this scrolls through the window and then back to where it was.
    @AccessibilityActor
    public func delayOverview() async throws -> DelayOverview {
        let tracks = try mixWindow().trackStrips().filter { DelayReading.kindWithoutDelay(track: $0.name) == nil }
        guard let anchor = tracks.first else { return DelayOverview() }
        let origin = try anchor.frame().minX
        var overview = DelayOverview()
        var remaining = tracks
        let start = try await readDelays(of: &remaining, into: &overview)
        // All strips show the view or none does, so nothing read means it is hidden. The caller shows it and starts again.
        if !start.isEmpty, overview.unread == start.count { throw FloError.notFound(DelayRows.viewName) }
        guard !remaining.isEmpty else { return overview }

        var scanError: (any Error)?
        do {
            while let first = remaining.first {
                try Task.checkCancellation()
                // This puts the track at the left, so the rest of the window shows the ones after it.
                try await bringIntoView(first)
                // A strip wider than the space for it never shows whole. It must not be tried forever.
                if try await !readDelays(of: &remaining, into: &overview).contains(first.name) {
                    remaining.removeFirst()
                    overview.unread += 1
                }
            }
        } catch {
            scanError = error
        }
        // In its own task, because the window must be put back even when the command was cancelled.
        await Task { @AccessibilityActor in
            do {
                try await scroll(anchor, to: origin)
                // The menu was needed, or Pro Tools snapped to a track.
                if abs(try anchor.frame().minX - origin) > 2, let first = tracks.first(where: { $0.name == start.first }) { try await bringIntoView(first) }
            } catch {
                Log.error(.accessibility, "could not scroll the Mix window back: \(error)")
            }
        }.value
        if let scanError { throw scanError }
        return overview
    }

    /// Reads the delays of the `remaining` tracks in view from one picture, removes those tracks and returns their names.
    @AccessibilityActor
    private func readDelays(of remaining: inout [TrackStrip], into overview: inout DelayOverview) async throws -> [String] {
        let viewport = try mixViewport()
        let inView = try remaining.filter { try isInView($0, viewport) }
        guard let first = inView.first, let last = inView.last else { return [] }
        let places = try inView.map(delayArea)
        let pictures = try await ScreenReader.pictures(of: places.map(\.area), windowTitled: places[0].title, frame: places[0].window, pid: pid)
        guard try delayArea(of: first).area == places[0].area, try delayArea(of: last).area == places[places.count - 1].area else {
            throw FloError.couldNot("read the delays, because the Mix window changed")
        }
        for (track, picture) in zip(inView, pictures) { try overview.add(picture, of: track.name) }
        let names = inView.map(\.name)
        remaining.removeAll { names.contains($0.name) }
        return names
    }

    /// Runs `body`, which reads the view. When the view is not there because it is unchecked under View > Mix Window Views, checks it, leaves it on and runs `body` again. Returns whether it was turned on. `nothingShown` is thrown when the view is on and still shows nothing.
    ///
    /// The screen is tried first: were the check mark out of date, choosing the item would hide a view that shows.
    public func showingDelayView<Value: Sendable>(otherwise nothingShown: FloError, _ body: () async throws -> Value) async throws -> (value: Value, turnedOn: Bool) {
        do {
            return (try await body(), false)
        } catch FloError.notFound(DelayRows.viewName) {
            guard try await turnOnDelayView() else { throw nothingShown }
            do {
                return (try await body(), true)
            } catch FloError.notFound(DelayRows.viewName) {
                throw FloError.incomplete(done: "Delay Compensation view turned on", cause: nothingShown)
            }
        }
    }

    /// False when the view is checked already.
    @AccessibilityActor
    private func turnOnDelayView() async throws -> Bool {
        let view = try control(.menuItem(menu: "View", submenu: "Mix Window Views", .is("Delay Compensation")))
        if try view.isOn { return false }
        guard try view.isEnabled, try await ProToolsUpdate.reading(after: { try view.press() }, within: .seconds(1), { try view.isOn }) else {
            throw FloError.couldNot("turn on the Delay Compensation view")
        }
        // The strips are laid out and drawn again after the check mark changes.
        try await Task.sleep(for: .milliseconds(300))
        return true
    }

    /// Whether the Mix window is completely behind another window. Two windows of one size at one place, as when both are maximized, count while Mix is not in front.
    @AccessibilityActor
    public func isMixHidden() throws -> Bool {
        guard try frontTrackWindow() != .mix else { return false }
        let mix = try trackWindow(.mix).requiredFrame(of: "the Mix window")
        // The window list cannot tell two windows of one app and frame apart.
        if let front = try frontWindow().frame, front == mix { return true }
        return AppWindows.isHidden(windowAt: mix, pid: pid)
    }

    /// Clicks the offset of `track` so it can be typed into, and returns what it was. The caller checks that Pro Tools opened it. Only with the Mix window in front and nothing over the view, because a click goes to whatever is there.
    public func clickDelayOffset(of track: TrackStrip) async throws -> DelayOffsetClick {
        let action = "edit the offset"
        try await requireMixInFront(to: action)
        let view = try await delayView(of: track)
        let (rows, texts) = try DelayRows.find(in: view.picture)
        let offset = try rows.reading(.offset, in: view.picture, texts: texts)
        try await click(.offset, in: rows, of: view, track: track, to: action)
        return DelayOffsetClick(offset: offset, picture: view.picture, row: rows.box(.offset))
    }

    /// The compensation of `track`, a strip of the Mix window, after bringing the track into view.
    public func compensation(of track: TrackStrip) async throws -> CompensationReading {
        try CompensationReading(await delayView(of: track).picture, of: track.name)
    }

    /// Switches the compensation of `track` with a Command-Control-click on it and returns the new one. On an audio track that is between always on and suspended while recording, on an aux track between on and bypassed. Only with the Mix window in front and nothing over the view.
    ///
    /// With Option down too, Pro Tools changes every track, and with Shift the selected ones, so it waits until no modifier key is down.
    public func switchCompensation(of track: TrackStrip) async throws -> CompensationReading {
        let action = "change the compensation"
        try await requireMixInFront(to: action)
        let view = try await delayView(of: track)
        let before = try CompensationReading(view.picture, of: track.name)
        try await click(.compensation, in: DelayRows.find(in: view.picture).rows, of: view, track: track, modifiers: [.maskCommand, .maskControl], to: action)
        let deadline = ContinuousClock.now + .seconds(1)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
            // The row may be read while it is being drawn, so only a reading that repeats counts.
            if let now = try? await compensation(of: track), now.state != before.state, try await compensation(of: track) == now { return now }
        }
        throw FloError.couldNot("\(action) of \(track.name)")
    }

    /// Clicks the value of `row`, found by `rows` in the picture of `view`.
    private func click(_ row: DelayRows.Row, in rows: DelayRows, of view: (picture: ScreenPicture, area: CGRect, window: CGRect), track: TrackStrip, modifiers: CGEventFlags = [], to action: String) async throws {
        // The value is right-aligned after its label.
        let point = CGPoint(x: view.area.minX + view.area.width * 0.7, y: view.area.minY + view.area.height * rows.box(row).midY)
        // Modifier keys the user holds could join the click's own.
        if !modifiers.isEmpty { try await Keyboard.waitForModifiersReleased() }
        // Checked again after the reading, which takes long enough for windows to change.
        try await requireMixInFront(to: action)
        guard try await isInView(track), try await delayArea(of: track).area == view.area else {
            throw FloError.couldNot("\(action), because the Mix window changed")
        }
        // A plug-in window can float over the Mix window while the Mix window is in front.
        guard AppWindows.isUncovered(view.area, ofWindowAt: view.window, pid: pid) else {
            throw FloError.couldNot("\(action) of \(track.name), because another window covers it")
        }
        try await Mouse.click(at: point, modifiers: modifiers, ifFront: pid)
    }

    /// Waits until the offset of `track` looks different than before `click`, which is how an open field shows: Pro Tools does not report it to Accessibility (checked live 2026-12-27). False when it does not change in time.
    public func offsetLooksChanged(since click: DelayOffsetClick, of track: TrackStrip) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(1)
        while true {
            let change = try await delayView(of: track).picture.change(from: click.picture, in: click.row)
            Log.info(.accessibility, "offset row changed by \(change) after the click")
            if change > 0.002 { return true }
            guard ContinuousClock.now < deadline else { return false }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The offset of `track`, nil when it could not be recognized.
    public func delayOffset(of track: TrackStrip) async throws -> String? {
        let picture = try await delayView(of: track).picture
        let (rows, texts) = try DelayRows.find(in: picture)
        return try rows.reading(.offset, in: picture, texts: texts)
    }

    /// The picture of the track's view and where that is on screen. The picture is of the Mix window alone, so windows over it do not matter.
    private func delayView(of track: TrackStrip) async throws -> (picture: ScreenPicture, area: CGRect, window: CGRect) {
        try await bringIntoView(track)
        let place = try await delayArea(of: track)
        return (try await ScreenReader.picture(of: place.area, windowTitled: place.title, frame: place.window, pid: pid), place.area, place.window)
    }

    /// The view is between the track's name and its comments, or the end of the strip while comments are hidden.
    @AccessibilityActor
    private func delayArea(of track: TrackStrip) throws -> (area: CGRect, title: String, window: CGRect) {
        let window = try trackWindow(.mix)
        let frame = try window.requiredFrame(of: "the Mix window")
        let strip = try track.frame()
        let name = try track.control(.trackName).requiredFrame(of: "the track name")
        let end = min(try track.commentsTop() ?? strip.maxY, frame.maxY)
        let area = CGRect(x: strip.minX, y: name.maxY, width: strip.width, height: end - name.maxY)
        guard area.height > 10 else { throw FloError.notFound(DelayRows.viewName) }
        guard frame.contains(area) else { throw FloError.couldNot("read the delay of \(track.name), because it is outside the Mix window") }
        return (area, try window.name ?? "", frame)
    }

    @AccessibilityActor
    private func requireMixInFront(to action: String) throws {
        guard try frontTrackWindow() == .mix else {
            throw FloError.couldNot("\(action), because the Mix window is not in front")
        }
    }

    // MARK: Bringing a track into view

    /// Scrolls the Mix window so that `track` is at the left, unless it already shows. The wheel comes first, because VoiceOver announces every menu that opens. Scroll Into View from the track name's menu is for when the wheel cannot reach the window or does not move it.
    @AccessibilityActor
    private func bringIntoView(_ track: TrackStrip) async throws {
        if try isInView(track) { return }
        let viewport = try mixViewport()
        // Slightly inside, clear of the Track List's edge.
        try await scroll(track, to: (viewport.trackListEnd ?? viewport.window.minX) + 12)
        if try !isInView(track) {
            Log.info(.accessibility, "the wheel did not bring \(track.name) into view, using its menu")
            try await chooseContextMenuItem("Scroll Into View", of: track.control(.trackName))
            guard try await ProToolsUpdate.reading(changedFrom: false, within: .seconds(1), { try isInView(track) }) else {
                throw FloError.couldNot("bring \(track.name) into view")
            }
        }
        // The track's position can change before the window is redrawn, and a picture of the old drawing would show another track.
        try await Task.sleep(for: .milliseconds(100))
    }

    /// Turns the wheel over the Mix window until the left edge of `track` is at `x`, the window is at its end, or it gets no closer. How far a wheel pixel scrolls depends on Pro Tools' preferences, so it is measured on the way. The pointer has to be over the window and is put back.
    @AccessibilityActor
    private func scroll(_ track: TrackStrip, to x: CGFloat) async throws {
        guard let point = try wheelPoint() else { return }
        let pointer = Mouse.position
        defer { if let pointer { try? Mouse.move(to: pointer, ifFront: pid) } }
        try Mouse.move(to: point, ifFront: pid)
        var position = try track.frame().minX
        var pointsPerPixel: CGFloat = 1
        var misses = 0
        for _ in 0..<40 where abs(x - position) > 2 && misses < 2 {
            try Task.checkCancellation()
            let pixels = Self.wheelPixels(for: x - position, pointsPerPixel: pointsPerPixel)
            try Mouse.scroll(at: point, horizontalPixels: pixels, ifFront: pid)
            var now = try await ProToolsUpdate.reading(changedFrom: position, within: .milliseconds(300)) { try track.frame().minX }
            guard now != position else { return }
            // Scrolling may be animated.
            while true {
                try await Task.sleep(for: .milliseconds(30))
                let next = try track.frame().minX
                if next == now { break }
                now = next
            }
            if abs(x - now) >= abs(x - position) { misses += 1 }
            if now != position { pointsPerPixel = (now - position) / CGFloat(pixels) }
            position = now
        }
    }

    /// Positive pixels move the strips to the right.
    nonisolated static func wheelPixels(for distance: CGFloat, pointsPerPixel: CGFloat) -> Int32 {
        let pixels = max(-10_000, min(10_000, (distance / pointsPerPixel).rounded()))
        return pixels == 0 ? (distance / pointsPerPixel < 0 ? -1 : 1) : Int32(pixels)
    }

    /// The middle of a track name that no other window covers, where the wheel changes no control. Nil when there is none.
    @AccessibilityActor
    private func wheelPoint() throws -> CGPoint? {
        let viewport = try mixViewport()
        for track in try mixWindow().trackStrips() where try isInView(track, viewport) {
            let name = try track.control(.trackName).requiredFrame(of: "the track name")
            if AppWindows.isUncovered(name, ofWindowAt: viewport.window, pid: pid) { return CGPoint(x: name.midX, y: name.midY) }
        }
        return nil
    }

    /// Whether the track's whole name and the width of its strip show. Hit tests cannot tell: they did not find the name of a track in plain view (seen 2026-12-27).
    @AccessibilityActor
    private func isInView(_ track: TrackStrip) throws -> Bool {
        let viewport = try mixViewport()
        let inView = try isInView(track, viewport)
        if !inView { Log.info(.accessibility, "\(track.name) is not in view, window \(viewport.window), Track List end \(viewport.trackListEnd.map { "\($0)" } ?? "none")") }
        return inView
    }

    @AccessibilityActor
    private func isInView(_ track: TrackStrip, _ viewport: (window: CGRect, trackListEnd: CGFloat?)) throws -> Bool {
        // The strip is a little wider than its name, and the delay is read across all of it.
        let strip = try track.frame()
        guard strip.minX >= viewport.window.minX, strip.maxX <= viewport.window.maxX else { return false }
        return Self.isInView(name: try track.control(.trackName).requiredFrame(of: "the track name"), window: viewport.window, trackListEnd: viewport.trackListEnd)
    }

    /// The Mix window's frame and where its strips begin.
    @AccessibilityActor
    private func mixViewport() throws -> (window: CGRect, trackListEnd: CGFloat?) {
        let window = try trackWindow(.mix)
        // The pop-up is at the right edge of the Track List. It can be missing while the list is collapsed.
        return (try window.requiredFrame(of: "the Mix window"), try window.button("Track List pop-up")?.requiredFrame(of: "the Track List pop-up").maxX)
    }

    /// Pro Tools gives strips their scrolled positions, so one scrolled off to the left lies under the Track List or outside the window.
    static func isInView(name: CGRect, window: CGRect, trackListEnd: CGFloat?) -> Bool {
        window.contains(name) && name.minX >= trackListEnd ?? window.minX
    }

    /// Opens the context menu of `element`, presses the item named `item` in any capitalization, and waits for the menu to close. A menu without the item is closed again.
    @AccessibilityActor
    func chooseContextMenuItem(_ item: String, of element: AXElement) async throws {
        try element.showMenu()
        let menu = try await AXElement.popUpMenu(pid: pid)
        do {
            try menu.required(item) { menu in
                try menu.children.first { try $0.role == "AXMenuItem" && $0.name?.caseInsensitiveCompare(item) == .orderedSame }
            }.press()
        } catch {
            try? await keystroke(Self.escapeKey)
            throw error
        }
        let isOpen = try await ProToolsUpdate.reading(changedFrom: true, within: .seconds(1)) { AXElement.showsPopUpMenu(pid: pid) }
        guard !isOpen else { throw FloError.couldNot("close the track context menu") }
    }

    /// Closes a menu or leaves a field without changing it.
    public static let escapeKey = KeyCombo(literal: "Escape")
}

private extension Optional {
    func orCouldNot(_ what: @autoclosure () -> String) throws -> Wrapped {
        guard let self else { throw FloError.couldNot(what()) }
        return self
    }
}

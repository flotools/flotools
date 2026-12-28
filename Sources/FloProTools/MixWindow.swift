import CoreGraphics
import FloSystem

/// The Mix window: its track strips and the Group List. Everything here messages Pro Tools, so it runs on `AccessibilityActor`.
@AccessibilityActor
public struct MixWindow {
    private let element: AXElement

    init(_ element: AXElement) { self.element = element }

    /// The shown tracks' strips in window order. Hidden tracks have no strip. Groups without a name are skipped.
    public func trackStrips() throws -> [TrackStrip] {
        try element.groups.compactMap { group in
            guard let name = try group.name else { return nil }
            return TrackStrip(name: name, element: group)
        }
    }

    /// The tracks that take part in `flag` and have it (`on`) or not, in window order. A failed read throws, so a busy Pro Tools is never reported as "no tracks soloed".
    ///
    /// Strips of one kind are laid out alike, so where one strip had the button is tried first in the next. With 220 tracks that halved the time to read every Solo button (239 to 112 ms, measured 2026-11-08). Layouts differ by kind and strip width, so the guess is always checked.
    public func tracks(_ flag: TrackFlag, on: Bool) throws -> [TrackStrip] {
        var buttonPosition: Int?
        return try trackStrips().filter { try $0.has(flag, buttonPosition: &buttonPosition) == on }
    }

    /// The strip of the shown track named `name`, or nil when it is gone or hidden.
    public func track(named name: String) throws -> TrackStrip? {
        try element.group(name).map { TrackStrip(name: name, element: $0) }
    }

    /// The Track List table at the left of the window.
    public func trackList() throws -> TrackList {
        TrackList(try TrackList.table(in: element))
    }

    /// Opens the Track List pop-up menu (show and hide, sort and so on).
    public func openTrackListMenu() throws {
        try element.required("the Track List pop-up") { try $0.button("Track List pop-up") }.pressOpeningMenu()
    }

    /// The Track List can be collapsed to a narrow strip that hides its rows' buttons; this expands it. The Show/Hide button's value is "Expanded. " or contains "Collapsed".
    public func expandTrackList() throws {
        let button = try element.required("the Track List Show/Hide button") { try $0.button("Track List Show/Hide") }
        if try button.value?.contains("Collapsed") == true { try button.press() }
    }

    /// Whether any row of the Group List has its first button named "Active ...", as the JXA checked. No Group List means no active groups.
    public func hasActiveGroups() throws -> Bool {
        guard let rows = try element.table("Group List")?.rows else { return false }
        return try rows.contains { row in
            let cells = try row.children
            guard let name = try secondCellContent(of: cells, role: "AXButton")?.name else { return false }
            // JXA's `_beginsWith` ignores case.
            return name.lowercased().hasPrefix("active ")
        }
    }
}

/// One track's group in the Mix window, or in the Edit window for the controls only it shows (freeze, timebase, track view, Elastic Audio, track options). The name is the group's `AXTitle`, for example "Kick - Audio Track ".
@AccessibilityActor
public struct TrackStrip {
    public nonisolated let name: String
    private let element: AXElement

    init(name: String, element: AXElement) {
        self.name = name
        self.element = element
    }

    /// The group named `name` among the immediate children of a Mix or Edit window.
    init(named name: String, in window: AXElement, window kind: ProToolsApp.TrackWindow) throws {
        self.init(name: name, element: try window.required("the track \(name) in the \(kind.rawValue) window") { try $0.group(name) })
    }

    /// Where the track's group is on screen.
    public func frame() throws -> CGRect {
        try element.requiredFrame(of: "the track \(name)")
    }

    /// The top of the comments field, nil while the Comments view is hidden.
    func commentsTop() throws -> CGFloat? {
        do { return try control(.comments).position?.y } catch FloError.notFound { return nil }
    }

    public nonisolated var kind: TrackKind { TrackKind(trackName: name) }

    // MARK: Toggle buttons

    /// The track buttons that Speak/Toggle commands read and press.
    public enum Toggle: Sendable {
        case solo, mute, recordEnable, inputMonitor
        /// "MIDI Mute" in the Instrument section of an instrument track.
        case instrumentMute
    }

    /// The button for `toggle`, or `FloError.notFound`.
    public func button(_ toggle: Toggle) throws -> AXElement {
        try element.required(Self.buttonDescription(toggle)) { _ in try findButton(toggle) }
    }

    private nonisolated static func buttonDescription(_ toggle: Toggle) -> String {
        exactName(of: toggle).map { "the \($0) button" } ?? "the input monitoring button"
    }

    /// The button's name, used both to find it and to say it is missing. Nil for input monitoring, whose name describes its state.
    private nonisolated static func exactName(of toggle: Toggle) -> String? {
        switch toggle {
        case .solo: "Solo"
        case .mute: "Mute"
        case .recordEnable: "Track Record Enable"
        case .inputMonitor: nil
        case .instrumentMute: "MIDI Mute"
        }
    }

    /// The start of the input monitoring button's name, which goes on to describe its state.
    private static let inputMonitoringName = "Input monitoring"

    /// The button for `toggle`, or nil when the track has none. The input monitoring button is named for its state, for example "Input monitoring disabled" or, on an instrument track, "Input monitoring is enabled, but delay compensation is disabled. ..." (seen 2026-11-02); the JXA also handled a button named "TrackInput Monitor" that shows its state as its value.
    private func findButton(_ toggle: Toggle) throws -> AXElement? {
        var noGuess: Int?
        return try findButton(toggle, position: &noGuess)
    }

    /// `findButton(_:)` that tries the child at `position` first and sets it to where the button was, for scans of many strips. Only buttons found by their exact name use it.
    private func findButton(_ toggle: Toggle, position: inout Int?) throws -> AXElement? {
        guard let name = Self.exactName(of: toggle) else {
            return try element.buttons.first { try $0.name?.contains(Self.inputMonitoringName) == true } ?? element.button("TrackInput Monitor")
        }
        if toggle == .instrumentMute { return try instrumentSection().button(name) }
        guard let found = try element.child(role: "AXButton", name: name, tryingFirst: position) else { return nil }
        position = found.index
        return found.element
    }

    /// Presses the toggle's button and returns its state once Pro Tools shows the change. A track that cannot change, such as one without an input to arm, shows a dialog and keeps its state, which is returned after the bounded wait. The button is found once and then reread, as the bypass toggle does.
    public func press(_ toggle: Toggle) async throws -> String {
        let button = try button(toggle)
        return try await Self.press(button, of: toggle, from: Self.state(of: toggle, button: button))
    }

    private static func press(_ button: AXElement, of toggle: Toggle, from before: String) async throws -> String {
        try button.press()
        return try await ProToolsUpdate.reading(changedFrom: before) { try state(of: toggle, button: button) }
    }

    /// Gives the track `flag` (`on`) or takes it away, unless it already is so or does not take part. Returns whether the track ends as asked (`TrackFlag.isSettled`), for example false when Pro Tools refused to arm it. The button is found once, as in `press`.
    public func set(_ flag: TrackFlag, to on: Bool) async throws -> Bool {
        guard let button = try findButton(flag.toggle) else { return true }
        let before = try Self.state(of: flag.toggle, button: button)
        guard let state = TrackFlag.state(of: flag, track: kind, buttonState: before), state != on else { return true }
        let after = try await Self.press(button, of: flag.toggle, from: before)
        return TrackFlag.isSettled(TrackFlag.state(of: flag, track: kind, buttonState: after), on: on)
    }

    /// The toggle's state as Pro Tools shows it: the name of a named input monitoring button, otherwise the button's value, empty when off.
    public func state(of toggle: Toggle) throws -> String {
        try Self.state(of: toggle, button: button(toggle))
    }

    private static func state(of toggle: Toggle, button: AXElement) throws -> String {
        if toggle == .inputMonitor, let name = try button.name, name.contains(Self.inputMonitoringName) { return name }
        return try button.value ?? ""
    }

    /// Whether the track is inactive, which its Mute button says. False for a track without that button, such as a master track.
    public func isInactive() throws -> Bool {
        guard let button = try findButton(.mute) else { return false }
        return try TrackFlag.isInactive(muteState: Self.state(of: .mute, button: button))
    }

    /// Whether the track has `flag` now, by `TrackFlag.state(of:track:buttonState:)`; nil when it does not take part, including when it lacks the button. `buttonPosition` is the button's position guess, as in `findButton(_:position:)`.
    func has(_ flag: TrackFlag, buttonPosition: inout Int?) throws -> Bool? {
        guard let button = try findButton(flag.toggle, position: &buttonPosition) else { return nil }
        return TrackFlag.state(of: flag, track: kind, buttonState: try Self.state(of: flag.toggle, button: button))
    }

    /// Whether the track is frozen; nil when it shows no freeze button, as Edit tracks shorter than Medium do.
    public func frozenState() throws -> Bool? {
        guard let button = try element.children.first(where: { child in
            try child.role == "AXButton" && (try child.name?.lowercased().contains("frozen") ?? false)
        }) else { return nil }
        return try isFrozen(button)
    }

    /// Recheck before pressing so a track that has already thawed stays unfrozen.
    public func unfreeze() async throws -> Bool {
        let button = try control(.freeze)
        guard try isFrozen(button) else { return true }
        try Task.checkCancellation()
        try button.press()
        return try await !ProToolsUpdate.reading(changedFrom: true) { try isFrozen(button) }
    }

    private func isFrozen(_ button: AXElement) throws -> Bool {
        switch try button.name?.lowercased() {
        case "frozen": true
        case "not frozen": false
        default: throw FloError.unexpectedValue("the freeze status of \(name)")
        }
    }

    /// The DSP button is absent on tracks that do not support DSP mode.
    func dspButton() throws -> AXElement? {
        try element.children.first { child in
            try child.role == "AXButton" && child.string("AXIdentifier") == "dspm"
        }
    }

    // MARK: Inserts and sends

    /// The two kinds of slot rows in a strip. The raw value is the word Pro Tools uses in group and button names, for example "Inserts A-E" and "Send selector B".
    public enum SlotKind: String, Sendable {
        case insert = "Insert"
        case send = "Send"
    }

    /// Selector and assignment buttons of slot 0 (A) to 9 (J). Slots A-E and F-J are two groups of ten buttons each. Inserts list the five selectors, then the five assignments; sends alternate selector and assignment.
    public func slotButtons(_ kind: SlotKind, slot: Int) throws -> (selector: AXElement, assignment: AXElement) {
        let groupName = "\(kind.rawValue)s \(slot < 5 ? "A-E" : "F-J")"
        let buttons = try element.required("the \(groupName) view") { try $0.group(groupName) }.buttons
        let position = slot % 5
        let (selector, assignment) = switch kind {
        case .insert: (position, position + 5)
        case .send: (position * 2, position * 2 + 1)
        }
        guard buttons.count > max(selector, assignment) else { throw FloError.notFound("the \(kind.rawValue.lowercased()) \(Self.slotLetter(slot)) buttons") }
        return (buttons[selector], buttons[assignment])
    }

    public nonisolated static func slotLetter(_ slot: Int) -> String {
        String(UnicodeScalar(UInt8(ascii: "A") + UInt8(slot)))
    }

    /// What one slot's two buttons show, with Pro Tools' labels removed as the JXA did (first match only, spaces kept).
    public struct SlotReading: Sendable, Equatable {
        /// The letter after the selector's label, for example " B".
        public let letter: String
        /// The selector's value, such as a send's bus or "inactive"; empty when unassigned.
        public let state: String
        /// The plug-in or send the slot holds, or "unassigned".
        public let assignment: String

        public init(_ kind: SlotKind, selectorName: String, selectorValue: String, assignmentValue: String) {
            letter = selectorName.replacingFirst("\(kind.rawValue) selector", with: "")
            state = selectorValue.replacingFirst("unassigned", with: "")
            assignment = assignmentValue.replacingFirst("\(kind.rawValue) Assignment ", with: "")
        }
    }

    public func slotReading(_ kind: SlotKind, slot: Int) throws -> SlotReading {
        let (selector, assignment) = try slotButtons(kind, slot: slot)
        return SlotReading(kind, selectorName: try selector.name ?? "", selectorValue: try selector.value ?? "", assignmentValue: try assignment.value ?? "")
    }

    // MARK: Pan

    public enum PanControl: Sendable {
        /// The pan knob of a mono track, or the left one of a stereo track.
        case monoOrLeft
        /// The right pan knob of a stereo track; on a mono track its only knob, as in the JXA.
        case right
        /// The MIDI pan of an instrument track, in its Instrument section.
        case instrument
    }

    /// The slider for `control`.
    public func pan(_ control: PanControl) throws -> AXElement {
        switch control {
        case .monoOrLeft, .right:
            let knobs = try panKnobs()
            let index = control == .right && knobs.count > 1 ? 1 : 0
            guard knobs.count > index else { throw FloError.notFound("the pan knob") }
            return knobs[index]
        case .instrument:
            return try instrumentSlider("MIDI Pan indicator", requiredAs: "the MIDI pan")
        }
    }

    /// Mono tracks have one "Pan Knob", stereo tracks "Left Pan Knob" and "Right Pan Knob". Tracks without panning, such as a MIDI track, have none.
    public func panKnobs() throws -> [AXElement] {
        try element.sliders.filter { try $0.name?.contains("Pan Knob") == true }
    }

    // MARK: Faders

    public enum Fader: Sendable {
        case volume
        /// The peak hold readout next to the level meter; pressing it clears the hold.
        case peak
        /// The MIDI volume of an instrument track, in its Instrument section.
        case instrumentVolume
    }

    public func fader(_ fader: Fader) throws -> AXElement {
        switch fader {
        case .volume: try element.required("the volume fader") { try $0.child(role: "AXSlider", name: "Volume") }
        case .peak: try element.required("the peak meter") { _ in try peakMeter() }
        case .instrumentVolume: try instrumentSlider("MIDI Volume indicator", requiredAs: "the MIDI volume")
        }
    }

    /// The peak hold level in dB, for example -3.1 for "minus 3.1"; nil for "minus ∞" and for a track without a peak meter.
    public func peakDecibels() throws -> Double? {
        guard let peak = try peakMeter(), let text = try peak.valueDescription else { return nil }
        return Self.decibels(meterReading: text)
    }

    /// The peak hold slider, nil for a track without one, such as a MIDI track.
    private func peakMeter() throws -> AXElement? {
        try element.child(role: "AXSlider", name: "Peak")
    }

    /// A level as Pro Tools reads it out, "minus 3.1" for the peak hold or "minus 3 db" for gain reduction, in dB. Nil for a reading without a finite number, such as "minus ∞".
    public nonisolated static func decibels(meterReading text: String) -> Double? {
        var number = Substring(text)
        if number.hasSuffix(" db") { number = number.dropLast(" db".count) }
        let negative = number.hasPrefix("minus ")
        if negative { number = number.dropFirst("minus ".count) }
        guard let value = Double(number), value.isFinite else { return nil }
        return negative ? -value : value
    }

    // MARK: Meters

    public enum Meter: Sendable {
        /// The track's level meter; empty when there is no signal.
        case level
        /// The gain reduction meter, shown when a dynamics plug-in is inserted, for example "minus 3 db".
        case gainReduction
    }

    /// The title of the gain reduction meter, the one meter button that has a title.
    private static let gainReductionTitle = "Gain Reduction"

    /// Both meters are buttons whose role description is "Level Meter"; only the gain reduction one has a title (checked live on the Master track, 2026-11-02). The JXA took the first "Level Meter" button for the level meter, which comes first.
    public func meter(_ meter: Meter) throws -> AXElement {
        switch meter {
        case .level:
            try element.required("the level meter") { try $0.buttons.first { try $0.roleDescription == "Level Meter" && $0.name != Self.gainReductionTitle } }
        case .gainReduction:
            try element.required("the gain reduction meter") { try $0.button(Self.gainReductionTitle) }
        }
    }

    // MARK: Menus and fields

    /// Pop-up buttons, buttons and fields that commands read and press. Names were checked live on 2026-11-02 (Pro Tools 2025); several end in a line break and the current setting, for example "Audio Input Path selector\n\"no input\"".
    public enum Control: Sendable {
        case automationMode, group, input, output, instrumentInput, instrumentOutput, trackName, comments
        /// Edit window only.
        case playlist, timebase, trackView, trackOptions, freeze, elasticAudioPlugIn, elasticAudioSelector
    }

    /// The element for `control`. Matching ignores case, as JXA's `_contains` did. Input and output are the MIDI selectors on a MIDI track and the audio paths on other tracks.
    public func control(_ control: Control) throws -> AXElement {
        let isMIDI = kind == .midi
        return switch control {
        case .automationMode: try first("the automation mode selector", role: "AXPopUpButton") { $0.contains("automation mode selector") }
        case .group: try first("the group selector", role: "AXButton") { $0.hasPrefix("group id indicator") }
        case .input where isMIDI: try midiSelector("input")
        case .input: try first("the input path selector", role: "AXPopUpButton") { $0.contains("input path") }
        case .output where isMIDI: try midiSelector("output")
        case .output: try first("the output path selector", role: "AXPopUpButton") { $0.contains("output path") }
        case .instrumentInput: try midiSelector("input", in: instrumentSection())
        case .instrumentOutput: try midiSelector("output", in: instrumentSection())
        case .trackName: try first("the track name button", role: "AXPopUpButton") { $0.contains("track name") }
        case .comments: try first("the comments field", role: "AXTextField") { $0.hasPrefix("comments") }
        case .playlist: try first("the playlist selector", role: "AXPopUpButton") { $0.contains("playlist selector") }
        case .timebase: try first("the timebase selector") { $0.contains("timebase selector") }
        case .trackView: try first("the track view selector") { $0.contains("track view selector") }
        case .trackOptions: try first("the track options button", role: "AXPopUpButton") { $0.contains("track options") }
        case .freeze: try first("the freeze button", role: "AXButton") { $0.contains("frozen") }
        // The JXA looked for "Plug-in"; this Pro Tools says "Plugin", so both spellings match.
        case .elasticAudioPlugIn: try first("the Elastic Audio plug-in") { $0.hasPrefix("current elastic audio or ara plug") }
        case .elasticAudioSelector: try first("the Elastic Audio selector") { $0.contains("elastic audio or ara plug") && $0.contains("selector") }
        }
    }

    /// The setting `control` shows, from its name and value. Some controls show it as their value; the others put it after their own label in their name, and the label is removed as the JXA did, which keeps the line break and quotes before the setting. Empty when the control shows none.
    public nonisolated static func shownSetting(_ control: Control, name: String, value: String) -> String {
        switch control {
        case .automationMode, .trackView, .elasticAudioPlugIn, .comments: value
        case .group: name.replacingFirst("Group ID indicator/pop-up", with: "")
        case .input, .instrumentInput: name.replacingFirst("MIDI Input selector", with: "").replacingFirst("Audio Input Path selector", with: "")
        case .output, .instrumentOutput: name.replacingFirst("MIDI Output selector", with: "").replacingFirst("Audio Output Path selector", with: "")
        case .trackName: name.replacingFirst("Track name", with: "")
        case .timebase: name.replacingFirst("Timebase selector", with: "")
        case .trackOptions, .freeze, .playlist, .elasticAudioSelector: name
        }
    }

    private func instrumentSection() throws -> AXElement {
        try element.required("the Instrument section") { try $0.group("Instrument") }
    }

    /// The Instrument section's slider whose name contains `indicator`, such as "MIDI Pan indicator".
    private func instrumentSlider(_ indicator: String, requiredAs what: String) throws -> AXElement {
        try instrumentSection().required(what) { try $0.sliders.first { try $0.name?.contains(indicator) == true } }
    }

    /// The MIDI "input" or "output" selector button, on a MIDI track's strip or in `parent`, an instrument track's Instrument section.
    private func midiSelector(_ direction: String, in parent: AXElement? = nil) throws -> AXElement {
        try first("the MIDI \(direction) selector", role: "AXButton", in: parent) { $0.contains("midi \(direction) selector") }
    }

    /// The first child of `parent` (the strip by default) with `role` (any role if nil) whose lowercased name passes `matches`.
    private func first(_ what: String, role: String? = nil, in parent: AXElement? = nil, _ matches: (String) -> Bool) throws -> AXElement {
        try (parent ?? element).required(what) { parent in
            try parent.children.first { child in
                guard let name = try child.name, matches(name.lowercased()) else { return false }
                return try role == nil || child.role == role
            }
        }
    }
}

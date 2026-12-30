import FloEngine
import FloProTools
import FloSystem

/// Controller values are kept independently, as on conventional pitch and modulation wheels.
struct MIDIKeyboardValues: Equatable, Sendable {
    static let pitchStep = 512
    static let modulationStep = 8
    private(set) var pitch = 8192
    private(set) var modulation = 0

    enum Action: Equatable, Sendable {
        case pitchDown, pitchCenter, pitchUp, modulationUp, modulationZero, modulationDown

        var repeats: Bool {
            switch self {
            case .pitchCenter, .modulationZero: false
            default: true
            }
        }

        // If a key-up event is lost, a held controller must stop at a bounded number of steps.
        var maxUnverifiedRepeats: Int {
            switch self {
            case .pitchDown, .pitchUp: 31
            case .modulationDown, .modulationUp: 15
            case .pitchCenter, .modulationZero: 0
            }
        }
    }

    mutating func apply(_ action: Action) -> MIDIControllerMessage? {
        switch action {
        case .pitchDown, .pitchUp:
            let next = min(16_383, max(0, pitch + (action == .pitchUp ? Self.pitchStep : -Self.pitchStep)))
            guard next != pitch else { return nil }
            pitch = next
            return .pitchBend(pitch)
        case .pitchCenter:
            pitch = 8192
            return .pitchBend(pitch)
        case .modulationDown, .modulationUp:
            let next = min(127, max(0, modulation + (action == .modulationUp ? Self.modulationStep : -Self.modulationStep)))
            guard next != modulation else { return nil }
            modulation = next
            return .modulation(modulation)
        case .modulationZero:
            modulation = 0
            return .modulation(modulation)
        }
    }
}

/// Sends controller events on MIDI channel 1, only from the six scoped Pro Tools commands.
actor MIDIKeyboardController {
    private let source = VirtualMIDISource(name: MIDIKeyboardInput.sourceName, persistentID: 0x464C4D4B)
    private var values = MIDIKeyboardValues()

    func start() async throws { try await source.start() }

    func apply(_ action: MIDIKeyboardValues.Action) async throws {
        var next = values
        guard let message = next.apply(action) else { return }
        try Task.checkCancellation()
        try await source.send(message)
        values = next
    }

    func reset() { values = MIDIKeyboardValues() }
}

enum MIDIKeyboard {
    @MainActor
    static func commands(_ controller: MIDIKeyboardController) -> [Command] {
        let definitions: [(CommandID, String, String, String, MIDIKeyboardValues.Action)] = [
            ("midiKeyboard.pitchDown", "Pitch Bend Down", "Lowers pitch bend by 512 units per step, down to 0.", "1", .pitchDown),
            ("midiKeyboard.pitchCenter", "Pitch Bend Center", "Restores the pitch bend to its neutral value of 8192.", "2", .pitchCenter),
            ("midiKeyboard.pitchUp", "Pitch Bend Up", "Raises pitch bend by 512 units per step, up to 16383.", "3", .pitchUp),
            ("midiKeyboard.modulationUp", "Modulation Up", "Raises the modulation wheel by 8 units per step, up to 127.", "4", .modulationUp),
            ("midiKeyboard.modulationZero", "Modulation Reset", "Returns the modulation wheel to 0.", "5", .modulationZero),
            ("midiKeyboard.modulationDown", "Modulation Down", "Lowers the modulation wheel by 8 units per step, down to 0.", "6", .modulationDown)
        ]
        return definitions.map { id, name, summary, key, action in
            let scope = Scope.windows([.midiKeyboard])
            let body: CommandBody = { _ in try await controller.apply(action) }
            if action.repeats {
                return .repeatingWhileHeld(id, name, summary: summary, scope: scope, triggers: [.key(key)], unverifiedRepeatLimit: action.maxUnverifiedRepeats, body: body)
            }
            return Command(id, name, summary: summary, scope: scope, triggers: [.key(key)], body: body)
        }
    }
}

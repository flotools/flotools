import Testing
@testable import FloEngine
@testable import FloFeatures
@testable import FloProTools
@testable import FloSystem

@Suite struct MIDIKeyboardTests {
    @Test func standardMIDI1ChannelOnePackets() {
        #expect(MIDIControllerMessage.pitchBend(0).word == 0x20E0_0000)
        #expect(MIDIControllerMessage.pitchBend(8192).word == 0x20E0_0040)
        #expect(MIDIControllerMessage.pitchBend(16383).word == 0x20E0_7F7F)
        #expect(MIDIControllerMessage.pitchBend(8192 + 512).word == 0x20E0_0044)
        #expect(MIDIControllerMessage.modulation(0).word == 0x20B0_0100)
        #expect(MIDIControllerMessage.modulation(8).word == 0x20B0_0108)
        #expect(MIDIControllerMessage.modulation(127).word == 0x20B0_017F)
    }

    @Test func valuesStepClampAndResetIndependently() {
        var values = MIDIKeyboardValues()
        #expect(values.apply(.pitchDown) == .pitchBend(7680))
        #expect(values.apply(.modulationUp) == .modulation(8))
        #expect(values.apply(.pitchUp) == .pitchBend(8192))
        #expect(values.modulation == 8)
        for _ in 0..<40 { _ = values.apply(.pitchUp) }
        #expect(values.pitch == 16383)
        #expect(values.apply(.pitchUp) == nil)
        for _ in 0..<40 { _ = values.apply(.pitchDown) }
        #expect(values.pitch == 0)
        #expect(values.apply(.pitchDown) == nil)
        #expect(values.apply(.pitchCenter) == .pitchBend(8192))
        #expect(values.apply(.pitchCenter) == .pitchBend(8192))
        for _ in 0..<20 { _ = values.apply(.modulationUp) }
        #expect(values.modulation == 127)
        #expect(values.apply(.modulationUp) == nil)
        for _ in 0..<20 { _ = values.apply(.modulationDown) }
        #expect(values.modulation == 0)
        #expect(values.apply(.modulationDown) == nil)
        #expect(values.apply(.modulationZero) == .modulation(0))
    }

    @MainActor @Test func musicalKeyboardCommandsAreScopedAndBounded() throws {
        let engine = FloFeatures.makeEngine()
        let keyboard = FrontContext(bundleID: ProToolsApp.bundleID, windowTitle: "MIDI Keyboard")
        let mix = FrontContext(bundleID: ProToolsApp.bundleID, windowTitle: "Mix: Test")
        let finder = FrontContext(bundleID: "com.apple.finder", windowTitle: "MIDI Keyboard")
        let names = ["pitchDown", "pitchCenter", "pitchUp", "modulationUp", "modulationZero", "modulationDown"]
        let limits = [31, 0, 31, 15, 0, 15]
        for (index, name) in names.enumerated() {
            let key = try #require(KeyCombo(String(index + 1)))
            let command = try #require(engine.candidates(for: key, in: keyboard).first)
            #expect(command.id == CommandID("midiKeyboard." + name))
            #expect(engine.candidates(for: key, in: mix).first?.id != command.id)
            #expect(engine.candidates(for: key, in: finder).isEmpty)
            if case .repeating(_, let limit) = command.action {
                #expect(limits[index] > 0)
                #expect(limit == limits[index])
            } else {
                #expect(limits[index] == 0)
            }
        }
        let note = try #require(KeyCombo("A"))
        #expect(engine.candidates(for: note, in: keyboard).isEmpty)
    }
}

@Suite struct MIDIInputSetupTests {
    @Test func onlyKnownAndUnambiguousCheckboxCanBeChanged() {
        #expect(MIDIKeyboardInput.decide(["0"]) == .enable)
        #expect(MIDIKeyboardInput.decide(["1"]) == .alreadyEnabled)
        #expect(MIDIKeyboardInput.decide([]) == .unavailable)
        #expect(MIDIKeyboardInput.decide(["0", "1"]) == .unavailable)
        #expect(MIDIKeyboardInput.decide([nil]) == .unavailable)
        #expect(MIDIKeyboardInput.decide(["2"]) == .unavailable)
    }

    @Test func automaticSetupOncePerProcessAndNeverAfterSuccess() {
        var policy = MIDIInputSetupPolicy()
        let mix = FrontContext(bundleID: ProToolsApp.bundleID, windowTitle: "Mix: Test", processID: 10)
        let edit = FrontContext(bundleID: ProToolsApp.bundleID, windowTitle: "Edit: Test", processID: 11)
        let dialog = FrontContext(bundleID: ProToolsApp.bundleID, windowTitle: "MIDI Input Devices", processID: 10)
        #expect(policy.shouldAttempt(configured: false, enabled: true, context: mix))
        #expect(!policy.shouldAttempt(configured: true, enabled: true, context: mix))
        #expect(!policy.shouldAttempt(configured: false, enabled: false, context: mix))
        #expect(!policy.shouldAttempt(configured: false, enabled: true, context: dialog))
        #expect(!policy.shouldAttempt(configured: false, enabled: true, context: FrontContext()))
        policy.begin(pid: 10)
        #expect(!policy.shouldAttempt(configured: false, enabled: true, context: mix))
        #expect(policy.shouldAttempt(configured: false, enabled: true, context: edit))
        policy.resetAttempt()
        #expect(policy.shouldAttempt(configured: false, enabled: true, context: mix))
    }

    @MainActor @Test func successfulSetupSurvivesRelaunch() {
        let suite = TestDefaults("MIDIInputSetup")
        #expect(!PreferencesStore(defaults: suite.defaults).midiKeyboardInputConfigured)
        PreferencesStore(defaults: suite.defaults).midiKeyboardInputConfigured = true
        #expect(PreferencesStore(defaults: suite.defaults).midiKeyboardInputConfigured)
        PreferencesStore(defaults: suite.defaults).midiKeyboardInputConfigured = false
        #expect(!PreferencesStore(defaults: suite.defaults).midiKeyboardInputConfigured)
    }
}

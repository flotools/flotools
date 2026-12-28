import CoreGraphics
import CoreText
import Testing
@testable import FloEngine
@testable import FloSystem
@testable import FloProTools
@testable import FloFeatures

// One at a time: recognizing text in several pictures at once takes the threads that tests of hold times need.
@Suite(.serialized) struct DelayCompensationTests {
    private func text(_ string: String, x: CGFloat, y: CGFloat) -> RecognizedText {
        RecognizedText(string, box: CGRect(x: x, y: y - 0.05, width: 0.3, height: 0.1))
    }

    private func color(_ red: Int, _ green: Int, _ blue: Int) -> ScreenPicture.Color { .init(red: red, green: green, blue: blue) }

    @Test func colorIsSpokenFirst() {
        #expect(InspectorDelay.text(DelayReading(state: .orange, delay: "4936", adjustment: .init(offset: "0", compensation: "0"))) == "Orange, delay 4936, offset 0, compensation 0")
        #expect(InspectorDelay.text(DelayReading(state: .dimmed, delay: "0", adjustment: .init(offset: "-12", compensation: "2.04")), isInactive: true) == "Inactive track, delay 0, offset -12, compensation 2.04")
        #expect(InspectorDelay.text(DelayReading(state: .dimmed, delay: "240", adjustment: .init(offset: "0", compensation: "0"))) == "Gray, delay reporting bypassed, delay 240, offset 0, compensation 0")
    }

    @Test func editingTheOffsetIsAnnouncedWithTheTrack() {
        #expect(InspectorDelay.editingText(track: "Vocal 1 C7 - Audio Track ", offset: "-12") == "Editing delay offset, Vocal 1 C7 - Audio Track, now -12. Return or Escape to finish")
        #expect(InspectorDelay.editingText(track: "Vocal 1 C7 - Audio Track ", offset: nil) == "Editing delay offset, Vocal 1 C7 - Audio Track, current value not readable. Return or Escape to finish")
    }

    @Test func delayCompensationOffInTheOptionsMenuIsAnnounced() throws {
        try ProToolsApp.requireDelayCompensation(isOn: true)
        let error = try #require(throws: FloError.self) { try ProToolsApp.requireDelayCompensation(isOn: false) }
        #expect(SpokenError.text(for: error) == "Could not use Delay Compensation, because it is unchecked in the Options menu.")
    }

    @Test func turningOnTheViewIsSaidBeforeTheResult() {
        #expect(InspectorDelay.viewText(turnedOn: true) == "Delay Compensation view turned on. ")
        #expect(InspectorDelay.viewText(turnedOn: false) == "")
    }

    @Test func theEndOfEditingIsAnnounced() {
        #expect(InspectorDelay.endText(.entered, offset: "10") == "Entered, offset 10")
        #expect(InspectorDelay.endText(.cancelled, offset: "0") == "Cancelled, offset 0")
        #expect(InspectorDelay.endText(.clicked, offset: "0") == "Stopped editing delay offset, offset 0")
        #expect(InspectorDelay.endText(.entered, offset: nil) == "Entered, the offset could not be read")
        #expect(InspectorDelay.endText(nil, offset: nil) == "Stopped editing delay offset")
    }

    @Test func onlyReturnEnterAndEscapeEndTyping() {
        #expect(TypingEnd(keyCode: 36, modifiers: []) == .entered)
        #expect(TypingEnd(keyCode: 76, modifiers: [.numericPad]) == .entered)
        #expect(TypingEnd(keyCode: 53, modifiers: []) == .cancelled)
        // The digit 1, and Return with VoiceOver's modifiers.
        #expect(TypingEnd(keyCode: 18, modifiers: []) == nil)
        #expect(TypingEnd(keyCode: 36, modifiers: [.control, .option]) == nil)
    }

    /// Digits must reach the open field rather than speak inserts.
    @MainActor @Test func noKeyIsTakenWhileTheOffsetIsEdited() {
        let engine = FloFeatures.makeEngine()
        let mix = FrontContext(bundleID: ProToolsApp.bundleID, windowTitle: "Mix: Session", windowNumber: 1, processID: 1)
        #expect(!engine.activeCommands(in: mix).isEmpty)
        engine.suspend(InspectorDelay.editing)
        #expect(engine.activeCommands(in: mix).isEmpty)
        engine.resume(InspectorDelay.editing)
        #expect(!engine.activeCommands(in: mix).isEmpty)
    }

    @Test func comparesTwoPicturesInOneRow() throws {
        func picture(caretAt caret: CGRect?) throws -> ScreenPicture {
            let context = try #require(CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
            context.setFillColor(red: 0.4, green: 0.8, blue: 0.6, alpha: 1)
            if let caret { context.fill(caret) }
            return try ScreenPicture(#require(context.makeImage()))
        }
        let before = try picture(caretAt: nil), middle = CGRect(x: 0, y: 1.0 / 3, width: 1, height: 1.0 / 3)
        #expect(try picture(caretAt: nil).change(from: before, in: middle) == 0)
        // A text cursor one pixel wide in the middle row, then one in another row.
        #expect(try picture(caretAt: CGRect(x: 60, y: 24, width: 1, height: 12)).change(from: before, in: middle) > 0.002)
        #expect(try picture(caretAt: CGRect(x: 60, y: 4, width: 1, height: 12)).change(from: before, in: middle) == 0)
    }

    /// Colors measured in a Mix window picture on 2026-12-27, except red, which has not been seen live.
    @Test func readsTheDelayColor() {
        #expect(DelayReading.State(color(96, 187, 144)) == .green)
        #expect(DelayReading.State(color(27, 122, 78)) == .green)
        #expect(DelayReading.State(color(210, 157, 75)) == .orange)
        #expect(DelayReading.State(color(48, 86, 64)) == .dimmed)
        #expect(DelayReading.State(color(220, 50, 40)) == .red)
        #expect(DelayReading.State(color(40, 95, 216)) == nil)
    }

    @Test func findsEachRowsNumber() throws {
        let texts = [text("dly", x: 0.1, y: 0.3), text("240", x: 0.6, y: 0.3), text("+/- -12", x: 0.1, y: 0.5), text("cmp", x: 0.1, y: 0.7), text("3672", x: 0.6, y: 0.7)]
        let rows = try #require(DelayRows(texts))
        #expect(DelayRows.Row.allCases.map { rows.number($0, in: texts) } == ["240", "-12", "3672"])
    }

    @Test func missingOrDoubledLabelsAreNotRead() {
        let delay = text("dly", x: 0.1, y: 0.3), compensation = text("cmp", x: 0.1, y: 0.7)
        #expect(DelayRows([delay]) == nil)
        #expect(DelayRows([compensation]) == nil)
        #expect(DelayRows([delay, delay, compensation]) == nil)
        #expect(DelayRows([text("cmp", x: 0.1, y: 0.3), text("dly", x: 0.1, y: 0.7)]) == nil)
    }

    @Test func unclearNumbersAreNotGuessed() {
        #expect(DelayRows.number(in: [text("O", x: 0.6, y: 0.5)]) == "0")
        #expect(DelayRows.number(in: [text("2O48", x: 0.6, y: 0.5)]) == nil)
        #expect(DelayRows.number(in: [text("24", x: 0.4, y: 0.5), text("48", x: 0.7, y: 0.5)]) == nil)
        #expect(DelayRows.agreed("240", "240") == "240")
        #expect(DelayRows.agreed(nil, "0") == "0")
        #expect(DelayRows.agreed("240", "248") == nil)
        #expect(DelayRows.agreed(nil, nil) == nil)
    }

    /// Positions as in the Mix window on 2026-12-27, where the first track after the Track List was reported as not in view.
    @Test func tracksRightOfTheTrackListAreInView() {
        let window = CGRect(x: 0, y: 25, width: 2560, height: 1330)
        func isInView(x: CGFloat, y: CGFloat = 1115, trackListEnd: CGFloat? = 239) -> Bool {
            ProToolsApp.isInView(name: CGRect(x: x, y: y, width: 73, height: 15), window: window, trackListEnd: trackListEnd)
        }
        #expect(isInView(x: 250))
        #expect(isInView(x: 2480))
        // Under the Track List, partly under it, off either side, and below the window.
        #expect(!isInView(x: 88))
        #expect(!isInView(x: 200))
        #expect(!isInView(x: -74))
        #expect(!isInView(x: 2500))
        #expect(!isInView(x: 250, y: 1350))
        #expect(isInView(x: 88, trackListEnd: nil))
    }

    @Test func onlyAWindowOverAllOfMixHidesIt() {
        let mix = AppWindows.Window(pid: 1, layer: 0, frame: CGRect(x: 0, y: 25, width: 2560, height: 1330))
        func isHidden(behind windows: [AppWindows.Window]) -> Bool { AppWindows.isHidden(windowAt: mix.frame, pid: 1, in: windows + [mix]) }
        #expect(!isHidden(behind: []))
        // The Edit window as it was on 2026-12-27, then one over all of Mix.
        #expect(!isHidden(behind: [.init(pid: 1, layer: 0, frame: CGRect(x: 0, y: 38, width: 1500, height: 879))]))
        #expect(isHidden(behind: [.init(pid: 1, layer: 0, frame: CGRect(x: 0, y: 24, width: 2560, height: 1400))]))
        // The VoiceOver cursor's window covers the whole screen.
        #expect(!isHidden(behind: [.init(pid: 2, layer: 2998, frame: CGRect(x: -1512, y: 0, width: 4072, height: 1440))]))
    }

    /// Layers as listed by the window server on 2026-12-27.
    @Test func onlyWindowsOverTheTrackCoverIt() {
        let mix = AppWindows.Window(pid: 1, layer: 0, frame: CGRect(x: 0, y: 25, width: 2560, height: 1330))
        let area = CGRect(x: 250, y: 1130, width: 80, height: 60)
        let over = CGRect(x: 300, y: 1000, width: 400, height: 300), beside = CGRect(x: 600, y: 200, width: 400, height: 300)
        func isUncovered(_ windows: [AppWindows.Window]) -> Bool {
            AppWindows.isUncovered(area, ofWindowAt: mix.frame, pid: 1, in: windows)
        }
        let voiceOver = AppWindows.Window(pid: 2, layer: 2998, frame: CGRect(x: -1512, y: 0, width: 4072, height: 1440))
        #expect(isUncovered([voiceOver, mix]))
        #expect(isUncovered([.init(pid: 1, layer: 0, frame: beside), mix]))
        #expect(isUncovered([mix, .init(pid: 1, layer: 0, frame: over)]))
        // A plug-in window, another app's window and its floating palette.
        #expect(!isUncovered([.init(pid: 1, layer: 0, frame: over), mix]))
        #expect(!isUncovered([.init(pid: 3, layer: 0, frame: over), mix]))
        #expect(!isUncovered([.init(pid: 3, layer: 8, frame: over), mix]))
        #expect(!isUncovered([voiceOver]))
    }

    @Test func copiesMustAllReadTheSame() {
        #expect(ScreenPicture.repeated("0000", copies: 4) == "0")
        #expect(ScreenPicture.repeated("493649364936", copies: 3) == "4936")
        #expect(ScreenPicture.repeated("0O00", copies: 4) == nil)
        #expect(ScreenPicture.repeated("000", copies: 4) == nil)
        #expect(ScreenPicture.repeated("", copies: 4) == nil)
    }

    @Test func masterTracksHaveTheirOwnWording() {
        #expect(InspectorDelay.text(DelayReading(state: .green, delay: "0", adjustment: nil)) == "Green, delay 0. Master tracks have no offset or compensation")
    }

    @Test func tracksWithoutDelayCompensationSaySo() {
        for (name, text) in [("Drums - VCA Track ", "VCA tracks have no delay compensation"), ("Keys - MIDI Track ", "MIDI tracks have no delay compensation"), ("Strings - Basic Folder Track ", "Basic folder tracks have no delay compensation")] {
            #expect(InspectorDelay.missingText(track: name) == text)
            #expect(InspectorDelay.missingOffsetText(track: name) == text)
        }
        // A master track still has a delay to speak.
        #expect(InspectorDelay.missingText(track: "Master 1 - Master Track ") == nil)
        #expect(InspectorDelay.missingOffsetText(track: "Master 1 - Master Track ") == "Master tracks have no offset or compensation")
        // Routing folders have it, and the user's own name does not count.
        for name in ["Backing - Routing Folder Track ", "Kick - Audio Track ", "Verb - Aux Track ", "Synth - Inst Track ", "Lead - VCA Track - Audio Track "] {
            #expect(InspectorDelay.missingOffsetText(track: name) == nil)
        }
    }

    private static let orange = CGColor(srgbRed: 0.85, green: 0.62, blue: 0.27, alpha: 1)
    private static let green = CGColor(srgbRed: 0.38, green: 0.73, blue: 0.56, alpha: 1)
    private static let blue = CGColor(srgbRed: 0.16, green: 0.37, blue: 0.85, alpha: 1)

    /// Draws the view at the size it has on a standard display.
    private func drawnView(_ rows: [(label: String, value: String, color: CGColor)]) throws -> ScreenPicture {
        let context = try #require(CGContext(data: nil, width: 78, height: 54, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.05, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 78, height: 54))
        for (index, row) in rows.enumerated() {
            let baseline = 38 - 13 * index
            func line(_ string: String) -> CTLine {
                let attributes = [kCTFontAttributeName: CTFontCreateWithName("Helvetica" as CFString, 11, nil), kCTForegroundColorAttributeName: row.color] as CFDictionary
                return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes))
            }
            context.textPosition = CGPoint(x: 6, y: baseline)
            CTLineDraw(line(row.label), context)
            let number = line(row.value)
            context.textPosition = CGPoint(x: 70 - CTLineGetTypographicBounds(number, nil, nil, nil), y: Double(baseline))
            CTLineDraw(number, context)
        }
        return try ScreenPicture(#require(context.makeImage()))
    }

    @Test func readsADrawnView() throws {
        let picture = try drawnView([("dly", "4936", Self.orange), ("+/-", "0", Self.orange), ("cmp", "0", Self.blue)])
        #expect(try DelayReading(picture, of: "Snare - Audio Track ") == DelayReading(state: .orange, delay: "4936", adjustment: .init(offset: "0", compensation: "0")))
    }

    @Test(arguments: ["0", "8", "1024", "14489"]) func readsADrawnMasterTrack(delay: String) throws {
        let picture = try drawnView([("dly", delay, Self.green)])
        #expect(try DelayReading(picture, of: "Master 1 - Master Track ") == DelayReading(state: .green, delay: delay, adjustment: nil))
        #expect(throws: FloError.notFound(DelayRows.viewName)) { try DelayReading(picture, of: "Snare - Audio Track ") }
    }

    /// A hidden view must count as not found, so that Y shows it, rather than as an unreadable delay.
    @Test func aMasterTrackWithoutTheViewIsNotRead() throws {
        for picture in [try drawnView([]), try drawnView([("", "", Self.green)]), try drawnView([("Bass", "", Self.green)])] {
            #expect(throws: FloError.notFound(DelayRows.viewName)) { try DelayReading(picture, of: "Master 1 - Master Track ") }
        }
    }

    @Test func overviewKeepsRedAndOrangeTracks() throws {
        var overview = DelayOverview()
        let red = CGColor(srgbRed: 0.86, green: 0.2, blue: 0.16, alpha: 1)
        for (name, value, color) in [("Kick - Audio Track ", "240", Self.green), ("Snare - Audio Track ", "4936", Self.orange), ("Verb - Aux Track ", "16500", red)] {
            try overview.add(try drawnView([("dly", value, color), ("+/-", "0", color), ("cmp", "0", Self.blue)]), of: name)
        }
        try overview.add(try drawnView([]), of: "Bass - Audio Track ")
        #expect(overview == DelayOverview(red: [.init(track: "Verb - Aux Track ", delay: "16500")], orange: [.init(track: "Snare - Audio Track ", delay: "4936")], unread: 1))
    }

    @Test func overviewSpeaksRedFirst() {
        let red = DelayOverview.Entry(track: "Verb - Aux Track ", delay: "16500"), orange = DelayOverview.Entry(track: "Snare - Audio Track ", delay: "4936")
        #expect(TrackStatus.delayText(.init(red: [red], orange: [orange])) == "One red track, Verb - Aux, delay 16500. One orange track, Snare - Audio, delay 4936.")
        #expect(TrackStatus.delayText(.init(orange: [orange, .init(track: "Tom - Audio Track ", delay: nil)])) == "No red tracks. Two orange tracks, Snare - Audio, delay 4936. Tom - Audio.")
        #expect(TrackStatus.delayText(.init(unread: 1)) == "No red tracks. No orange tracks. Could not read 1 track.")
    }

    @Test func wheelPixelsFollowTheMeasuredSpeed() {
        #expect(ProToolsApp.wheelPixels(for: -300, pointsPerPixel: 1) == -300)
        #expect(ProToolsApp.wheelPixels(for: -300, pointsPerPixel: 0.5) == -600)
        // A window that scrolls the other way is followed too.
        #expect(ProToolsApp.wheelPixels(for: -300, pointsPerPixel: -1) == 300)
        // Never zero, which would do nothing, and never beyond what an event may hold.
        #expect(ProToolsApp.wheelPixels(for: -3, pointsPerPixel: 10) == -1)
        #expect(ProToolsApp.wheelPixels(for: 9000, pointsPerPixel: 0.001) == 10_000)
    }

    /// Blue and green were measured in a Mix window picture on 2026-12-27. Red has not been seen live.
    @Test func readsTheCompensationColor() {
        #expect(CompensationReading.State(color(40, 95, 216)) == .alwaysOn)
        #expect(CompensationReading.State(color(96, 187, 144)) == .on)
        #expect(CompensationReading.State(color(220, 50, 40)) == .overLimit)
        #expect(CompensationReading.State(color(48, 86, 64)) == .bypassed)
        #expect(CompensationReading.State(color(20, 45, 95)) == .bypassed)
        #expect(CompensationReading.State(nil) == .bypassed)
        #expect(CompensationReading.State(color(210, 157, 75)) == nil)
    }

    @Test func readsTheCompensationOfADrawnView() throws {
        func reading(_ color: CGColor) throws -> CompensationReading {
            try CompensationReading(drawnView([("dly", "0", Self.green), ("+/-", "0", Self.green), ("cmp", "9216", color)]), of: "Kick - Audio Track ")
        }
        #expect(try reading(Self.blue) == CompensationReading(state: .alwaysOn, compensation: "9216"))
        #expect(try reading(Self.green) == CompensationReading(state: .on, compensation: "9216"))
        #expect(try reading(CGColor(gray: 0.5, alpha: 1)) == CompensationReading(state: .bypassed, compensation: "9216"))
    }

    @Test func compensationIsSpokenByTrackKind() {
        func text(_ state: CompensationReading.State, _ track: String = "Kick - Audio Track ") -> String {
            InspectorDelay.text(CompensationReading(state: state, compensation: "9216"), track: track)
        }
        #expect(text(.alwaysOn) == "Blue, compensation always on, 9216")
        #expect(text(.on) == "Green, compensation automatic, 9216")
        #expect(text(.on, "Verb - Aux Track ") == "Green, compensation on, 9216")
        #expect(text(.bypassed, "Verb - Aux Track ") == "Gray, compensation bypassed")
        #expect(text(.overLimit) == "Red, over the limit, not compensated")
    }

    @Test func theMuteButtonTellsAnInactiveTrack() {
        #expect(TrackFlag.isInactive(muteState: "Inactive"))
        #expect(TrackFlag.isInactive(muteState: "inactive"))
        #expect(!TrackFlag.isInactive(muteState: ""))
        #expect(!TrackFlag.isInactive(muteState: "Explicit Mute"))
    }
}

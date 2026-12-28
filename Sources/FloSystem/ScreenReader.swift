import CoreGraphics
import ScreenCaptureKit
import Vision

/// Reads text and colors from a picture of another app's window, for controls the app does not expose to Accessibility. Needs the Screen Recording permission, which is asked for on first use, not at launch. Pictures stay in memory: they are never logged, saved or sent.
public enum ScreenReader {
    public nonisolated static func isAllowed() -> Bool { CGPreflightScreenCaptureAccess() }

    /// Asks macOS for the permission. macOS shows its dialog only once; later the user has to turn it on in System Settings.
    public nonisolated static func requestAccess() { CGRequestScreenCaptureAccess() }

    /// The part `area` (global points, origin at the top left) of app `pid`'s window titled `title` at `frame`. Windows of other apps in front of it are not in the picture.
    public static func picture(of area: CGRect, windowTitled title: String, frame: CGRect, pid: pid_t) async throws -> ScreenPicture {
        try await pictures(of: [area], windowTitled: title, frame: frame, pid: pid)[0]
    }

    /// Several parts of one picture of the window, in the order of `areas`.
    public static func pictures(of areas: [CGRect], windowTitled title: String, frame: CGRect, pid: pid_t) async throws -> [ScreenPicture] {
        guard #available(macOS 14.0, *) else { throw FloError.couldNot("read the screen, which needs macOS 14 or later") }
        guard isAllowed() else {
            requestAccess()
            throw FloError.couldNot("read the screen. Turn on Flo Tools in System Settings, Privacy and Security, Screen Recording")
        }
        let image: CGImage
        do {
            let windows = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).windows.filter {
                $0.owningApplication?.processID == pid && isSameFrame($0.frame, frame)
            }
            // A maximized Mix and Edit window share a frame, so the title decides between them.
            guard let window = windows.first(where: { $0.title == title }) else { throw FloError.notFound("the window on screen") }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let configuration = SCStreamConfiguration()
            configuration.width = Int((frame.width * CGFloat(filter.pointPixelScale)).rounded())
            configuration.height = Int((frame.height * CGFloat(filter.pointPixelScale)).rounded())
            configuration.showsCursor = false
            configuration.ignoreShadowsSingleWindow = true
            configuration.colorSpaceName = CGColorSpace.sRGB
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch let error as FloError {
            throw error
        } catch {
            Log.error(.accessibility, "window picture failed: \(error)")
            throw FloError.couldNot("read the screen")
        }
        let scale = CGFloat(image.width) / frame.width
        return try areas.map { area in
            let pixels = CGRect(x: (area.minX - frame.minX) * scale, y: (area.minY - frame.minY) * scale, width: area.width * scale, height: area.height * scale)
            guard let part = image.cropping(to: pixels.integral) else { throw FloError.couldNot("read the screen") }
            return try ScreenPicture(part)
        }
    }

    private static func isSameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }
}

/// Text found in a picture. `box` is in fractions of the picture with the origin at the top left.
public struct RecognizedText: Sendable, Equatable {
    public let string: String
    public let box: CGRect

    public init(_ string: String, box: CGRect) {
        self.string = string
        self.box = box
    }
}

/// A small picture, enlarged so that text a few pixels high can be recognized.
public struct ScreenPicture: Sendable {
    /// One sRGB color, 0 to 255.
    public struct Color: Sendable, Equatable {
        public let red: Int, green: Int, blue: Int

        public init(red: Int, green: Int, blue: Int) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        var strongest: Int { max(red, green, blue) }
        var saturation: Int { strongest - min(red, green, blue) }
    }

    private static let smallestReadableHeight = 200

    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    init(_ image: CGImage) throws {
        let enlarge = max(1, Int((Double(Self.smallestReadableHeight) / Double(max(1, image.height))).rounded(.up)))
        let (width, height) = (image.width * enlarge, image.height * enlarge)
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let size = CGRect(x: 0, y: 0, width: width, height: height)
        let drawn = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = Self.context(bytes.baseAddress, width: width, height: height) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: size)
            return true
        }
        guard drawn else { throw FloError.couldNot("read the screen") }
        self.width = width
        self.height = height
        pixels = data
    }

    private static func context(_ data: UnsafeMutableRawPointer?, width: Int, height: Int) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func image(_ pixels: [UInt8], width: Int, height: Int) throws -> CGImage {
        var data = pixels
        let made = data.withUnsafeMutableBytes { Self.context($0.baseAddress, width: width, height: height)?.makeImage() }
        guard let made else { throw FloError.couldNot("read the screen") }
        return made
    }

    /// How bright each pixel is from 0 to 255, stretched so that dimmed text is as clear as active text.
    private func brightness(_ columns: Range<Int>, _ rows: Range<Int>) -> [UInt8] {
        let strongest = rows.flatMap { y in columns.map { x in (y * width + x) * 4 } }.map { max(pixels[$0], pixels[$0 + 1], pixels[$0 + 2]) }
        guard let low = strongest.min(), let high = strongest.max(), high > low else { return strongest }
        return strongest.map { UInt8(Int($0 - low) * 255 / Int(high - low)) }
    }

    private static func gray(_ brightness: [UInt8]) -> [UInt8] { brightness.flatMap { [$0, $0, $0, 255] } }

    /// The text in the picture.
    public func text() throws -> [RecognizedText] {
        try Self.text(in: Self.image(Self.gray(brightness(0..<width, 0..<height)), width: width, height: height))
    }

    /// The single word in `box`, for a word as short as one digit, which text recognition misses on its own. The word is recognized several times side by side and returned only when every copy reads the same, so a wrong reading is unlikely to pass. Another number of copies is tried when one gives no reading.
    public func word(in box: CGRect) throws -> String? {
        let columns = Self.range(box.minX, box.maxX, of: width), rows = Self.range(box.minY, box.maxY, of: height)
        let brightness = brightness(columns, rows)
        func isInk(_ x: Int, _ y: Int) -> Bool { brightness[y * columns.count + x] > 110 }
        let inkColumns = (0..<columns.count).filter { x in (0..<rows.count).contains { isInk(x, $0) } }
        let inkRows = (0..<rows.count).filter { y in (0..<columns.count).contains { isInk($0, y) } }
        guard let left = inkColumns.first, let right = inkColumns.last, let top = inkRows.first, let bottom = inkRows.last else { return nil }
        let ink = (width: right - left + 1, height: bottom - top + 1)
        // Digits stand about a fifth of their height apart, so the copies read as one word.
        let step = ink.width + max(1, ink.height / 5), margin = ink.height
        for copies in [4, 3, 2, 5] {
            let sheet = (width: margin * 2 + step * copies, height: ink.height + margin * 2)
            var gray = [UInt8](repeating: 0, count: sheet.width * sheet.height)
            for copy in 0..<copies {
                for y in 0..<ink.height {
                    for x in 0..<ink.width { gray[(margin + y) * sheet.width + margin + copy * step + x] = brightness[(top + y) * columns.count + left + x] }
                }
            }
            let read = try Self.text(in: Self.image(Self.gray(gray), width: sheet.width, height: sheet.height))
            let word = read.sorted { $0.box.minX < $1.box.minX }.map(\.string).joined().filter { $0 != " " }
            if let repeated = Self.repeated(word, copies: copies) { return repeated }
        }
        return nil
    }

    /// The part that `word` repeats exactly `copies` times, or nil.
    static func repeated(_ word: String, copies: Int) -> String? {
        guard !word.isEmpty, word.count % copies == 0 else { return nil }
        let part = String(word.prefix(word.count / copies))
        return String(repeating: part, count: copies) == word ? part : nil
    }

    private static func range(_ from: CGFloat, _ to: CGFloat, of length: Int) -> Range<Int> {
        let start = min(length, max(0, Int(from * CGFloat(length))))
        return start..<min(length, max(start, Int(to * CGFloat(length))))
    }

    /// Language correction is off, because it turns digits into words.
    private static func text(in image: CGImage) throws -> [RecognizedText] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            Log.error(.accessibility, "text recognition failed: \(error)")
            throw FloError.couldNot("read the screen")
        }
        return (request.results ?? []).compactMap { result in
            guard let best = result.topCandidates(1).first else { return nil }
            let box = result.boundingBox
            return RecognizedText(best.string, box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
    }

    /// The share of `box`, 0 to 1, that clearly differs from `earlier`, a picture of the same place. 1 when the sizes differ.
    public func change(from earlier: ScreenPicture, in box: CGRect) -> Double {
        guard width == earlier.width, height == earlier.height else { return 1 }
        let columns = Self.range(box.minX, box.maxX, of: width), rows = Self.range(box.minY, box.maxY, of: height)
        guard !columns.isEmpty, !rows.isEmpty else { return 0 }
        var changed = 0
        for y in rows {
            for x in columns {
                let index = (y * width + x) * 4
                if (index..<index + 3).contains(where: { abs(Int(pixels[$0]) - Int(earlier.pixels[$0])) > 40 }) { changed += 1 }
            }
        }
        return Double(changed) / Double(columns.count * rows.count)
    }

    /// The first line of colored text in `box`, as wide as `box`: the topmost rows that touch each other and hold clearly colored pixels that `isText` accepts. Finds text without recognizing it. Nil when there is none.
    public func firstColoredLine(in box: CGRect, isText: (Color) -> Bool) -> CGRect? {
        let columns = Self.range(box.minX, box.maxX, of: width), rows = Self.range(box.minY, box.maxY, of: height)
        func hasColor(_ y: Int) -> Bool {
            columns.contains { x in
                let index = (y * width + x) * 4
                let color = Color(red: Int(pixels[index]), green: Int(pixels[index + 1]), blue: Int(pixels[index + 2]))
                return color.saturation >= 30 && isText(color)
            }
        }
        guard let top = rows.first(where: hasColor) else { return nil }
        let bottom = rows[top...].first { !hasColor($0) } ?? rows.upperBound
        return CGRect(x: box.minX, y: CGFloat(top) / CGFloat(height), width: box.width, height: CGFloat(bottom - top) / CGFloat(height))
    }

    /// The brightest clearly colored pixel in `box`, which is the inside of a letter rather than its blurred edge. Nil when everything there is gray.
    public func textColor(in box: CGRect) -> Color? {
        var best: Color?
        for y in Self.range(box.minY, box.maxY, of: height) {
            for x in Self.range(box.minX, box.maxX, of: width) {
                let index = (y * width + x) * 4
                let color = Color(red: Int(pixels[index]), green: Int(pixels[index + 1]), blue: Int(pixels[index + 2]))
                if color.saturation >= 30, color.strongest > best?.strongest ?? 0 { best = color }
            }
        }
        return best
    }
}

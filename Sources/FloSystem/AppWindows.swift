import CoreGraphics

/// The windows on screen, from the window server. Reading them needs no permission.
public enum AppWindows {
    struct Window: Equatable {
        let pid: pid_t
        let layer: Int
        let frame: CGRect
    }

    /// Whether the window of `pid` at `frame` shows all of `area`, with no window of any app over it. False when there is no such window.
    public static func isUncovered(_ area: CGRect, ofWindowAt frame: CGRect, pid: pid_t) -> Bool {
        isUncovered(area, ofWindowAt: frame, pid: pid, in: onScreen())
    }

    /// Whether one window in front hides all of the window of `pid` at `frame`. An app may stop drawing a window nobody can see, so a picture of it could be out of date.
    public static func isHidden(windowAt frame: CGRect, pid: pid_t) -> Bool {
        isHidden(windowAt: frame, pid: pid, in: onScreen())
    }

    static func isHidden(windowAt frame: CGRect, pid: pid_t, in windows: [Window]) -> Bool {
        let ordinary = windows.filter { $0.layer < overlays }
        guard let place = ordinary.firstIndex(where: { $0.pid == pid && $0.frame == frame }) else { return false }
        return ordinary[..<place].contains { $0.frame.contains(frame) }
    }

    private static let overlays = Int(CGWindowLevelForKey(.dockWindow))

    /// `windows` is ordered front to back. The Dock's layer and those above it hold full-screen overlays that let clicks through, such as the VoiceOver cursor and Notification Center (seen 2026-12-27), so they do not count.
    static func isUncovered(_ area: CGRect, ofWindowAt frame: CGRect, pid: pid_t, in windows: [Window]) -> Bool {
        let first = windows.first { $0.layer < overlays && $0.frame.intersects(area) }
        return first.map { $0.pid == pid && $0.frame == frame } ?? false
    }

    private static func onScreen() -> [Window] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard window[kCGWindowAlpha as String] as? Double != 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            return Window(pid: pid, layer: layer, frame: frame)
        }
    }
}

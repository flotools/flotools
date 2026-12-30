import FloEngine

/// First-run setup is attempted once per process; successful setup is persistent.
/// Explicit repair clears the attempt. No repeated modal dialogs while working.
struct MIDIInputSetupPolicy {
    private(set) var attemptedPID: Int32?

    func shouldAttempt(configured: Bool, enabled: Bool, context: FrontContext) -> Bool {
        !configured && enabled && context.processID > 0 &&
        context.processID != attemptedPID && context.proToolsWindowKind?.isTrackWindow == true
    }

    mutating func begin(pid: Int32) { attemptedPID = pid }
    mutating func resetAttempt() { attemptedPID = nil }
}

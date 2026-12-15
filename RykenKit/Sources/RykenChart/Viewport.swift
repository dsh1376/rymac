import Foundation

/// The visible time window of a chart, in milliseconds since the recording start.
public struct Viewport: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case entireRecording
        case latest
        case manual
    }

    public var startMs: Double
    public var endMs: Double
    public private(set) var mode: Mode

    /// Narrowest window: 20 ms.
    public static let minimumSpanMs: Double = 20

    public init(startMs: Double = 0, endMs: Double = 10_000, mode: Mode = .entireRecording) {
        self.startMs = startMs
        self.endMs = max(endMs, startMs + Self.minimumSpanMs)
        self.mode = mode
    }

    public var spanMs: Double { endMs - startMs }

    public func x(forMs ms: Double, width: Double) -> Double { (ms - startMs) / spanMs * width }
    public func ms(forX x: Double, width: Double) -> Double { startMs + x / width * spanMs }

    /// Keeps the recording in view from time zero as new points arrive.
    public mutating func fit(dataEndMs: Double) {
        startMs = 0
        endMs = max(dataEndMs, Self.minimumSpanMs)
        mode = .entireRecording
    }

    /// Show nearby samples even when the selected frame is in the open bin.
    public mutating func focus(at ms: Double, intervalMs: Int, dataEndMs: Double) {
        let end = max(ms, dataEndMs, Self.minimumSpanMs)
        let span = min(end, max(1000, Double(intervalMs) * 20))
        startMs = min(max(0, ms - span / 2), end - span)
        endMs = startMs + span
        mode = .manual
    }

    /// Follows the newest points, or freezes the current range if already following.
    public mutating func toggleFollow(dataEndMs: Double) {
        if mode == .latest {
            mode = .manual
            return
        }
        if mode == .entireRecording { self = Viewport(mode: .latest) }
        mode = .latest
        jumpToEnd(dataEndMs: dataEndMs)
    }

    /// Zooms by `factor` (> 1 zooms in) keeping the time under `anchorX` fixed.
    public mutating func zoom(by factor: Double, anchorX: Double, width: Double, dataEndMs: Double) {
        guard factor > 0, width > 0 else { return }
        let anchor = ms(forX: anchorX, width: width)
        let span = min(max(spanMs / factor, Self.minimumSpanMs), max(dataEndMs, Self.minimumSpanMs))
        guard span != spanMs else { return }
        let ratio = anchorX / width
        startMs = anchor - span * ratio
        endMs = startMs + span
        clamp(dataEndMs: dataEndMs)
        if mode != .latest || endMs < dataEndMs { mode = .manual }
    }

    /// Moves the window by `dx` pixels; positive moves to later times.
    public mutating func pan(byPixels dx: Double, width: Double, dataEndMs: Double) {
        guard width > 0, mode != .entireRecording else { return }
        let delta = dx / width * spanMs
        startMs += delta
        endMs += delta
        clamp(dataEndMs: dataEndMs)
        // Panning back to the end resumes following; panning away stops it.
        mode = endMs >= dataEndMs ? .latest : .manual
    }

    /// Updates the visible bounds to match the current data and mode.
    public mutating func track(dataEndMs: Double) {
        switch mode {
        case .entireRecording: fit(dataEndMs: dataEndMs)
        case .latest:
            if dataEndMs > endMs { jumpToEnd(dataEndMs: dataEndMs) }
        case .manual: break
        }
    }

    /// Moves the window, span unchanged, so it ends at the newest data.
    private mutating func jumpToEnd(dataEndMs: Double) {
        let span = spanMs
        endMs = max(dataEndMs, span)
        startMs = endMs - span
    }

    /// Keeps the window inside `[0, max(dataEnd, span)]` without changing its span.
    mutating func clamp(dataEndMs: Double) {
        let span = spanMs
        let limit = max(dataEndMs, span)
        if startMs < 0 { startMs = 0; endMs = span }
        if endMs > limit { endMs = limit; startMs = limit - span }
    }
}

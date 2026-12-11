import Foundation
import RykenData

enum Fmt {
    static func volts(_ v: Float) -> String { String(format: "%.3f V", v) }
    static func amps(_ a: Float) -> String { String(format: "%.3f A", a) }
    static func watts(_ w: Float) -> String { String(format: "%.3f W", w) }
    static func millivoltsAsVolts(_ v: Float) -> String { String(format: "%.2f V", v) }
    static func ampHours(_ ah: Float) -> String { String(format: "%.4f Ah", ah) }
    static func wattHours(_ wh: Float) -> String { String(format: "%.4f Wh", wh) }
    static func temperature(_ t: UInt16?) -> String { t.map { "\($0) °C" } ?? "--" }
    static func elapsed(_ ms: Int64) -> String { TimeText.elapsed(milliseconds: ms) }
    /// "m:ss" or "h:mm:ss", for places where milliseconds are noise.
    static func clock(seconds s: Int64) -> String {
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

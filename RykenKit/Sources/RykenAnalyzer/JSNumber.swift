import Foundation

/// `Number.prototype.toFixed` of the original frontend. Both JS and `printf`
/// round the exact binary value; they differ only on exact ties, where JS
/// picks the larger magnitude and `printf` picks the even digit.
func toFixed(_ x: Double, _ digits: Int) -> String {
    guard x.isFinite else { return "\(x)" }
    let scale = pow(10, Double(digits))
    let scaled = x * scale
    // A tie only when the product is exact and lands on .5.
    let exact = fma(x, scale, -scaled) == 0
    if exact, abs(scaled - scaled.rounded(.towardZero)) == 0.5 {
        let n = scaled.rounded(.toNearestOrAwayFromZero) / scale
        return String(format: "%.\(digits)f", n)
    }
    return String(format: "%.\(digits)f", x)
}

func hex(_ value: some BinaryInteger, width: Int) -> String {
    let s = String(value, radix: 16, uppercase: true)
    return "0x" + String(repeating: "0", count: max(0, width - s.count)) + s
}

func hexBytes(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

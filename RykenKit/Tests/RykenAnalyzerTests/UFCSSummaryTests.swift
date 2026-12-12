import Testing
@testable import RykenAnalyzer

@Suite struct UFCSSummaryTests {
    @Test func requestPowerIsAvailableBeforeOutputCapabilities() throws {
        var s = UFCS.Summary()
        let request: [UInt8] = [0x20, 0x09, 2, 8, 0x10, 0, 0, 0, 0x03, 0x84, 0, 0xC8, 0]
        s.apply(try #require(UFCS.decode(request)))
        #expect(s.request?.requestedPower == 18)
        #expect(s.outputModes.isEmpty)
    }
}

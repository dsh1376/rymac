import Testing
@testable import RykenAnalyzer

/// Builds a PD message the way the tester reports it: SOP byte, header, data objects, CRC.
private func message(type: UInt8, fromSource: Bool, objects: [UInt32] = [], revision: UInt8 = 2, id: UInt8 = 0) -> PD.Message {
    let header = UInt16(type) | UInt16(revision) << 6 | UInt16(fromSource ? 1 : 0) << 8 | UInt16(id & 7) << 9
        | UInt16(objects.count) << 12
    var bytes: [UInt8] = [0xE0, UInt8(header & 0xFF), UInt8(header >> 8)]
    for o in objects { bytes += [UInt8(o & 0xFF), UInt8(o >> 8 & 0xFF), UInt8(o >> 16 & 0xFF), UInt8(o >> 24)] }
    bytes += [0, 0, 0, 0]
    return PD.decode(bytes)!
}

/// Fixed PDO: voltage in 50 mV units, current in 10 mA units, plus flag bits.
private func fixed(_ volts: Double, _ amps: Double, flags: UInt32 = 0) -> UInt32 {
    flags | UInt32(volts * 20) << 10 | UInt32(amps * 100)
}

private func pps(_ lo: Double, _ hi: Double, _ amps: Double) -> UInt32 {
    3 << 30 | UInt32(hi * 10) << 17 | UInt32(lo * 10) << 8 | UInt32(amps * 20)
}

private func request(position: UInt32, operating: Double, max: Double) -> UInt32 {
    position << 28 | UInt32(operating * 100) << 10 | UInt32(max * 100)
}

private func eprChunk(_ number: Int, size: Int, bytes: [UInt8]) -> PD.Message {
    let ext = UInt16(1 << 15) | UInt16(number) << 11 | UInt16(size)
    var payload = [UInt8(ext & 0xFF), UInt8(ext >> 8)] + bytes
    while payload.count % 4 != 0 { payload.append(0) }
    let header = UInt16(17) | 2 << 6 | 1 << 8 | UInt16(payload.count / 4) << 12 | 1 << 15
    return PD.decode([0xE0, UInt8(header & 0xFF), UInt8(header >> 8)] + payload + [0, 0, 0, 0])!
}

private let dualRoleAndUSB: UInt32 = 1 << 29 | 1 << 26
private let eprCapable: UInt32 = 1 << 23

@Suite struct PDSummaryTests {
    @Test func sourceCapabilitiesGiveTagsPowerAndFlags() {
        var s = PD.Summary()
        s.apply(message(type: 1, fromSource: true, objects: [
            fixed(5, 3, flags: dualRoleAndUSB), fixed(9, 3), fixed(20, 5), pps(5, 21, 5),
        ]))
        #expect(s.sourceCapabilities.count == 4)
        #expect(s.sourceRevision == 2)
        #expect(s.hasPPS)
        #expect(!s.eprCapable)
        #expect(s.maxPower == 105)
        #expect(s.sourceFlags?.dualRolePower == true)
        #expect(s.sourceFlags?.usbCommunicationsCapable == true)
        #expect(s.contract == nil)
    }

    @Test func requestFollowsAcceptAndReady() {
        var s = PD.Summary()
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3), fixed(9, 3), fixed(20, 3.25)]))
        s.apply(message(type: 2, fromSource: false, objects: [request(position: 2, operating: 2, max: 3)]))
        #expect(s.contract?.state == .requested)
        #expect(s.contract?.index == 1)
        #expect(s.contract?.pdo == PD.PowerDataObject(fixed(9, 3)))
        #expect(s.contract?.requestedPower == 18)
        s.apply(message(type: 1, fromSource: false)) // GoodCRC is ignored
        s.apply(message(type: 3, fromSource: true))
        #expect(s.contract?.state == .accepted)
        s.apply(message(type: 6, fromSource: true))
        #expect(s.contract?.state == .ready)
        #expect(s.contract?.request.operatingCurrent == 2)
    }

    @Test func programmableRequestsUseTheRequestedVoltageAndCurrent() {
        var s = PD.Summary()
        let sprAVS: UInt32 = 0xE000_0000 | 300 << 10 | 300
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3), pps(5, 21, 5), sprAVS]))
        s.apply(message(type: 2, fromSource: false, objects: [2 << 28 | 450 << 9 | 40])) // PPS 9 V, 2 A
        #expect(s.contract?.requestedPower == 18)
        s.apply(message(type: 2, fromSource: false, objects: [3 << 28 | 600 << 9 | 50])) // AVS 15 V, 2.5 A
        #expect(s.contract?.requestedPower == 37.5)
    }

    @Test func eprRequestCanSupplyItsOwnPDO() {
        var s = PD.Summary()
        let eprAVS: UInt32 = 0xD000_0000 | 280 << 17 | 150 << 8 | 140
        s.apply(message(type: 9, fromSource: false, objects: [8 << 28 | 960 << 9 | 60, eprAVS]))
        #expect(s.contract?.requestedPower == 72)
    }

    @Test func requestPowerRequiresAnUnambiguousSupply() {
        var s = PD.Summary()
        let battery: UInt32 = 1 << 30 | 240 << 20 | 100 << 10 | 100
        let variable: UInt32 = 2 << 30 | 240 << 20 | 100 << 10 | 300
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3), battery, variable, 0, 0xF000_0000]))
        s.apply(message(type: 2, fromSource: false, objects: [2 << 28 | 60 << 10 | 80]))
        #expect(s.contract?.requestedPower == 15)
        for position in UInt32(3)...6 {
            s.apply(message(type: 2, fromSource: false, objects: [request(position: position, operating: 2, max: 3)]))
            #expect(s.contract?.requestedPower == nil)
        }
    }

    @Test func rejectAndNewCapabilitiesUpdateContract() {
        var s = PD.Summary()
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3)]))
        s.apply(message(type: 2, fromSource: false, objects: [request(position: 1, operating: 1, max: 1)]))
        s.apply(message(type: 4, fromSource: true))
        #expect(s.contract?.state == .rejected)
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3), fixed(9, 2)]))
        #expect(s.contract == nil)
        #expect(s.sourceCapabilities.count == 2)
    }

    @Test func eprCapabilitiesKeepEmptySlotPositions() {
        var s = PD.Summary()
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3, flags: eprCapable), fixed(20, 5)]))
        #expect(s.eprCapable)
        // EPR_Source_Capabilities: 8 PDOs (32 bytes) with empty SPR slots 3–7, sent as two chunks of
        // at most 26 data bytes, so PDO 7 is split across the chunks.
        let pdos: [UInt32] = [fixed(5, 3, flags: eprCapable), fixed(20, 5), 0, 0, 0, 0, 0x0102_0304, fixed(28, 5)]
        let data = pdos.flatMap { o in [UInt8(o & 0xFF), UInt8(o >> 8 & 0xFF), UInt8(o >> 16 & 0xFF), UInt8(o >> 24)] }
        s.apply(eprChunk(0, size: data.count, bytes: Array(data[..<26])))
        s.apply(eprChunk(1, size: data.count, bytes: Array(data[26...])))
        #expect(s.eprSourceCapabilities.count == 8)
        #expect(PD.Summary.isEmptySlot(s.eprSourceCapabilities[2]))
        #expect(s.eprSourceCapabilities[6] == PD.PowerDataObject(0x0102_0304))
        #expect(s.maxPower == 140)
        // EPR_Request for position 8 highlights the 28 V PDO, not a shifted row.
        let epr = message(type: 9, fromSource: false, objects: [request(position: 8, operating: 5, max: 5), fixed(28, 5)])
        s.apply(epr)
        #expect(s.contract?.epr == true)
        #expect(s.contract?.index == 7)
        #expect(s.contract?.pdo == PD.PowerDataObject(fixed(28, 5)))
    }

    @Test func eprCapabilitiesRequireACompleteSequence() {
        var s = PD.Summary()
        let first = eprChunk(0, size: 32, bytes: Array(repeating: 0, count: 26))
        let last = eprChunk(1, size: 32, bytes: [0, 0, 0xF4, 0xC1, 8, 0]) // 28 V, 5 A
        s.apply(last)
        #expect(s.eprSourceCapabilities.isEmpty)
        #expect(!s.eprCapable)

        s.apply(first)
        s.apply(eprChunk(1, size: 28, bytes: [0, 0]))
        s.apply(eprChunk(1, size: 32, bytes: [0, 0]))
        #expect(s.eprSourceCapabilities.isEmpty)
        s.apply(first)
        s.apply(last)
        #expect(s.eprSourceCapabilities.count == 8)
        #expect(s.maxPower == 140)

        // Keep the last complete set during a new transfer. A reset breaks the sequence.
        s.apply(first)
        #expect(s.maxPower == 140)
        s.apply(message(type: 13, fromSource: true))
        s.apply(eprChunk(1, size: 32, bytes: Array(repeating: 0, count: 6)))
        #expect(s.maxPower == 140)
    }

    @Test func softResetClearsContract() {
        var s = PD.Summary()
        s.apply(message(type: 1, fromSource: true, objects: [fixed(5, 3)]))
        s.apply(message(type: 2, fromSource: false, objects: [request(position: 1, operating: 1, max: 1)]))
        s.apply(message(type: 13, fromSource: true))
        #expect(s.contract == nil)
        #expect(s.sourceCapabilities.count == 1)
    }

    @Test func sinkCapabilitiesAreKeptApart() {
        var s = PD.Summary()
        s.apply(message(type: 4, fromSource: false, objects: [fixed(5, 0.9)]))
        #expect(s.sinkCapabilities.count == 1)
        #expect(s.sourceCapabilities.isEmpty)
    }
}

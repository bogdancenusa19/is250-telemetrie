import XCTest
@testable import Core

final class CoreTests: XCTestCase {
    func testSingleFrame() {
        let v = OBD.mode01("7E804410C1AF8\r\r>")
        XCTAssertEqual(v[0x0C]!, 1726, accuracy: 0.1)
    }

    func testMultiFrameMultiPID() {
        // 41 0C 0BB8 0D 32 11 80 04 40 0E A0
        let raw = "7E8100D410C0BB80D32\r7E821118004400EA0\r>"
        let v = OBD.mode01(raw)
        XCTAssertEqual(v[0x0C]!, 750, accuracy: 0.1)
        XCTAssertEqual(v[0x0D]!, 50, accuracy: 0.1)
        XCTAssertEqual(v[0x0E]!, 16, accuracy: 0.1)
    }

    func testDTC() {
        XCTAssertEqual(OBD.dtcs("7E806430204200171\r>", service: 0x43), ["P0171", "P0420"])
        XCTAssertEqual(OBD.dtcs("7E8024300\r>", service: 0x43), [])
    }

    func testMisfire() {
        let m = OBD.misfires("7E8100A46A20C24000300\r7E82100FFFF000000\r>")
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].cylinder, 1)
        XCTAssertEqual(m[0].count, 3)
    }

    func testDriveProducesInsightsAndReport() {
        var e = Engine(trip: Trip())
        var t = 0.0
        while t < 120 {
            e.values = [0x0C: 2000, 0x0D: 60, 0x11: 30, 0x04: 55, 0x0E: (t > 60 && t < 61) ? 5 : 18, 0x10: 22,
                        0x05: 88, 0x0F: 20, 0x46: 5, 0x42: 14.1, 0x03: 2, 0x06: 1, 0x07: 3, 0x08: 0, 0x09: -5]
            e.tick(t); t += 0.2
        }
        e.mark("zanganit", t: t)
        XCTAssertGreaterThan(e.trip.samples.count, 100)
        XCTAssertTrue(e.trip.events.contains { $0.kind == "avans" })
        XCTAssertEqual(Analysis.trimByZone(e.trip.samples).first?.bank1 ?? 0, 4, accuracy: 0.01)
        let r = Report.text(e.trip)
        XCTAssertTrue(r.contains("MARCAJ SOFER: zanganit"))
        XCTAssertTrue(r.contains("CRONOLOGIE"))
    }
}

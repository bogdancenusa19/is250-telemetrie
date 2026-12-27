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
        XCTAssertGreaterThan(e.trip.samples.count, 90)
        XCTAssertTrue(e.trip.events.contains { $0.kind == "avans" })
        XCTAssertEqual(Analysis.trimByZone(e.trip.samples).first?.bank1 ?? 0, 4, accuracy: 0.01)
        let r = Report.text(e.trip)
        XCTAssertTrue(r.contains("MARCAJ SOFER: zanganit"))
        XCTAssertTrue(r.contains("CRONOLOGIE"))
    }

    func testGear() {
        XCTAssertEqual(Analysis.gear(rpm: 1524, speed: 73), 6)
        XCTAssertNil(Analysis.gear(rpm: 800, speed: 0))
    }

    func testATF() {
        let v = OBD.atf("7E80661825240523F\r>")
        XCTAssertEqual(v.0!, 42.25, accuracy: 0.1)
        XCTAssertNil(OBD.atf("NO DATA\r>").0)
    }

    func testFuelCutUsesNoFuel() {
        var t = Trip()
        for i in 0..<10 {
            var s = Sample(); s.t = Double(i); s.maf = 20; s.lambda1 = 1.23; s.lambdaCmd = 0.75
            t.samples.append(s)
        }
        XCTAssertEqual(t.fuelLitres, 0)
    }

    func testOldTripStillOpensAndPromptIsComplete() throws {
        let old = #"{"id":"00000000-0000-0000-0000-000000000001","start":0,"demo":false,"samples":[],"events":[],"dtcConfirmed":[],"dtcPending":[],"dtcPermanent":[],"misfires":[],"supported":[],"scanned":true}"#
        var t = try JSONDecoder().decode(Trip.self, from: Data(old.utf8))
        t.note = "zanganit la decelerare"
        let p = Report.prompt(t, car: "IS250", history: [])
        XCTAssertTrue(p.contains("CE AM OBSERVAT: zanganit la decelerare"))
        XCTAssertTrue(p.contains("RAPORT 4GR-FSE"))
    }

    func testNegativeTrimAdviceDoesNotBlameAirLeak() {
        let s = Analysis.trimAdvice([TrimRow(label: "x", seconds: 10, bank1: -15, bank2: -15)])
        XCTAssertTrue(s.contains("scoate"))
    }

    func testReadiness() {
        let r = OBD.readiness("7E80641018107E501\r>")!
        XCTAssertTrue(r.mil)
        XCTAssertTrue(r.lines.contains("Catalizator: incomplet"))
        XCTAssertTrue(r.lines.contains("EVAP: complet"))
    }

    func testHealthNeedsData() {
        XCTAssertNil(Health.of(Trip()).score)
        var t = Trip(); t.scanned = true
        for i in 0..<90 {
            var s = Sample(); s.t = Double(i); s.fuelStatus = 2; s.coolant = 88; s.st1 = 0; s.lt1 = -18; s.st2 = 0; s.lt2 = -18
            t.samples.append(s)
        }
        XCTAssertEqual(Health.of(t).score, 82)
    }

    func testDTCInfo() {
        XCTAssertEqual(DTC.info("P0303").title, "Rateu cilindrul 3")
        XCTAssertEqual(DTC.info("P0172").severity, 6)
        XCTAssertNil(DTC.info("P1604").severity)
    }

    func testModules() {
        XCTAssertEqual(Modules.responder("77F027E00\r>"), "77F")
        XCTAssertEqual(Modules.responder("7B8037F3E12\r>"), "7B8")
        XCTAssertNil(Modules.responder("NO DATA\r>"))
        XCTAssertEqual(Modules.uds("77F075902FF90101B09\r>"), ["B1010-1B"])
        XCTAssertEqual(Modules.uds("77D035902FF\r>"), [])
        XCTAssertNil(Modules.uds("77D037F1911\r>"))
        XCTAssertEqual(Modules.uds("77F037F1978\r77F075902FF90101B09\r>"), ["B1010-1B"])
        XCTAssertEqual(Modules.kwp("7B805580140 31E0\r>".replacingOccurrences(of: " ", with: "")), ["C0031"])
    }

    func testGuestReportIsNotLexus() {
        var t = Trip(); t.vehicle = "Golf 5+"
        let p = Report.prompt(t, car: "Lexus IS 250", history: [])
        XCTAssertTrue(p.contains("MASINA: Golf 5+"))
        XCTAssertFalse(p.contains("RAPORT 4GR-FSE"))
        XCTAssertFalse(p.contains("MASINA: Lexus"))
    }

    func testPullAndShift() {
        var e = Engine(trip: Trip())
        var t = 0.0
        while t < 12 {
            let hard = t < 9
            let kmh = hard ? 20 + t * 11 : 70
            let ratio = hard ? ([122.8, 71.2, 48.9].first { kmh * $0 < 6300 } ?? 34.9) : 34.9
            e.values = [0x0C: kmh * ratio, 0x0D: kmh, 0x11: hard ? 85 : 15, 0x04: 80, 0x10: 120, 0x05: 90]
            e.tick(t); t += 0.3
        }
        XCTAssertEqual(e.trip.pulls?.count, 1)
        XCTAssertEqual(e.trip.pulls?.first?.hp ?? 0, 150, accuracy: 0.1)
        XCTAssertEqual(e.trip.shifts?.count, 2)
        XCTAssertEqual(e.trip.shifts?.first?.from, 1)
        XCTAssertEqual(e.trip.shifts?.first?.to, 2)
        XCTAssertEqual(e.trip.shifts?.first?.verdict, "bine")
        XCTAssertTrue(Report.text(e.trip).contains("PUTERE SI CUPLU"))
    }

    func testVIN() {
        let raw = "7E81014490201574155\r7E8215A5A5A38563936\r7E82241303031323334\r>"
        XCTAssertEqual(OBD.vin(raw), "WAUZZZ8V96A001234")
        XCTAssertNil(OBD.vin("NO DATA\r>"))
    }
}

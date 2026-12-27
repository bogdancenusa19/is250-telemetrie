import Foundation

/// Turns live PID values into 1 Hz samples and detects events. Pure logic, testable without a car.
struct Engine {
    var trip: Trip
    var values: [UInt8: Double] = [:]
    var atf1: Double?, atf2: Double?
    private(set) var recent: [Sample] = []   // last 15 s, up to 4 per second
    private var baseline: [String: (mean: Double, count: Int)] = [:]
    private var lastRecent = -1.0, lastSample = -1.0
    private var lastEvent: [String: Double] = [:]
    private var pull: [Sample] = []

    init(trip: Trip) { self.trip = trip }

    func snapshot(_ t: Double) -> Sample {
        let v = values
        var s = Sample()
        s.t = (t * 10).rounded() / 10
        s.rpm = v[0x0C] ?? 0; s.speed = v[0x0D] ?? 0; s.throttle = v[0x11] ?? 0; s.load = v[0x04] ?? 0
        s.timing = v[0x0E] ?? 0; s.maf = v[0x10] ?? 0
        s.coolant = v[0x05]; s.iat = v[0x0F]; s.ambient = v[0x46]; s.volts = v[0x42]; s.rail = v[0x23]; s.purge = v[0x2E]
        s.st1 = v[0x06]; s.lt1 = v[0x07]; s.st2 = v[0x08]; s.lt2 = v[0x09]
        s.lambda1 = v[0x34] ?? v[0x24]; s.lambda2 = v[0x38] ?? v[0x28]; s.lambdaCmd = v[0x44]
        s.atf1 = atf1; s.atf2 = atf2
        s.map = v[0x0B]; s.egr = v[0x2C]
        s.rear1 = v[0x15]; s.rear2 = v[0x19]; s.cat1 = v[0x3C]; s.cat2 = v[0x3E]; s.fuelStatus = v[0x03]; s.baro = v[0x33]
        return s
    }

    mutating func tick(_ t: Double) {
        guard values[0x0C] != nil, (values[0x0C] ?? 0) > 300 else { return }
        if t - lastRecent >= 0.25 {
            lastRecent = t
            let s = snapshot(t)
            detect(s)
            track(s)
            recent.append(s)
            recent.removeAll { t - $0.t > 15 }
        }
        if lastSample < 0 || t - lastSample >= 1 {
            lastSample = t
            trip.samples.append(snapshot(t))
        }
    }

    private mutating func event(_ kind: String, _ note: String, _ s: Sample, every: Double) {
        if let l = lastEvent[kind], s.t - l < every { return }
        lastEvent[kind] = s.t
        if trip.events.filter({ $0.kind == kind }).count >= 60 { return }
        trip.events.append(Event(t: s.t, kind: kind, note: note, context: [s]))
    }

    private mutating func detect(_ s: Sample) {
        // ignore gear changes: rpm moving fast means the gearbox is pulling timing on purpose
        let prev = recent.last(where: { s.t - $0.t >= 0.5 })
        let steady = prev.map { abs($0.rpm - s.rpm) < 300 } ?? false
        // cold engine runs a different timing map, comparing it with warm gives false alarms
        if values[0x0E] != nil, steady, s.load > 45, (s.coolant ?? 0) > 75, !s.fuelCut {
            let key = "\(Int(s.rpm / 250))|\(Int(s.load / 10))"
            if let b = baseline[key], b.count > 6, s.timing < b.mean - 5 {
                event("avans", "avans \(Analysis.f(s.timing)) grade fata de \(Analysis.f(b.mean)) obisnuit la \(Int(s.rpm)) rpm, sarcina \(Int(s.load))%", s, every: 2)
            } else {
                let b = baseline[key] ?? (mean: s.timing, count: 0)
                baseline[key] = (mean: b.mean * 0.9 + s.timing * 0.1, count: b.count + 1)
            }
        }
        if let c = s.coolant, c < 60, s.rpm > 4000 { event("turat la rece", "\(Int(s.rpm)) rpm la \(Int(c)) C", s, every: 30) }
        if let c = s.coolant, c > 103 { event("supraincalzire", "lichid \(Int(c)) C", s, every: 60) }
        if let v = s.volts, v < 12.8 { event("tensiune mica", "\(Analysis.f(v, 2)) V cu motorul pornit", s, every: 120) }
        if !trip.guest, let r = s.rail, r < 3, s.load > 60 { event("presiune rampa mica", "\(Analysis.f(r)) MPa la sarcina \(Int(s.load))%", s, every: 10) }
    }

    /// Acceleratii si schimbari de treapta, la rata mare de citire (inainte ca s sa intre in recent).
    private mutating func track(_ s: Sample) {
        if s.throttle > (pull.isEmpty ? 55 : 40) { pull.append(s) }
        else { closePull() }
        if let low = recent.last, s.rpm >= low.rpm - 100, let shift = Power.shift(low: low, before: recent),
           shift.t > (trip.shifts?.last?.t ?? -10) + 1.2, (trip.shifts?.count ?? 0) < 300 {
            trip.shifts = (trip.shifts ?? []) + [shift]
        }
    }

    mutating func closePull() {
        defer { pull = [] }
        if let p = Power.pull(pull, diesel: trip.diesel == true), (trip.pulls?.count ?? 0) < 60 {
            trip.pulls = (trip.pulls ?? []) + [p]
        }
    }

    mutating func mark(_ note: String, t: Double) {
        trip.events.append(Event(t: t, kind: "marcaj", note: note, context: recent.filter { t - $0.t <= 8 }))
    }
}

import Foundation

struct Sample: Codable {
    var t = 0.0
    var rpm = 0.0, speed = 0.0, throttle = 0.0, load = 0.0, timing = 0.0, maf = 0.0
    var coolant: Double?, iat: Double?, ambient: Double?, volts: Double?, rail: Double?, purge: Double?
    var st1: Double?, lt1: Double?, st2: Double?, lt2: Double?
    var lambda1: Double?, lambda2: Double?, lambdaCmd: Double?, rear1: Double?, rear2: Double?
    var cat1: Double?, cat2: Double?, fuelStatus: Double?, baro: Double?
    var trim1: Double? { st1 == nil && lt1 == nil ? nil : (st1 ?? 0) + (lt1 ?? 0) }
    var trim2: Double? { st2 == nil && lt2 == nil ? nil : (st2 ?? 0) + (lt2 ?? 0) }
}

struct Event: Codable, Identifiable {
    var id = UUID()
    var t: Double
    var kind: String
    var note: String
    var context: [Sample] = []
}

struct Trip: Codable, Identifiable {
    var id = UUID()
    var start = Date()
    var demo = false
    var samples: [Sample] = []
    var events: [Event] = []
    var dtcConfirmed: [String] = []
    var dtcPending: [String] = []
    var dtcPermanent: [String] = []
    var misfires: [String] = []
    var supported: [String] = []
    var scanned = false
    var duration: Double { samples.last?.t ?? 0 }
    var distance: Double {
        var d = 0.0
        for i in samples.indices.dropFirst() {
            let dt = min(3, samples[i].t - samples[i - 1].t)
            d += samples[i].speed * dt / 3600
        }
        return d
    }
    var fuelLitres: Double {
        var f = 0.0
        for i in samples.indices.dropFirst() {
            let dt = min(3, samples[i].t - samples[i - 1].t)
            f += samples[i].maf / (14.7 * 745) * dt
        }
        return f
    }
}

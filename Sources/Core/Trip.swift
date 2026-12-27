import Foundation

struct Sample: Codable {
    var t = 0.0
    var rpm = 0.0, speed = 0.0, throttle = 0.0, load = 0.0, timing = 0.0, maf = 0.0
    var coolant: Double?, iat: Double?, ambient: Double?, volts: Double?, rail: Double?, purge: Double?
    var st1: Double?, lt1: Double?, st2: Double?, lt2: Double?
    var lambda1: Double?, lambda2: Double?, lambdaCmd: Double?, rear1: Double?, rear2: Double?
    var cat1: Double?, cat2: Double?, fuelStatus: Double?, baro: Double?
    var atf1: Double?, atf2: Double?
    var map: Double?, egr: Double?
    /// Decelerare cu injectia taiata
    var fuelCut: Bool { (lambdaCmd ?? 1) < 0.77 && (lambda1 ?? 1) > 1.15 }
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
    // optionale ca turele vechi sa se deschida in continuare
    var probe: [String]?
    var readiness: [String]?
    var mil: Bool?
    var note: String?
    /// nil = Lexusul; altfel numele masinii scanate
    var vehicle: String?
    var pulls: [Pull]?
    var shifts: [Shift]?
    var diesel: Bool?
    var guest: Bool { vehicle != nil }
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
            let x = samples[i]
            if x.fuelCut { continue }
            let trim = 1 + ((x.trim1 ?? 0) + (x.trim2 ?? 0)) / 200
            let cmd = x.lambdaCmd ?? 1
            f += x.maf * trim / (14.7 * 745 * (cmd > 0.5 && cmd < 0.98 ? cmd : 1)) * dt
        }
        return f
    }
}

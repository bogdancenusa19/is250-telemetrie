import Foundation

struct Pull: Codable, Identifiable {
    var id: Double { t }
    var t: Double
    var seconds: Double
    var fromSpeed: Double, toSpeed: Double, maxRPM: Double
    var hp: Double?, hpRPM: Double?, nm: Double?, nmRPM: Double?
}

struct Shift: Codable, Identifiable {
    var id: Double { t }
    var t: Double
    var fromRPM: Double, toRPM: Double, seconds: Double, throttle: Double, speed: Double
    var from: Int?, to: Int?

    /// Praguri doar pentru 4GR-FSE (putere maxima la 6400 rpm).
    var verdict: String {
        if throttle < 70 { return "relaxată" }
        if fromRPM < 5700 { return "devreme" }
        if fromRPM > 6800 { return "târziu" }
        return seconds > 0.9 ? "la turația bună, dar lentă" : "bine"
    }
}

/// Estimari din debitul de aer. Nu e dyno: +/- 15%.
enum Power {
    static let stockHP = 208.0, stockNm = 252.0

    static func hp(_ s: Sample) -> Double {
        // trim negativ inseamna ca MAF-ul citeste prea mult, deci corectam cu el
        let a = s.trim1 ?? 0, b = s.trim2 ?? a
        return s.maf * (1 + (a + b) / 200) * 1.25
    }

    static func nm(hp: Double, rpm: Double) -> Double { rpm > 0 ? hp * 0.7355 * 9549 / rpm : 0 }

    static func pull(_ a: [Sample], diesel: Bool) -> Pull? {
        guard let first = a.first, let last = a.last, last.t - first.t >= 2 else { return nil }
        let speeds = a.map { $0.speed }, rpms = a.map { $0.rpm }
        guard (speeds.max() ?? 0) - first.speed >= 15 || (rpms.max() ?? 0) - (rpms.min() ?? 0) >= 1200 else { return nil }
        var p = Pull(t: first.t, seconds: last.t - first.t, fromSpeed: first.speed, toSpeed: speeds.max() ?? 0, maxRPM: rpms.max() ?? 0)
        if diesel { return p } // la diesel aerul nu spune cata putere scoate
        // in timpul schimbarii de treapta turatia cade si cuplul calculat ar iesi fals
        let steady = a.indices.dropFirst().filter { a[$0].rpm >= a[$0 - 1].rpm - 100 && a[$0].rpm > 1500 }.map { a[$0] }
        if let best = steady.max(by: { hp($0) < hp($1) }) { p.hp = hp(best); p.hpRPM = best.rpm }
        if let best = steady.max(by: { nm(hp: hp($0), rpm: $0.rpm) < nm(hp: hp($1), rpm: $1.rpm) }) {
            p.nm = nm(hp: hp(best), rpm: best.rpm); p.nmRPM = best.rpm
        }
        return p
    }

    /// Treapta in sus: turatia cade mult fata de viteza, cu piciorul pe acceleratie.
    static func shift(low: Sample, before: [Sample]) -> Shift? {
        guard low.speed > 10, low.throttle > 18 else { return nil }
        let window = before.filter { $0.t < low.t && low.t - $0.t <= 1.5 }
        guard let peak = window.max(by: { $0.rpm < $1.rpm }),
              peak.throttle > 18, peak.speed > 8, peak.rpm - low.rpm >= 500, low.speed >= peak.speed - 1,
              low.rpm / low.speed < peak.rpm / peak.speed * 0.86 else { return nil }
        return Shift(t: peak.t, fromRPM: peak.rpm, toRPM: low.rpm, seconds: low.t - peak.t,
                     throttle: max(peak.throttle, low.throttle), speed: low.speed,
                     from: Analysis.gear(rpm: peak.rpm, speed: peak.speed), to: Analysis.gear(rpm: low.rpm, speed: low.speed))
    }

    static func summary(_ trip: Trip) -> (maxHP: Double, avgHP: Double)? {
        let moving = trip.samples.filter { $0.speed > 3 && !$0.fuelCut }
        guard trip.diesel != true, let avg = Analysis.avg(moving.map(hp)) else { return nil }
        let peak = max(moving.map(hp).max() ?? 0, (trip.pulls ?? []).compactMap { $0.hp }.max() ?? 0)
        return peak > 0 ? (peak, avg) : nil
    }

    static func report(_ trip: Trip) -> [String] {
        let f = Analysis.f
        var out = ["\n== PUTERE SI CUPLU (estimat din MAF corectat cu trim, la motor, +/-15%) =="]
        if let s = summary(trip) { out.append("Maxim in tura: \(f(s.maxHP, 0)) CP | medie in mers: \(f(s.avgHP, 0)) CP") }
        let pulls = trip.pulls ?? []
        out.append("Acceleratii: \(pulls.isEmpty ? "niciuna" : "t | durata s | km/h | rpm max | CP @rpm | Nm @rpm")")
        for p in pulls {
            out.append("\(Report.clock(p.t)) | \(f(p.seconds, 1)) | \(f(p.fromSpeed, 0))-\(f(p.toSpeed, 0)) | \(f(p.maxRPM, 0)) | \(f(p.hp, 0)) @\(f(p.hpRPM, 0)) | \(f(p.nm, 0)) @\(f(p.nmRPM, 0))")
        }
        let shifts = trip.shifts ?? []
        out.append("Schimbari in sus (\(shifts.count)): t | treapta (estimat) | rpm inainte>dupa | durata aprox s | clapeta% | km/h")
        // cele mai tari intai, ca sa nu se piarda la limita
        for s in shifts.sorted(by: { $0.throttle > $1.throttle }).prefix(30).sorted(by: { $0.t < $1.t }) {
            out.append("\(Report.clock(s.t)) | \(s.from.map(String.init) ?? "?")>\(s.to.map(String.init) ?? "?") | \(f(s.fromRPM, 0))>\(f(s.toRPM, 0)) | \(f(s.seconds, 1)) | \(f(s.throttle, 0)) | \(f(s.speed, 0))")
        }
        return out
    }
}

import Foundation

enum Level: Int, Codable { case good, info, warn, bad }

struct Insight: Identifiable {
    var id: String { title }
    var level: Level
    var title: String
    var value: String
    var detail: String
}

struct TrimRow {
    var label: String
    var seconds: Int
    var bank1: Double
    var bank2: Double
}

enum Analysis {
    static let displacement = 0.0024995 // m3, 4GR-FSE

    static func f(_ v: Double?, _ d: Int = 1) -> String {
        guard let v = v, v.isFinite else { return "-" }
        return String(format: "%.\(d)f", v)
    }

    static func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }

    static func volumetricEfficiency(_ s: Sample) -> Double? {
        guard let iat = s.iat, s.rpm > 2500, s.throttle > 70, s.maf > 20 else { return nil }
        let density = (s.baro ?? 95) * 1000 / (287.05 * (iat + 273.15)) // kg/m3
        let theoretical = s.rpm / 120 * displacement * density * 1000      // g/s
        return s.maf / theoretical * 100
    }

    static func closedLoop(_ s: Sample) -> Bool { s.fuelStatus == 2 && (s.coolant ?? 0) > 75 && s.trim1 != nil && s.trim2 != nil }

    static func trimRows(_ samples: [Sample], _ groups: [(String, (Sample) -> Bool)]) -> [TrimRow] {
        let valid = samples.filter(closedLoop)
        return groups.compactMap { pair -> TrimRow? in
            let (label, test) = pair
            let g = valid.filter(test)
            guard g.count >= 5, let a = avg(g.compactMap { $0.trim1 }), let b = avg(g.compactMap { $0.trim2 }) else { return nil }
            return TrimRow(label: label, seconds: g.count, bank1: a, bank2: b)
        }
    }

    static func trimByZone(_ s: [Sample]) -> [TrimRow] {
        trimRows(s, [
            ("ralanti", { $0.speed < 2 && $0.rpm < 1100 }),
            ("croaziera (sarcina <45%)", { $0.speed >= 2 && $0.load < 45 }),
            ("sarcina medie (45-75%)", { $0.load >= 45 && $0.load < 75 }),
            ("sarcina mare (>75%)", { $0.load >= 75 })])
    }

    static func trimByMAF(_ s: [Sample]) -> [TrimRow] {
        trimRows(s, [
            ("MAF 0-5 g/s", { $0.maf < 5 }),
            ("MAF 5-15 g/s", { $0.maf >= 5 && $0.maf < 15 }),
            ("MAF 15-30 g/s", { $0.maf >= 15 && $0.maf < 30 }),
            ("MAF 30-60 g/s", { $0.maf >= 30 && $0.maf < 60 }),
            ("MAF peste 60 g/s", { $0.maf >= 60 })])
    }

    static func secondsColdHighRPM(_ s: [Sample]) -> Int { s.filter { ($0.coolant ?? 99) < 70 && $0.rpm > 3500 }.count }
    static func warmupSeconds(_ s: [Sample]) -> Double? { s.first(where: { ($0.coolant ?? 0) >= 80 })?.t }

    static func insights(_ trip: Trip) -> [Insight] {
        let s = trip.samples
        guard let last = s.last else { return [] }
        var out: [Insight] = []

        if let c = last.coolant {
            let cold = secondsColdHighRPM(s)
            if c < 70 {
                out.append(Insight(level: .warn, title: "Incalzire", value: "\(f(c, 0)) °C",
                    detail: "Motor rece, tine-l sub 3500 rpm. Peste prag la rece: \(cold) s."))
            } else {
                let w = warmupSeconds(s).map { "80 °C dupa \(f($0 / 60, 1)) min. " } ?? ""
                out.append(Insight(level: c > 102 ? .bad : (cold > 5 ? .warn : .good), title: "Temperatura", value: "\(f(c, 0)) °C",
                    detail: w + "Peste 3500 rpm cu motorul rece: \(cold) s."))
            }
        }

        let zones = trimByZone(s)
        if !zones.isEmpty {
            let worst = zones.map { max(abs($0.bank1), abs($0.bank2)) }.max() ?? 0
            let gap = zones.map { abs($0.bank1 - $0.bank2) }.max() ?? 0
            let level: Level = worst > 15 || gap > 10 ? .bad : (worst > 10 || gap > 5 ? .warn : .good)
            let z = zones[0]
            out.append(Insight(level: level, title: "Amestec pe banci", value: "B1 \(f(z.bank1))%  B2 \(f(z.bank2))%",
                detail: gap > 5 ? "Diferenta mare intre banci: injector, admisie sau vacuum pe o parte."
                    : (worst > 10 ? "Ambele banci corecteaza mult: verifica MAF-ul mutat si etanseitatea admisiei." : "Corectiile sunt in limite.")))
        } else {
            out.append(Insight(level: .info, title: "Amestec pe banci", value: "astept date", detail: "Se masoara doar cu motorul cald si in bucla inchisa."))
        }

        let drops = trip.events.filter { $0.kind == "avans" }
        let inZone = drops.filter { ($0.context.last?.rpm ?? 0) >= 1650 && ($0.context.last?.rpm ?? 0) <= 2200 }.count
        out.append(Insight(level: inZone >= 3 ? .warn : (drops.count > 5 ? .info : .good), title: "Aprindere",
            value: "\(drops.count) caderi de avans", detail: "\(inZone) in zona 1800-2000 rpm, unde apare zanganitul. Avansul singur nu dovedeste detonatia."))

        let ve = s.compactMap(volumetricEfficiency)
        if let best = ve.max(), ve.count >= 3 {
            out.append(Insight(level: best < 75 ? .warn : .info, title: "Respiratie motor", value: "\(f(best, 0))% VE maxim",
                detail: "Cat aer trage fata de teoretic la clapeta mare. Sub ~80% la 4000+ rpm merita investigat (carbon, MAF)."))
        } else {
            out.append(Insight(level: .info, title: "Respiratie motor", value: "-", detail: "Apare dupa o acceleratie la podea, peste 2500 rpm."))
        }

        if let peak = s.map({ $0.maf }).max(), peak > 40 {
            out.append(Insight(level: .info, title: "Varf de aer", value: "\(f(peak, 0)) g/s",
                detail: "Aproximativ \(f(peak * 1.25, 0)) CP la motor, estimare din MAF."))
        }

        let rails = s.filter { $0.load > 75 }.compactMap { $0.rail }
        if let lo = rails.min(), let hi = rails.max() {
            out.append(Insight(level: lo < 4 ? .warn : .info, title: "Presiune rampa (DI)", value: "\(f(lo))-\(f(hi)) MPa",
                detail: "Min si max sub sarcina mare."))
        }

        if let iat = last.iat, let amb = last.ambient {
            out.append(Insight(level: iat - amb > 30 ? .warn : .good, title: "Admisie CAI", value: "+\(f(iat - amb, 0)) °C",
                detail: "Cat e aerul din admisie peste cel exterior."))
        }
        if let v = last.volts {
            out.append(Insight(level: v < 13.0 || v > 15.0 ? .warn : .good, title: "Incarcare", value: "\(f(v, 2)) V", detail: "Tensiune la ECU."))
        }
        return out
    }
}

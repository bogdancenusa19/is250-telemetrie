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

    static func closedLoop(_ s: Sample) -> Bool { s.fuelStatus == 2 && (s.coolant ?? 0) > 75 && s.trim1 != nil }

    static func trimRows(_ samples: [Sample], _ groups: [(String, (Sample) -> Bool)]) -> [TrimRow] {
        let valid = samples.filter(closedLoop)
        return groups.compactMap { pair -> TrimRow? in
            let (label, test) = pair
            let g = valid.filter(test)
            guard g.count >= 5, let a = avg(g.compactMap { $0.trim1 }) else { return nil }
            let b = avg(g.compactMap { $0.trim2 }) ?? a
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

    /// IS250 AWD 6AT: rpm per km/h in each gear, estimated (no data from the gearbox).
    static let gearRatios: [Double] = [122.8, 71.2, 48.9, 34.9, 25.0, 20.5]
    static func gear(rpm: Double, speed: Double) -> Int? {
        guard speed > 8, rpm > 500 else { return nil }
        let r = rpm / speed
        let best = gearRatios.enumerated().min { abs($0.element - r) / $0.element < abs($1.element - r) / $1.element }!
        return abs(best.element - r) / best.element < 0.09 ? best.offset + 1 : nil
    }

    static func trimAdvice(_ rows: [TrimRow]) -> String {
        let mean = avg(rows.flatMap { [$0.bank1, $0.bank2] }) ?? 0
        return mean < 0
            ? "ECU scoate benzină: MAF-ul citește prea mult (admisie, senzor) sau intră benzină în plus. O priză de aer falsă ar da plus, nu minus."
            : "ECU adaugă benzină: aer nemăsurat după MAF, MAF murdar sau alimentare slabă."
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
                out.append(Insight(level: .warn, title: "Încălzire", value: "\(f(c, 0)) °C",
                    detail: "Motor rece, ține-l sub 3500 rpm. Peste prag la rece: \(cold) s."))
            } else {
                let w = warmupSeconds(s).map { "80 °C după \(f($0 / 60, 1)) min. " } ?? ""
                out.append(Insight(level: c > 102 ? .bad : (cold > 5 ? .warn : .good), title: "Temperatură", value: "\(f(c, 0)) °C",
                    detail: w + "Peste 3500 rpm cu motorul rece: \(cold) s."))
            }
        }

        let zones = trimByZone(s)
        if !zones.isEmpty {
            let worst = zones.map { max(abs($0.bank1), abs($0.bank2)) }.max() ?? 0
            let gap = zones.map { abs($0.bank1 - $0.bank2) }.max() ?? 0
            let level: Level = worst > 15 || gap > 10 ? .bad : (worst > 10 || gap > 5 ? .warn : .good)
            let z = zones[0]
            out.append(Insight(level: level, title: "Amestec pe bănci", value: "B1 \(f(z.bank1))%  B2 \(f(z.bank2))%",
                detail: gap > 5 ? "Diferență mare între bănci: injector, admisie sau vacuum pe o parte."
                    : (worst > 10 ? trimAdvice(zones) : "Corecțiile sunt în limite.")))
        } else {
            if !trip.guest || s.contains(where: { $0.trim1 != nil }) { out.append(Insight(level: .info, title: "Amestec pe bănci", value: "aștept date", detail: "Se măsoară doar cu motorul cald și în buclă închisă.")) }
        }

        // restul sunt reglate pe 4GR-FSE; la alta masina ramane doar ce e valabil peste tot
        if trip.guest {
            if let v = last.volts {
                out.append(Insight(level: v < 13.0 || v > 15.0 ? .warn : .good, title: "Încărcare", value: "\(f(v, 2)) V", detail: "Tensiune la ECU."))
            }
            return out
        }

        let drops = trip.events.filter { $0.kind == "avans" }
        let inZone = drops.filter { ($0.context.last?.rpm ?? 0) >= 1650 && ($0.context.last?.rpm ?? 0) <= 2200 }.count
        out.append(Insight(level: inZone >= 3 ? .warn : (drops.count > 5 ? .info : .good), title: "Aprindere",
            value: "\(drops.count) căderi de avans", detail: "\(inZone) în zona 1800-2000 rpm, unde apare zăngănitul. Avansul singur nu dovedește detonația."))

        let ve = s.compactMap(volumetricEfficiency)
        if let best = ve.max(), ve.count >= 3 {
            out.append(Insight(level: best < 75 ? .warn : .info, title: "Respirație motor", value: "\(f(best, 0))% VE maxim",
                detail: "Cât aer trage față de teoretic la clapetă mare. Sub ~80% la 4000+ rpm merită investigat (carbon, MAF)."))
        } else {
            out.append(Insight(level: .info, title: "Respirație motor", value: "-", detail: "Apare după o accelerație la podea, peste 2500 rpm."))
        }

        if let peak = s.map({ $0.maf }).max(), peak > 40 {
            out.append(Insight(level: .info, title: "Vârf de aer", value: "\(f(peak, 0)) g/s",
                detail: "Cam \(f(peak * 1.25, 0)) CP, calculat din MAF, nu măsurat. Dacă trim-ul e negativ, cifra e umflată."))
        }

        let rails = s.filter { $0.load > 75 }.compactMap { $0.rail }
        if let lo = rails.min(), let hi = rails.max() {
            out.append(Insight(level: lo < 4 ? .warn : .info, title: "Presiune rampă (DI)", value: "\(f(lo))-\(f(hi)) MPa",
                detail: "Min și max sub sarcină mare."))
        }

        if let iat = last.iat, let amb = last.ambient {
            out.append(Insight(level: iat - amb > 30 ? .warn : .good, title: "Admisie CAI", value: "+\(f(iat - amb, 0)) °C",
                detail: "Cât e aerul din admisie peste cel exterior."))
        }
        if let atf = s.reversed().compactMap({ $0.atf1 }).first {
            out.append(Insight(level: atf > 110 ? .bad : (atf > 100 ? .warn : .good), title: "Ulei cutie", value: "\(f(atf, 0)) °C",
                detail: "Citire Toyota experimentală, de verificat."))
        }
        if let v = last.volts {
            out.append(Insight(level: v < 13.0 || v > 15.0 ? .warn : .good, title: "Încărcare", value: "\(f(v, 2)) V", detail: "Tensiune la ECU."))
        }
        return out
    }
}

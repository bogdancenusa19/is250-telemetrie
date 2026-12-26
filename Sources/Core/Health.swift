import Foundation

struct HealthPart: Identifiable {
    var id: String { name }
    var name: String
    var penalty: Int?   // nil = date insuficiente, nu intra in scor
    var reason: String
}

struct Health {
    var score: Int?
    var parts: [HealthPart]

    /// Scorul porneste de la 100 si scade doar pentru ce s-a masurat. Fara scanare si amestec la cald nu exista scor.
    static func of(_ t: Trip) -> Health {
        let s = t.samples
        var parts: [HealthPart] = []

        if t.scanned {
            let p = min(60, t.dtcConfirmed.count * 25 + t.dtcPending.count * 10 + t.dtcPermanent.count * 10)
            parts.append(HealthPart(name: "Coduri de eroare", penalty: p, reason: p == 0 ? "Niciun cod in ECU motor" : (t.dtcConfirmed + t.dtcPending + t.dtcPermanent).joined(separator: " ")))
        } else {
            parts.append(HealthPart(name: "Coduri de eroare", penalty: nil, reason: "Nescanat"))
        }

        let warm = s.filter(Analysis.closedLoop)
        let trims = warm.compactMap { x -> Double? in
            guard let a = x.trim1, let b = x.trim2 else { return nil }
            return max(abs(a), abs(b))
        }
        if trims.count >= 60, let m = Analysis.avg(trims) {
            let p = m > 20 ? 25 : (m > 15 ? 18 : (m > 10 ? 10 : 0))
            parts.append(HealthPart(name: "Amestec", penalty: p, reason: "Corectie medie \(Analysis.f(m))% (normal sub 10%)"))
        } else {
            parts.append(HealthPart(name: "Amestec", penalty: nil, reason: "Sub 60 s de date la cald"))
        }

        if let hi = s.compactMap({ $0.coolant }).max() {
            parts.append(HealthPart(name: "Racire", penalty: hi > 105 ? 25 : (hi > 100 ? 8 : 0), reason: "Maxim \(Analysis.f(hi, 0)) C"))
        } else {
            parts.append(HealthPart(name: "Racire", penalty: nil, reason: "Fara date"))
        }

        let volts = s.filter { $0.rpm > 500 }.compactMap { $0.volts }
        if volts.count >= 30, let m = Analysis.avg(volts) {
            parts.append(HealthPart(name: "Electric", penalty: m < 12.8 || m > 15 ? 10 : 0, reason: "Medie \(Analysis.f(m, 2)) V"))
        } else {
            parts.append(HealthPart(name: "Electric", penalty: nil, reason: "Fara date"))
        }

        if let atf = s.compactMap({ $0.atf1 }).max() {
            parts.append(HealthPart(name: "Cutie (temperatura)", penalty: atf > 115 ? 15 : (atf > 100 ? 5 : 0), reason: "Maxim \(Analysis.f(atf, 0)) C, experimental"))
        } else {
            parts.append(HealthPart(name: "Cutie", penalty: nil, reason: "Fara date"))
        }
        parts.append(HealthPart(name: "Frane, caroserie, electronica", penalty: nil, reason: "Modulele nu sunt scanate"))

        let need = ["Coduri de eroare", "Amestec"]
        let enough = parts.filter { need.contains($0.name) }.allSatisfy { $0.penalty != nil }
        let total = parts.compactMap { $0.penalty }.reduce(0, +)
        return Health(score: enough ? max(0, 100 - total) : nil, parts: parts)
    }
}

import Foundation

struct CarModule: Identifiable {
    var id: String { address }
    var address: String
    var name: String
    var codes: [String]?   // nil = nu a dat lista
}

/// Citire de coduri din modulele unei masini oarecare, prin UDS sau KWP direct pe CAN. Doar citire.
enum Modules {
    private static func payload(_ raw: String, _ test: ([UInt8]) -> Bool) -> (String, [UInt8])? {
        for (head, b) in OBD.frames(raw, prefix: "7") where test(b) { return (head, b) }
        return nil
    }

    /// Adresa de la care a venit raspunsul la TesterPresent.
    static func responder(_ raw: String) -> String? {
        payload(raw) { $0.first == 0x7E || ($0.count >= 2 && $0[0] == 0x7F && $0[1] == 0x3E) }?.0
    }

    private static func code(_ a: UInt8, _ b: UInt8) -> String {
        let letters = ["P", "C", "B", "U"]
        return (letters[Int(a >> 6)] + String((a >> 4) & 3) + String(a & 0x0F, radix: 16)
            + String(b >> 4, radix: 16) + String(b & 0x0F, radix: 16)).uppercased()
    }

    /// 59 02 mask [3 octeti cod, stare]
    static func uds(_ raw: String) -> [String]? {
        guard let (_, b) = payload(raw, { $0.count >= 3 && $0[0] == 0x59 && $0[1] == 0x02 }) else { return nil }
        var out: [String] = []
        var i = 3
        while i + 3 < b.count {
            // doar defect prezent, in asteptare sau confirmat
            if b[i + 3] & 0x0D != 0 { out.append(code(b[i], b[i + 1]) + String(format: "-%02X", b[i + 2])) }
            i += 4
        }
        return out
    }

    /// 58 n [2 octeti cod, stare]
    static func kwp(_ raw: String) -> [String]? {
        guard let (_, b) = payload(raw, { $0.count >= 2 && $0[0] == 0x58 }) else { return nil }
        var out: [String] = []
        var i = 2
        while i + 2 < b.count && out.count < Int(b[1]) {
            out.append(code(b[i], b[i + 1]))
            i += 3
        }
        return out
    }

    /// Numele sunt presupuneri dupa adresa obisnuita a producatorului.
    static func name(_ address: Int, make: String?) -> String {
        if address == 0x7E0 { return "Motor" }
        if address == 0x7E1 { return "Cutie de viteze" }
        var table: [Int: String] = [:]
        switch make {
        case "Volkswagen", "Audi", "Skoda", "Seat":
            table = [0x710: "Gateway", 0x712: "Direcție", 0x713: "Frâne / ABS", 0x714: "Ceasuri de bord", 0x715: "Airbag", 0x746: "Climatizare"]
        case "Toyota", "Lexus":
            table = [0x7A1: "Direcție", 0x7B0: "Frâne / ABS", 0x7C0: "Ceasuri de bord", 0x7C4: "Climatizare", 0x780: "Airbag"]
        default: break
        }
        return table[address].map { "\($0) (probabil)" } ?? "Modul necunoscut"
    }

    static func prompt(_ modules: [CarModule], car: String, vin: String, engineCodes: [String]) -> String {
        var out = ["Explica in romana codurile de mai jos, cat de grave sunt si ce verific. NU e Lexusul meu. Numele modulelor sunt presupuse dupa adresa. Nu inventa sensul unui cod pe care nu il stii.",
                   "MASINA: \(car) | serie sasiu: \(vin.isEmpty ? "necunoscuta" : vin)",
                   "Motor si transmisie (OBD standard): \(engineCodes.isEmpty ? "niciun cod citit" : engineCodes.joined(separator: ", "))"]
        for m in modules {
            out.append("\(m.address) \(m.name): \(m.codes.map { $0.isEmpty ? "niciun cod activ" : $0.joined(separator: " ") } ?? "nu a dat lista")")
        }
        return out.joined(separator: "\n")
    }
}

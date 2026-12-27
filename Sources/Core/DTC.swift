import Foundation

struct FoundCode: Identifiable, Equatable {
    var id: String { code + status }
    var code: String
    var status: String // confirmat / in asteptare / permanent
}

struct DTCInfo {
    var title: String
    var severity: Int? // 1...10, nil = nu stim
    var advice: String
    var severityLabel: String {
        guard let s = severity else { return "necunoscută" }
        return s >= 9 ? "oprește mașina" : (s >= 7 ? "urgent" : (s >= 4 ? "repară curând" : "minor"))
    }
}

enum DTC {
    private static func i(_ t: String, _ s: Int, _ a: String) -> DTCInfo { DTCInfo(title: t, severity: s, advice: a) }

    static let table: [String: DTCInfo] = {
        var t: [String: DTCInfo] = [:]
        func add(_ codes: [String], _ info: (String) -> DTCInfo) { for (n, c) in codes.enumerated() { t[c] = info("\(n + 1)") } }
        for (code, side) in [("P0010", "admisie, banca 1"), ("P0013", "evacuare, banca 1"), ("P0020", "admisie, banca 2"), ("P0023", "evacuare, banca 2")] {
            t[code] = i("Circuit supapă VVT-i (\(side))", 6, "Verifică supapa de ulei VVT, conectorul și nivelul uleiului.")
        }
        for (code, side) in [("P0011", "admisie, banca 1"), ("P0012", "admisie, banca 1"), ("P0014", "evacuare, banca 1"), ("P0015", "evacuare, banca 1"),
                             ("P0021", "admisie, banca 2"), ("P0022", "admisie, banca 2"), ("P0024", "evacuare, banca 2"), ("P0025", "evacuare, banca 2")] {
            t[code] = i("Distribuție variabilă în afara poziției (\(side))", 6, "Verifică uleiul (nivel, vâscozitate) și supapa VVT.")
        }
        for c in ["P0016", "P0017", "P0018", "P0019"] {
            t[c] = i("Arbore cotit și ax cu came nesincronizate", 8, "Nu tura motorul. Verifică distribuția și senzorii cât mai repede.")
        }
        for c in ["P0100", "P0101", "P0102", "P0103"] { t[c] = i("Senzor de aer (MAF): semnal în afara limitelor", 6, "Verifică admisia, mufa și curăță senzorul cu spray de MAF.") }
        for c in ["P0110", "P0112", "P0113"] { t[c] = i("Senzor temperatură aer admisie", 3, "Verifică mufa și firele, senzorul e de obicei în MAF.") }
        for c in ["P0115", "P0116", "P0117", "P0118"] { t[c] = i("Senzor temperatură lichid răcire", 6, "Verifică senzorul și mufa. Urmărește temperatura.") }
        t["P0125"] = i("Motorul nu ajunge la temperatura de buclă închisă", 4, "Termostat sau senzor de apă.")
        t["P0128"] = i("Termostat: motorul se încălzește prea încet", 4, "De obicei termostatul rămas deschis.")
        for c in ["P0120", "P0121", "P0122", "P0123", "P2135", "P2138", "P2119"] { t[c] = i("Clapetă de accelerație sau senzor de pedală", 8, "Poate intra în mod avarie. Verifică repede.") }
        for c in ["P0136", "P0137", "P0138", "P0139", "P0156", "P0157", "P0158", "P0159"] { t[c] = i("Sondă lambda după catalizator", 3, "Sondă, fire sau scurgere în evacuare.") }
        t["P0171"] = i("Amestec prea sărac, banca 1", 7, "Aer fals, MAF murdar sau presiune mică de benzină. Evită turația mare.")
        t["P0174"] = i("Amestec prea sărac, banca 2", 7, "Aer fals, MAF murdar sau presiune mică de benzină. Evită turația mare.")
        t["P0172"] = i("Amestec prea bogat, banca 1", 6, "MAF care citește greșit, injector care curge sau presiune prea mare.")
        t["P0175"] = i("Amestec prea bogat, banca 2", 6, "MAF care citește greșit, injector care curge sau presiune prea mare.")
        for c in ["P0087", "P0088", "P0190", "P0191", "P0192", "P0193"] { t[c] = i("Presiune pe rampa de benzină sau senzorul ei", 8, "Pompă sau senzor. Nu forța motorul. Miros de benzină: oprește.") }
        add(["P0201", "P0202", "P0203", "P0204", "P0205", "P0206"]) { i("Circuit injector cilindrul \($0)", 8, "Injector, mufă sau fir. Mergi puțin și lin.") }
        t["P0300"] = i("Rateuri pe mai mulți cilindri", 8, "Bujii, bobine, benzină. Dacă martorul clipește, oprește: distruge catalizatorul.")
        add(["P0301", "P0302", "P0303", "P0304", "P0305", "P0306"]) { i("Rateu cilindrul \($0)", 8, "Bujie, bobină sau injector. Martor care clipește: oprește.") }
        for c in ["P0325", "P0327", "P0328", "P0330", "P0332", "P0333"] { t[c] = i("Senzor de detonație", 7, "Motorul taie avans ca protecție. Verifică senzorul și firele.") }
        for c in ["P0335", "P0339"] { t[c] = i("Senzor arbore cotit", 8, "Motorul se poate opri din mers.") }
        for c in ["P0340", "P0341", "P0342", "P0343", "P0345", "P0365", "P0390"] { t[c] = i("Senzor ax cu came", 7, "Senzor sau fire, verifică și distribuția.") }
        add(["P0351", "P0352", "P0353", "P0354", "P0355", "P0356"]) { i("Circuit bobină cilindrul \($0)", 7, "Schimbă bobina între cilindri ca să confirmi.") }
        t["P0420"] = i("Catalizator sub eficiență, banca 1", 4, "Catalizator obosit, sondă sau scurgere în evacuare. Contează la ITP.")
        t["P0430"] = i("Catalizator sub eficiență, banca 2", 4, "Catalizator obosit, sondă sau scurgere în evacuare. Contează la ITP.")
        t["P0441"] = i("EVAP: debit de purjare incorect", 3, "Supapa de purjare sau furtunuri.")
        t["P0455"] = i("EVAP: scăpare mare de vapori", 4, "Bușonul rezervorului, furtunuri. Miros puternic: verifică imediat.")
        t["P0456"] = i("EVAP: scăpare foarte mică de vapori", 2, "Bușon sau garnitură.")
        t["P0505"] = i("Reglaj ralanti", 4, "Clapetă murdară sau aer fals.")
        t["P0560"] = i("Tensiune sistem în afara limitelor", 6, "Baterie, alternator, mase.")
        t["P0606"] = i("Defect intern calculator motor", 8, "Diagnoză în service.")
        t["P0700"] = i("Cutia automată a semnalat un defect", 6, "Citește codurile cutiei în service.")
        for c in ["P0710", "P0711", "P0712", "P0713"] { t[c] = i("Senzor temperatură ulei cutie", 6, "Senzor sau fire în cutie.") }
        for c in ["P0717", "P0722", "P0729", "P0730", "P0741", "P0748", "P0770", "P0776"] { t[c] = i("Cutie automată: senzor, solenoid sau patinare", 7, "Verifică uleiul de cutie și mergi lin până la diagnoză.") }
        for (c, x) in [("P2195", "sărac, banca 1"), ("P2196", "bogat, banca 1"), ("P2197", "sărac, banca 2"), ("P2198", "bogat, banca 2")] {
            t[c] = i("Sondă A/F blocată pe \(x)", 6, "Sonda din fața catalizatorului sau amestecul în sine.")
        }
        for (c, x) in [("P2096", "sărac, banca 1"), ("P2097", "bogat, banca 1"), ("P2098", "sărac, banca 2"), ("P2099", "bogat, banca 2")] {
            t[c] = i("Corecție după catalizator: \(x)", 4, "Scurgere în evacuare sau sondă.")
        }
        t["U0100"] = i("Fără comunicare cu calculatorul motor", 8, "Baterie, mufe, rețea CAN.")
        t["U0101"] = i("Fără comunicare cu calculatorul cutiei", 7, "Mufe și rețea CAN.")
        return t
    }()

    static func info(_ code: String) -> DTCInfo {
        if let known = table[code] { return known }
        let family: String
        switch code.prefix(3) {
        case "P00", "P01", "P02": family = "Alimentare sau aer"
        case "P03": family = "Aprindere sau rateuri"
        case "P04": family = "Emisii"
        case "P05": family = "Ralanti, viteză sau electric"
        case "P07", "P08", "P09": family = "Transmisie"
        default:
            family = code.hasPrefix("P1") ? "Cod specific producătorului" : (code.hasPrefix("B") ? "Caroserie" : (code.hasPrefix("C") ? "Șasiu" : (code.hasPrefix("U") ? "Comunicație" : "Motor sau transmisie")))
        }
        return DTCInfo(title: "\(family): cod fără traducere în aplicație", severity: nil,
                       advice: "Copiază raportul în chat sau caută codul exact în manualul de service.")
    }
}

struct CarProfile: Codable, Equatable {
    var make = "", model = "", year = "", engine = "", drive = "", km = "", mods = ""
    var isEmpty: Bool { make.isEmpty && model.isEmpty }
    var text: String {
        let base = [make, model, year, engine, drive].filter { !$0.isEmpty }.joined(separator: " ")
        return [base.isEmpty ? "nespecificata" : base, km.isEmpty ? "" : "\(km) km", mods.isEmpty ? "" : "Modificari: \(mods)"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func make(vin: String) -> String? {
        let w = String(vin.prefix(3))
        if w.hasPrefix("JTH") || w == "JTJ" || w == "2T2" { return "Lexus" }
        if w.hasPrefix("JT") || w == "SB1" || w == "VNK" || w == "NMT" || w == "4T1" || w == "5TD" { return "Toyota" }
        if w.hasPrefix("WBA") || w.hasPrefix("WBS") { return "BMW" }
        if w.hasPrefix("WDB") || w.hasPrefix("WDD") || w.hasPrefix("W1K") { return "Mercedes-Benz" }
        if w.hasPrefix("WVW") { return "Volkswagen" }
        if w.hasPrefix("WAU") { return "Audi" }
        let more = ["WV1": "Volkswagen", "WV2": "Volkswagen", "TMB": "Skoda", "VSS": "Seat", "TRU": "Audi", "VF1": "Renault", "VF3": "Peugeot",
                    "VF7": "Citroen", "ZFA": "Fiat", "UU1": "Dacia", "WF0": "Ford", "W0L": "Opel", "W0V": "Opel", "JMZ": "Mazda", "JHM": "Honda",
                    "SHH": "Honda", "NLA": "Honda", "KMH": "Hyundai", "TMA": "Hyundai", "KNA": "Kia", "KNE": "Kia", "U5Y": "Kia", "YV1": "Volvo",
                    "SAL": "Land Rover", "JN1": "Nissan", "SJN": "Nissan", "TSM": "Suzuki", "WME": "Smart", "WMW": "Mini", "WP0": "Porsche"]
        return more[w]
    }
}

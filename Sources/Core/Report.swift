import Foundation

enum Report {
    /// Text gata de lipit in chat: cererea, masina, observatiile, istoricul si datele.
    static func prompt(_ trip: Trip, car: String, history: [Trip]) -> String {
        var out = ["""
        Analizeaza raportul OBD de mai jos de pe masina mea. Raspunde in romana, scurt si direct:
        1. Ce s-a intamplat in tura, cronologic (pornire, incalzire, stil de mers, acceleratii).
        2. Ce e anormal, cu valorile si momentele exacte.
        3. Cauze probabile si cat de sigur esti. Separa ce arata datele de ce presupui.
        4. Ce verific concret, in ordinea costului.
        5. Compara cu turele anterioare.
        Nu inventa valori. Daca datele nu ajung, spune ce mai trebuie masurat.
        Note: trim = scurt + lung. bucla 2 = inchisa, 4 = deschisa (sarcina mare sau injectie taiata). Consumul e estimat din MAF corectat cu trim. Treapta e calculata, nu citita.
        """]
        if let v = trip.vehicle {
            out.append("ATENTIE: aceasta NU este masina mea obisnuita, nu folosi presupuneri despre Lexus IS250.")
            out.append("MASINA: \(v)")
        } else {
            out.append("MASINA: \(car)")
        }
        let note = (trip.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        out.append("CE AM OBSERVAT: \(note.isEmpty ? "nimic notat" : note)")
        let older = history.filter { $0.id != trip.id && $0.start < trip.start && $0.demo == trip.demo && $0.vehicle == trip.vehicle }.prefix(6)
        if !older.isEmpty {
            out.append("TURE ANTERIOARE (data | min | km | trim croaziera B1/B2 | coduri):")
            for t in older {
                let z = Analysis.trimByZone(t.samples).first { $0.label.hasPrefix("croaziera") }
                let codes = t.dtcConfirmed + t.dtcPending + t.dtcPermanent
                out.append("\(day(t.start)) | \(Analysis.f(t.duration / 60, 0)) | \(Analysis.f(t.distance, 1)) | \(Analysis.f(z?.bank1))/\(Analysis.f(z?.bank2)) | \(list(codes))")
            }
        }
        out.append("")
        out.append(text(trip))
        return out.joined(separator: "\n")
    }

    static func day(_ d: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df.string(from: d)
    }

    static func text(_ trip: Trip) -> String {
        let s = trip.samples
        let f = Analysis.f
        var out: [String] = []
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        let title = trip.vehicle.map { "RAPORT OBD: \($0)\(trip.diesel == true ? " (diesel)" : "")" } ?? "RAPORT 4GR-FSE (IS250 AWD)"
        out.append(title + (trip.demo ? " [DEMO, date simulate]" : ""))
        out.append("Start: \(df.string(from: trip.start)) | durata \(f(trip.duration / 60, 1)) min | \(f(trip.distance, 1)) km")
        let l = trip.fuelLitres, d = trip.distance
        if !trip.guest { out.append("Benzina estimata din MAF: \(f(l, 2)) L" + (d > 0.5 ? " | \(f(l / d * 100, 1)) L/100" : "")) }
        out.append("PID-uri suportate: \(trip.supported.joined(separator: " "))")

        out.append("\n== ERORI ==")
        if trip.scanned {
            out.append("Confirmate: \(list(trip.dtcConfirmed)) | In asteptare: \(list(trip.dtcPending)) | Permanente: \(list(trip.dtcPermanent))")
            for c in trip.dtcConfirmed + trip.dtcPending + trip.dtcPermanent {
                let d = DTC.info(c)
                out.append("\(c): \(d.title) (gravitate \(d.severity.map(String.init) ?? "?")/10)")
            }
            out.append("Rateuri (mod 06): " + (trip.misfires.isEmpty ? "ECU nu a raportat" : trip.misfires.joined(separator: "; ")))
        } else {
            out.append("Scanarea nu s-a facut in aceasta tura.")
        }

        if let r = trip.readiness { out.append("Martor motor: \(trip.mil == true ? "APRINS" : "stins") | Monitoare: \(r.joined(separator: ", "))") }
        let h = Health.of(trip)
        out.append("\n== SCOR SANATATE: \(h.score.map { "\($0)/100" } ?? "date insuficiente") ==")
        for p in h.parts { out.append("\(p.name): \(p.penalty.map { "-\($0)" } ?? "nemasurat") (\(p.reason))") }

        out.append("\n== REZUMAT ==")
        for i in Analysis.insights(trip) { out.append("- [\(tag(i.level))] \(i.title): \(i.value). \(i.detail)") }
        out += Power.report(trip)
        out.append(range("RPM", s.map { $0.rpm }, 0))
        if trip.guest {
            out.append(range("Presiune admisie kPa", s.compactMap { $0.map }, 0))
            out.append(range("EGR comandat %", s.compactMap { $0.egr }, 0))
        }
        out.append(range("Viteza km/h", s.map { $0.speed }, 0))
        out.append(range("Lichid racire C", s.compactMap { $0.coolant }, 0))
        out.append(range("IAT C", s.compactMap { $0.iat }, 0))
        out.append(range("Exterior C", s.compactMap { $0.ambient }, 0))
        out.append(range("MAF g/s", s.map { $0.maf }, 1))
        out.append(range("Avans grade", s.map { $0.timing }, 1))
        out.append(range("Tensiune V", s.compactMap { $0.volts }, 2))
        out.append(range("Rampa MPa", s.compactMap { $0.rail }, 1))
        out.append(range("Purjare EVAP %", s.compactMap { $0.purge }, 0))
        out.append(range("Catalizator B1 C", s.compactMap { $0.cat1 }, 0))
        out.append(range("Catalizator B2 C", s.compactMap { $0.cat2 }, 0))
        let idle = s.filter { $0.speed < 1 && $0.rpm > 400 && $0.rpm < 1100 && ($0.coolant ?? 0) > 75 }
        if let m = Analysis.avg(idle.map { $0.rpm }) {
            let sd = (idle.map { pow($0.rpm - m, 2) }.reduce(0, +) / Double(idle.count)).squareRoot()
            out.append("Ralanti cald: \(f(m, 0)) rpm (abatere \(f(sd, 0))), MAF \(f(Analysis.avg(idle.map { $0.maf }), 2)) g/s, \(idle.count) s")
        }

        out.append("\n== TRIM TOTAL (bucla inchisa, motor cald): zona | secunde | B1% | B2% ==")
        for r in Analysis.trimByZone(s) + Analysis.trimByMAF(s) { out.append("\(r.label) | \(r.seconds) | \(f(r.bank1, 1)) | \(f(r.bank2, 1))") }

        out.append("\n== EVENIMENTE (\(trip.events.count)) ==")
        let marks = trip.events.filter { $0.kind == "marcaj" }
        let auto = trip.events.filter { $0.kind != "marcaj" }
        for e in marks.prefix(20) {
            out.append("* \(clock(e.t)) MARCAJ SOFER: \(e.note)")
            out.append(header)
            for x in e.context { out.append(row(x)) }
        }
        for e in auto.prefix(40) {
            out.append("* \(clock(e.t)) \(e.kind): \(e.note)")
            if let x = e.context.last { out.append("  " + row(x)) }
        }
        if auto.count > 40 { out.append("(inca \(auto.count - 40) evenimente omise)") }

        if s.contains(where: { $0.atf1 != nil }) {
            out.append("\n== CUTIE (21 82, experimental) ==")
            out.append(range("ATF 1 C", s.compactMap { $0.atf1 }, 0))
            out.append(range("ATF 2 C", s.compactMap { $0.atf2 }, 0))
        }
        var gears = [Int: Int]()
        for x in s { if let g = Analysis.gear(rpm: x.rpm, speed: x.speed) { gears[g, default: 0] += 1 } }
        if !gears.isEmpty && !trip.guest { out.append("Secunde pe treapta (estimat): " + gears.keys.sorted().map { "\($0): \(gears[$0]!)" }.joined(separator: ", ")) }
        if let p = trip.probe, !p.isEmpty {
            out.append("\n== SONDA TOYOTA (raspunsuri brute, de decodat) ==")
            out += p
        }

        let wot = s.filter { $0.throttle > 70 }
        out.append("\n== ACCELERATII LA CLAPETA MARE (\(wot.count) s) ==")
        if !wot.isEmpty {
            out.append(header + ",VE%")
            for x in wot.prefix(60) { out.append(row(x) + "," + f(Analysis.volumetricEfficiency(x), 0)) }
        }

        let step = max(1, Int((Double(s.count) / 240).rounded(.up)))
        out.append("\n== CRONOLOGIE (un rand la \(step) s) ==")
        out.append(header)
        for i in stride(from: 0, to: s.count, by: step) { out.append(row(s[i])) }
        return out.joined(separator: "\n")
    }

    static let header = "t,rpm,kmh,clapeta,sarcina,avans,maf,racire,iat,st1,lt1,st2,lt2,lambda1,lambda2,lambdaCmd,rampa,purjare,bucla"

    static func row(_ x: Sample) -> String {
        let f = Analysis.f
        return [clock(x.t), f(x.rpm, 0), f(x.speed, 0), f(x.throttle, 0), f(x.load, 0), f(x.timing, 1), f(x.maf, 1),
                f(x.coolant, 0), f(x.iat, 0), f(x.st1, 1), f(x.lt1, 1), f(x.st2, 1), f(x.lt2, 1),
                f(x.lambda1, 2), f(x.lambda2, 2), f(x.lambdaCmd, 2), f(x.rail, 1), f(x.purge, 0), f(x.fuelStatus, 0)].joined(separator: ",")
    }

    static func clock(_ t: Double) -> String { String(format: "%d:%04.1f", Int(t) / 60, t.truncatingRemainder(dividingBy: 60)) }
    static func list(_ a: [String]) -> String { a.isEmpty ? "niciuna" : a.joined(separator: " ") }
    static func tag(_ l: Level) -> String { ["OK", "INFO", "ATENTIE", "PROBLEMA"][l.rawValue] }
    static func range(_ name: String, _ a: [Double], _ d: Int) -> String {
        guard let lo = a.min(), let hi = a.max() else { return "\(name): fara date" }
        return "\(name): min \(Analysis.f(lo, d)), medie \(Analysis.f(Analysis.avg(a), d)), max \(Analysis.f(hi, d))"
    }
}

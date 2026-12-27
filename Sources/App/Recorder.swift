import SwiftUI
import CoreBluetooth
import UserNotifications

enum Phase { case idle, connecting, recording, engineOff }

final class Recorder: ObservableObject {
    @Published var status = "Neconectat"
    @Published var phase = Phase.idle
    @Published var finished: Trip?
    @Published var lastMark: String?
    var quiet = false // screenshot mode, no permission prompts
    @Published var found: [CBPeripheral] = []
    @Published var engine: Engine?
    @Published var live = Sample()
    @Published var trips: [Trip] = []
    @Published var serviceMessage: String?
    @Published var servicing = false
    private var hasATF = false
    @Published var adapterOK = false
    @Published var vehicleOK = false
    @Published var ecuOK = false
    @Published var codes: [FoundCode] = []
    @Published var scannedAt: Date?
    @Published var scanning = false
    @Published var vin = UserDefaults.standard.string(forKey: "vin") ?? ""
    /// false = Lexusul (implicit), true = masina altcuiva
    @Published var guest = false
    @Published var guestVin = ""
    @Published var guestName = ""
    @Published var protocolName = ""
    @Published var looksForeign = false
    @Published var modules: [CarModule] = []
    @Published var moduleProgress: Double?
    @Published var modulesAt: Date?

    private var ble: BLEAdapter?
    private var adapter: Adapter?
    private var generation = 0
    private var supported: Set<UInt8> = []
    private var cycle = 0
    private var startTime = Date()
    private var lastSave = Date()
    private var lastScan = Date()
    private var silent = 0
    private var scanRequested = false
    private var offSince: Date?

    private let fast: [UInt8] = [0x0C, 0x0D, 0x11, 0x04, 0x0E, 0x10]
    private let slow: [[UInt8]] = [[0x05, 0x0F, 0x06, 0x07, 0x08, 0x09], [0x03, 0x23, 0x2E, 0x44, 0x34, 0x38],
                                   [0x42, 0x46, 0x33, 0x3C, 0x3E, 0x15], [0x19, 0x24, 0x28]]

    init() { load() }

    // MARK: connection

    private func reset(guest other: Bool) {
        guest = other; guestVin = ""; guestName = ""; protocolName = ""; looksForeign = false
        codes = []; scannedAt = nil; modules = []; modulesAt = nil; serviceMessage = nil
    }

    func connect(other: Bool = false) {
        disconnect()
        reset(guest: other)
        phase = .connecting; found = []
        if !quiet { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        let b = BLEAdapter()
        b.onStatus = { [weak self] in self?.status = $0 }
        b.onFound = { [weak self] p in
            guard let self = self, !self.found.contains(where: { $0.identifier == p.identifier }) else { return }
            self.found.append(p)
        }
        b.onReady = { [weak self] name in self?.initialise(demo: false, name: name) }
        b.onLost = { [weak self] in
            self?.adapterOK = false; self?.vehicleOK = false; self?.ecuOK = false
            self?.finishTrip()
            self?.phase = .connecting
        }
        ble = b; adapter = b
        b.scan()
    }

    func pick(_ p: CBPeripheral) { found = []; ble?.connect(p) }

    func demo(other: Bool = false) {
        disconnect()
        reset(guest: other)
        phase = .connecting
        adapter = DemoAdapter()
        initialise(demo: true, name: "Simulator")
    }

    func disconnect() {
        finishTrip()
        adapter?.stop()
        adapter = nil; ble = nil
        phase = .idle; found = []; status = "Neconectat"
        adapterOK = false; vehicleOK = false; ecuOK = false
        scanning = false; servicing = false; moduleProgress = nil
    }

    // MARK: ELM setup

    private func run(_ commands: [String], timeout: Double = 3, _ each: @escaping (String, String) -> Void, then: @escaping () -> Void) {
        let gen = generation
        var queue = commands
        func next() {
            guard gen == generation, let a = adapter else { return }
            if queue.isEmpty { then(); return }
            let c = queue.removeFirst()
            a.send(c, timeout: c == "0100" ? 12 : timeout) { reply in
                guard gen == self.generation else { return }
                each(c, reply)
                next()
            }
        }
        next()
    }

    private func initialise(demo: Bool, name: String) {
        generation += 1
        adapterOK = true; vehicleOK = false; ecuOK = false
        found = []; supported = []; silent = 0; hasATF = false; servicing = false; scanning = false; moduleProgress = nil
        status = "Initializare \(name)..."
        var diesel: Bool?
        run(["ATZ", "ATE0", "ATL0", "ATS0", "ATH1", "ATAT2", guest ? "ATSP0" : "ATSP6", "0100", "0120", "0140", "ATDPN", "0151"], { [weak self] cmd, reply in
            if cmd == "ATDPN" {
                let p = reply.uppercased().filter { $0.isHexDigit }
                self?.protocolName = String(p.suffix(1))
                return
            }
            if cmd == "0151" { diesel = OBD.mode01(reply)[0x51].map { $0 == 4 }; return }
            guard cmd.hasPrefix("01"), let base = Int(cmd.dropFirst(2), radix: 16) else { return }
            self?.supported.formUnion(OBD.supported(reply, base: base))
        }, then: { [weak self] in
            guard let self = self else { return }
            if self.supported.isEmpty {
                self.status = self.guest ? "Mașina nu răspunde. Pune contactul. Mașinile fără CAN (de obicei dinainte de 2008) nu sunt suportate." : "Mașina nu răspunde. Pune contactul."
                let gen = self.generation
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    if gen == self.generation { self.initialise(demo: demo, name: name) }
                }
                return
            }
            self.vehicleOK = true
            var t = Trip()
            t.demo = demo
            t.diesel = diesel
            if self.guest { t.vehicle = self.guestName.isEmpty ? "Altă mașină" : self.guestName }
            t.supported = self.supported.sorted().map { String(format: "%02X", $0) }
            self.engine = Engine(trip: t)
            self.startTime = Date(); self.lastSave = Date(); self.cycle = 0
            self.offSince = nil; self.silent = 0; self.phase = .recording
            self.status = demo ? "Demo, date simulate" : "Înregistrez"
            UIApplication.shared.isIdleTimerDisabled = true
            self.scanFaults { self.poll() }
        })
    }

    // MARK: faults

    func scanFaults(then: (() -> Void)? = nil) {
        lastScan = Date()
        var confirmed: [String] = [], pending: [String] = [], permanent: [String] = []
        var misfires: [Int: [String]] = [:]
        var answered = false
        let commands = ["0902", "0101", "03", "07", "0A", "06A2", "06A3", "06A4", "06A5", "06A6", "06A7"]
        run(commands, timeout: 4, { [weak self] cmd, reply in
            guard let self = self else { return }
            if cmd == "0902" {
                if let v = OBD.vin(reply) { self.readVIN(v) }
            }
            else if cmd == "0101" {
                if let r = OBD.readiness(reply) { self.engine?.trip.readiness = r.lines; self.engine?.trip.mil = r.mil }
            }
            else if cmd == "03" { answered = OBD.answered(reply, service: 0x43); confirmed = OBD.dtcs(reply, service: 0x43) }
            else if cmd == "07" { pending = OBD.dtcs(reply, service: 0x47) }
            else if cmd == "0A" { permanent = OBD.dtcs(reply, service: 0x4A) }
            else {
                for m in OBD.misfires(reply) {
                    misfires[m.cylinder, default: []].append("\(m.average ? "medie 10 cicluri" : "ciclul curent") \(m.count)")
                }
            }
        }, then: { [weak self] in
            guard let self = self, self.engine != nil else { return }
            self.engine?.trip.dtcConfirmed = confirmed
            self.engine?.trip.dtcPending = pending
            self.engine?.trip.dtcPermanent = permanent
            self.engine?.trip.misfires = misfires.keys.sorted().map { "cil \($0): " + misfires[$0]!.joined(separator: ", ") }
            self.engine?.trip.scanned = answered
            if answered { self.publish(confirmed, pending, permanent) }
            self.scanning = false
            if self.guest { then?() } else { self.probe { then?() } }
        })
    }

    private func readVIN(_ v: String) {
        if guest {
            guestVin = v
            if guestName.isEmpty { rename(names[v] ?? CarProfile.make(vin: v) ?? "Altă mașină") }
            return
        }
        // Lexusul: o serie de alta masina nu se salveaza peste a lui
        let other = (CarProfile.make(vin: v).map { $0 != "Lexus" } ?? false) || (!vin.isEmpty && vin != v && !v.hasPrefix("JTH"))
        looksForeign = other
        if other { return }
        vin = v
        if engine?.trip.demo == false { UserDefaults.standard.set(v, forKey: "vin") }
    }

    private var names: [String: String] { UserDefaults.standard.dictionary(forKey: "guests") as? [String: String] ?? [:] }

    func rename(_ name: String) {
        guestName = name
        engine?.trip.vehicle = name.isEmpty ? "Altă mașină" : name
        if !guestVin.isEmpty && !name.isEmpty {
            var all = names; all[guestVin] = name
            UserDefaults.standard.set(all, forKey: "guests")
        }
    }

    // MARK: modules of another car (read only)

    /// Intreaba fiecare adresa de diagnoza cine raspunde, apoi citeste codurile celor gasite.
    func findModules() {
        guard phase == .engineOff, !servicing, !scanning, moduleProgress == nil, adapter != nil else { return }
        moduleProgress = 0; serviceMessage = nil; modules = []; modulesAt = nil
        generation += 1
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, gen == self.generation else { return }
            var running = false
            self.run(["ATSH7DF", "010C"], { c, r in if c == "010C" { running = (OBD.mode01(r)[0x0C] ?? 0) > 300 } }, then: {
                if running && !self.demoMode { self.moduleProgress = nil; self.finishService("Motorul merge. Oprește-l și lasă doar contactul."); return }
                self.run(["ATCM700", "ATCF700", "ATST20"], { _, _ in }, then: { self.discover(0x700, []) })
            })
        }
    }

    private func discover(_ address: Int, _ found: [(Int, String)]) {
        if address > 0x7E7 { read(found, []); return }
        if address == 0x7DF { discover(address + 1, found); return }
        moduleProgress = Double(address - 0x700) / Double(0xE8) * 0.8
        var hit: String?
        run([String(format: "ATSH%03X", address), "3E00"], timeout: 1, { c, r in
            if c == "3E00" { hit = Modules.responder(r) }
        }, then: { [weak self] in
            self?.discover(address + 1, hit.map { found + [(address, $0)] } ?? found)
        })
    }

    private func read(_ left: [(Int, String)], _ done: [CarModule]) {
        guard let (address, answer) = left.first else {
            run(["ATAR", "ATFCSM0", "ATST32", "ATSH7DF"], { _, _ in }, then: { [weak self] in
                guard let self = self else { return }
                self.modules = done; self.modulesAt = Date(); self.moduleProgress = nil
                self.waitForStart(since: Date())
            })
            return
        }
        moduleProgress = 0.8 + 0.2 * Double(done.count) / Double(done.count + left.count)
        let a = String(format: "%03X", address)
        var codes: [String]?
        let make = CarProfile.make(vin: guestVin)
        run(["ATSH" + a, "ATCRA" + answer, "ATFCSH" + a, "ATFCSD300000", "ATFCSM1", "1902AF"], timeout: 4, { c, r in
            if c == "1902AF" { codes = Modules.uds(r) }
        }, then: { [weak self] in
            guard let self = self else { return }
            let finish = {
                let m = CarModule(address: a, name: Modules.name(address, make: make), codes: codes)
                self.read(Array(left.dropFirst()), done + [m])
            }
            if codes != nil { finish(); return }
            self.run(["1802FF00"], timeout: 4, { _, r in codes = Modules.kwp(r) }, then: finish)
        })
    }

    private var demoMode: Bool { adapter is DemoAdapter }

    /// Doar pentru capturile de ecran: opreste "motorul" demo.
    func demoStop() {
        generation += 1
        finishTrip()
        finished = nil
        phase = .engineOff
    }

    func requestScan() { scanRequested = true }

    private func publish(_ confirmed: [String], _ pending: [String], _ permanent: [String]) {
        codes = confirmed.map { FoundCode(code: $0, status: "confirmat") }
            + pending.map { FoundCode(code: $0, status: "în așteptare") }
            + permanent.map { FoundCode(code: $0, status: "permanent") }
        scannedAt = Date()
    }

    /// Butonul "Scanează": in mers cere scanarea in bucla, cu motorul oprit citeste direct.
    func scanErrors() {
        guard !scanning, !servicing else { return }
        if phase == .recording { scanning = true; serviceMessage = nil; requestScan(); return }
        guard phase == .engineOff, adapter != nil else { return }
        scanning = true; serviceMessage = nil
        generation += 1
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, gen == self.generation else { return }
            self.readCodes { ok in
                self.scanning = false
                if !ok { self.serviceMessage = "ECU nu a răspuns. Pune contactul și scanează din nou." }
                self.waitForStart(since: Date())
            }
        }
    }

    private func readCodes(then: @escaping (Bool) -> Void) {
        var found: [[String]] = [[], [], []]
        var answered = false
        run(["ATSH7DF", "03", "07", "0A"], timeout: 4, { cmd, r in
            if cmd == "03" { answered = OBD.answered(r, service: 0x43); found[0] = OBD.dtcs(r, service: 0x43) }
            if cmd == "07" { found[1] = OBD.dtcs(r, service: 0x47) }
            if cmd == "0A" { found[2] = OBD.dtcs(r, service: 0x4A) }
        }, then: { [weak self] in
            if answered { self?.publish(found[0], found[1], found[2]) }
            then(answered)
        })
    }

    /// Read only Toyota requests; raw answers go in the report so unknown values can be decoded later.
    private func probe(then: @escaping () -> Void) {
        let commands = ["ATSH7E0", "2182", "21D9", "2101", "ATSH7E1", "2182", "ATSH7DF"]
        var header = "7E0"
        let t = Date().timeIntervalSince(startTime)
        let coolant = Analysis.f(engine?.values[0x05], 0)
        run(commands, timeout: 2, { [weak self] cmd, reply in
            guard let self = self else { return }
            if cmd.hasPrefix("ATSH") { header = String(cmd.dropFirst(4)); return }
            let clean = reply.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: ">", with: "").trimmingCharacters(in: .whitespaces)
            var list = self.engine?.trip.probe ?? []
            if list.count < 40 { list.append("\(Report.clock(t)) apa \(coolant) | \(header) \(cmd): \(clean.prefix(240))") }
            self.engine?.trip.probe = list
            if header == "7E0" && cmd == "2182" && OBD.atf(reply).0 != nil { self.hasATF = true }
        }, then: then)
    }

    private func readATF(then: @escaping () -> Void) {
        run(["ATSH7E0", "2182", "ATSH7DF"], timeout: 1.5, { [weak self] cmd, reply in
            guard cmd == "2182" else { return }
            let v = OBD.atf(reply)
            if v.0 != nil { self?.engine?.atf1 = v.0; self?.engine?.atf2 = v.1 }
        }, then: then)
    }

    // MARK: service actions, only with ignition on and engine off

    func clearCodes() {
        guard phase == .engineOff, !servicing, adapter != nil else { return }
        servicing = true
        serviceMessage = "Lucrez, nu porni motorul..."
        generation += 1 // stops the start-up watcher
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self = self, gen == self.generation else { return }
            var before = "-", after = "-", ok = false, running = false
            func trims(_ r: String) -> String {
                let v = OBD.mode01(r)
                return v[0x07] == nil ? "-" : "B1 \(Analysis.f(v[0x07]))% / B2 \(Analysis.f(v[0x09]))%"
            }
            self.run(["ATSH7DF", "010C"], { cmd, r in if cmd == "010C" { running = (OBD.mode01(r)[0x0C] ?? 0) > 300 } }, then: {
                if running { self.finishService("Motorul merge. Oprește-l și lasă doar contactul."); return }
                self.run(["010709", "04"], timeout: 6, { cmd, r in
                    if cmd == "04" { ok = OBD.frames(r).values.contains { $0.first == 0x44 } }
                    else { before = trims(r) }
                }, then: {
                    let g = self.generation
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        guard g == self.generation else { return }
                        self.run(["010709"], timeout: 4, { _, r in after = trims(r) }, then: {
                            self.readCodes { _ in self.finishService(ok
                                ? "ECU a confirmat ștergerea.\nTrim lung înainte: \(before)\nDupă: \(after)"
                                : "ECU nu a confirmat. Pune contactul fără să pornești și încearcă din nou.") }
                        })
                    }
                })
            })
        }
    }

    private func finishService(_ message: String) {
        serviceMessage = message
        servicing = false
        waitForStart(since: Date())
    }

    // MARK: polling, continues in the background because every reply triggers the next request

    private func request(_ pids: [UInt8]) -> [String] {
        let p = pids.filter { supported.contains($0) }
        return p.isEmpty ? [] : ["01" + p.map { String(format: "%02X", $0) }.joined()]
    }

    private func poll() {
        cycle += 1
        let commands = request(fast) + request(slow[cycle % slow.count])
        if commands.isEmpty { return }
        run(commands, timeout: 1.5, { [weak self] _, reply in
            guard let self = self else { return }
            let v = OBD.mode01(reply)
            if v.isEmpty { self.silent += 1; return }
            self.silent = 0
            if !self.ecuOK { self.ecuOK = true }
            for (k, x) in v { self.engine?.values[k] = x }
        }, then: { [weak self] in
            guard let self = self, self.engine != nil else { return }
            if self.silent > 6 || (self.engine?.values[0x0C] ?? 0) < 300 {
                let since = self.offSince ?? Date()
                self.offSince = since
                if Date().timeIntervalSince(since) > 8 { // engine stopped
                    self.finishTrip()
                    self.waitForStart(since: Date())
                    return
                }
            } else {
                self.offSince = nil
            }
            let t = Date().timeIntervalSince(self.startTime)
            self.engine?.tick(t)
            self.live = self.engine!.snapshot(t)
            if Date().timeIntervalSince(self.lastSave) > 30 { self.lastSave = Date(); self.save() }
            if self.hasATF && self.cycle % 12 == 0 && !self.scanRequested { self.readATF { self.poll() } }
            else if self.scanRequested || Date().timeIntervalSince(self.lastScan) > 600 {
                self.scanRequested = false
                self.scanFaults { self.poll() } } else { self.poll() }
        })
    }

    /// Engine is off: check every few seconds so the next start is recorded on its own.
    private func waitForStart(since: Date) {
        phase = .engineOff
        status = "Motor oprit. Aștept pornirea."
        let gen = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self = self, gen == self.generation, let a = self.adapter else { return }
            if Date().timeIntervalSince(since) > 600 { self.disconnect(); return }
            a.send("010C", timeout: 2) { reply in
                guard gen == self.generation else { return }
                if (OBD.mode01(reply)[0x0C] ?? 0) > 300 { self.initialise(demo: false, name: "adaptor") }
                else { self.waitForStart(since: since) }
            }
        }
    }

    func mark(_ note: String) {
        engine?.mark(note, t: Date().timeIntervalSince(startTime))
        lastMark = note
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.lastMark = nil }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        save()
    }

    // MARK: storage, everything stays on the phone

    private var folder: URL {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ture")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func save() {
        guard let t = engine?.trip, t.samples.count > 10, let d = try? JSONEncoder().encode(t) else { return }
        try? d.write(to: folder.appendingPathComponent(t.id.uuidString + ".json"), options: .atomic)
    }

    private func load() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        trips = files.compactMap { try? JSONDecoder().decode(Trip.self, from: Data(contentsOf: $0)) }.sorted { $0.start > $1.start }
    }

    private func finishTrip() {
        engine?.closePull()
        generation += 1
        if let t = engine?.trip, t.samples.count > 10 {
            save(); load()
            finished = t
            notifyFinished(t)
        }
        engine = nil
        live = Sample()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func notifyFinished(_ t: Trip) {
        guard !quiet, UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = "Motor oprit"
        c.body = "Tura de \(max(1, Int(t.duration / 60))) min e salvată. Atinge pentru raport."
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: t.id.uuidString, content: c, trigger: nil))
    }

    func update(_ t: Trip) {
        guard let d = try? JSONEncoder().encode(t) else { return }
        try? d.write(to: folder.appendingPathComponent(t.id.uuidString + ".json"), options: .atomic)
        load()
    }

    func deleteAll() {
        for t in trips { try? FileManager.default.removeItem(at: folder.appendingPathComponent(t.id.uuidString + ".json")) }
        load()
    }

    func delete(_ t: Trip) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(t.id.uuidString + ".json"))
        load()
    }
}

import Foundation
import CoreBluetooth

protocol Adapter: AnyObject {
    func send(_ cmd: String, timeout: Double, _ done: @escaping (String) -> Void)
    func stop()
}

/// Carista EVO speaks ELM327 over BLE. Everything runs on the main queue.
final class BLEAdapter: NSObject, Adapter, CBCentralManagerDelegate, CBPeripheralDelegate {
    var onStatus: (String) -> Void = { _ in }
    var onFound: (CBPeripheral) -> Void = { _ in }
    var onReady: (String) -> Void = { _ in }
    var onLost: () -> Void = {}

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var buffer = ""
    private var pending: ((String) -> Void)?
    private var sequence = 0
    private var stopped = false
    private var wantScan = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func scan() {
        stopped = false; wantScan = true
        guard central.state == .poweredOn else { onStatus("Porneste Bluetooth"); return }
        onStatus("Caut adaptorul...")
        central.scanForPeripherals(withServices: nil)
    }

    func connect(_ p: CBPeripheral) {
        wantScan = false; central.stopScan()
        peripheral = p; p.delegate = self
        UserDefaults.standard.set(p.identifier.uuidString, forKey: "adapter")
        onStatus("Ma conectez la \(p.name ?? "adaptor")...")
        central.connect(p) // stays pending until the adapter gets power
    }

    func stop() {
        stopped = true; wantScan = false; pending = nil; sequence += 1
        central.stopScan()
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil; tx = nil; rx = nil
    }

    func send(_ cmd: String, timeout: Double, _ done: @escaping (String) -> Void) {
        guard let p = peripheral, let tx = tx else { done("ERR"); return }
        buffer = ""; sequence += 1
        let mine = sequence
        pending = done
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(Data((cmd + "\r").utf8), for: tx, type: type)
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self = self, self.sequence == mine, let cb = self.pending else { return }
            self.pending = nil
            cb("TIMEOUT")
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn && wantScan { scan() }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard let name = p.name else { return }
        if p.identifier.uuidString == UserDefaults.standard.string(forKey: "adapter") || name.lowercased().contains("carista") {
            connect(p)
        } else {
            onFound(p)
        }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices(nil) }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { onStatus("Conectare esuata") }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        tx = nil; rx = nil; pending = nil; sequence += 1
        if stopped { return }
        onLost()
        onStatus("Astept adaptorul...")
        c.connect(p)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if rx != nil { return }
        let chars = service.characteristics ?? []
        guard let n = chars.first(where: { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }),
              let w = chars.first(where: { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }) else { return }
        rx = n; tx = w
        p.setNotifyValue(true, for: n)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if ch.isNotifying { onReady(p.name ?? "adaptor") }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value, let s = String(data: d, encoding: .utf8) else { return }
        buffer += s
        if buffer.contains(">"), let cb = pending {
            pending = nil; sequence += 1
            let reply = buffer
            buffer = ""
            cb(reply)
        }
    }
}

/// Fake 4GR-FSE for trying the app at home. Data is clearly labelled DEMO in reports.
final class DemoAdapter: Adapter {
    private var alive = true
    private let start = Date()
    private var header = "7DF"

    func stop() { alive = false }

    func send(_ cmd: String, timeout: Double, _ done: @escaping (String) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            guard let self = self, self.alive else { return }
            done(self.reply(cmd) + "\r>")
        }
    }

    private func reply(_ cmd: String) -> String {
        let t = Date().timeIntervalSince(start)
        if cmd.hasPrefix("ATSH") { header = String(cmd.dropFirst(4)) }
        if cmd == "ATDPN" { return "A6" }
        if cmd.hasPrefix("AT") { return "OK" }
        if cmd == "3E00" { return header == "715" ? "77F027E00" : (header == "713" ? "77D027E00" : "NO DATA") }
        if cmd == "1902AF" { return header == "715" ? "77F075902FF90101B09" : "77D035902FF" }
        if cmd == "0151" { return "7E803415101" }
        if cmd == "2182" { return "7E80661825240523F" }
        if cmd.hasPrefix("21") { return "NO DATA" }
        if cmd == "04" { return "7E80144" }
        if cmd == "03" { return "7E806430201720420" }
        if cmd == "0902" { return "NO DATA" }
        if cmd == "07" || cmd == "0A" {
            let service = cmd == "03" ? "43" : (cmd == "07" ? "47" : "4A")
            return "7E802" + service + "00"
        }
        if cmd.hasPrefix("06") { return "NO DATA" }
        if cmd == "0101" { return "7E80641010007E500" }
        guard cmd.hasPrefix("01") else { return "?" }
        var bytes: [UInt8] = [0x41]
        let pids = OBD.hexBytes(String(cmd.dropFirst(2)))
        for p in pids {
            if p == 0x00 || p == 0x20 || p == 0x40 {
                bytes += [p, 0xFF, 0xFF, 0xFF, p == 0x40 ? 0xFE : 0xFF]
                continue
            }
            guard let n = OBD.len[p] else { continue }
            bytes.append(p)
            let raw = value(p, t)
            if n == 1 { bytes.append(UInt8(max(0, min(255, raw)))) }
            else {
                let w = Int(max(0, min(65535, raw)))
                bytes += [UInt8(w >> 8), UInt8(w & 255)]
                if n == 4 { bytes += [0x80, 0x00] }
            }
        }
        return frame(bytes)
    }

    private func value(_ p: UInt8, _ t: Double) -> Double {
        let wave = (sin(t / 9) + 1) / 2
        // o acceleratie de 9 s cu schimbari la 6300, apoi croaziera
        let phase = t.truncatingRemainder(dividingBy: 30)
        let hard = phase < 9
        let kmh = hard ? 20 + phase * 11 : 45 + 20 * wave
        let ratio = hard ? ([122.8, 71.2, 48.9].first { kmh * $0 < 6300 } ?? 34.9) : 34.9
        let rpm = kmh * ratio
        let load = hard ? 0.92 : 0.18 + 0.45 * wave
        switch p {
        case 0x03: return 2 * 256
        case 0x04: return load * 255
        case 0x05: return 40 + min(88, 8 + t / 2)
        case 0x06, 0x08: return 128 + sin(t * 1.3) * 3
        case 0x07: return 128 + 6
        case 0x09: return 128 + 2
        case 0x0C: return rpm * 4
        case 0x0D: return kmh
        case 0x0E: return (64 + 28 - load * 20) * 2
        case 0x0F: return 40 + 18
        case 0x10: return rpm / 120 * 2.5 * load * 1.12 * 100
        case 0x11: return (hard ? 0.82 : 0.12 + wave * 0.3) * 255
        case 0x23: return (4 + load * 8) * 100
        case 0x2E: return wave * 90
        case 0x33: return 95
        case 0x42: return 14100
        case 0x46: return 40 + 4
        case 0x3C, 0x3E: return (520 + load * 200 + 40) * 10
        case 0x44: return 32768
        case 0x24, 0x28, 0x34, 0x38: return 32768 + sin(t * 2) * 600
        case 0x15, 0x19: return 0.65 * 200 * 256
        default: return 0
        }
    }

    private func frame(_ b: [UInt8]) -> String {
        func hex(_ a: ArraySlice<UInt8>) -> String { a.map { String(format: "%02X", $0) }.joined() }
        if b.count <= 7 { return "7E8" + String(format: "%02X", b.count) + hex(b[...]) }
        var out = "7E81" + String(format: "%03X", b.count) + hex(b[0..<6])
        var i = 6, n = 1
        while i < b.count {
            out += "\r7E82" + String(format: "%X", n & 15) + hex(b[i..<min(i + 7, b.count)])
            i += 7; n += 1
        }
        return out
    }
}

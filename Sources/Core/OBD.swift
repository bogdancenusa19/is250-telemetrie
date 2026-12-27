import Foundation

enum OBD {
    // Mode 01 data length per PID
    static let len: [UInt8: Int] = [0x01:4, 0x03:2, 0x04:1, 0x05:1, 0x0B:1, 0x2C:1, 0x51:1, 0x06:1, 0x07:1, 0x08:1, 0x09:1, 0x0C:2, 0x0D:1, 0x0E:1, 0x0F:1,
        0x10:2, 0x11:1, 0x15:2, 0x19:2, 0x1F:2, 0x23:2, 0x24:4, 0x28:4, 0x2E:1, 0x33:1, 0x34:4, 0x38:4, 0x3C:2, 0x3E:2, 0x42:2,
        0x44:2, 0x46:1, 0x49:1, 0x5C:1]

    static func decode(_ pid: UInt8, _ b: [UInt8]) -> Double? {
        guard let n = len[pid], b.count >= n else { return nil }
        let a = Double(b[0])
        let w = n >= 2 ? Double(b[0]) * 256 + Double(b[1]) : a
        switch pid {
        case 0x03: return a                                   // 2 = closed loop
        case 0x04, 0x11, 0x2E, 0x49: return a / 2.55
        case 0x05, 0x0F, 0x46, 0x5C: return a - 40
        case 0x06, 0x07, 0x08, 0x09: return (a - 128) / 1.28
        case 0x0C: return w / 4
        case 0x0B, 0x0D, 0x33, 0x51: return a
        case 0x2C: return a / 2.55
        case 0x0E: return a / 2 - 64
        case 0x10: return w / 100
        case 0x15, 0x19: return a / 200                       // rear O2 volts
        case 0x1F: return w
        case 0x23: return w * 10 / 1000                       // MPa
        case 0x24, 0x28, 0x34, 0x38, 0x44: return w * 2 / 65536 // lambda
        case 0x3C, 0x3E: return w / 10 - 40
        case 0x42: return w / 1000
        default: return nil
        }
    }

    /// Parses an ELM327 reply (ATH1, ATS0, 11 bit CAN) into payload bytes per ECU header, joining ISO-TP frames.
    static func frames(_ raw: String, prefix: String = "7E") -> [String: [UInt8]] {
        var perECU: [String: [[UInt8]]] = [:]
        for part in raw.uppercased().split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == ">" }) {
            let line = String(part).replacingOccurrences(of: " ", with: "")
            guard line.count >= 5, line.hasPrefix(prefix), line.allSatisfy({ $0.isHexDigit }) else { continue }
            let head = String(line.prefix(3))
            let data = hexBytes(String(line.dropFirst(3)))
            // "raspuns in asteptare" (7F xx 78): vine inaintea raspunsului real
            if data.count >= 4 && data[0] == 3 && data[1] == 0x7F && data[3] == 0x78 { continue }
            if !data.isEmpty { perECU[head, default: []].append(data) }
        }
        var out: [String: [UInt8]] = [:]
        for (head, list) in perECU {
            let first = list[0]
            let type = first[0] >> 4
            if type == 0 {
                let n = Int(first[0] & 0x0F)
                out[head] = Array(first.dropFirst().prefix(n))
            } else if type == 1, first.count > 2 {
                let total = Int(first[0] & 0x0F) << 8 | Int(first[1])
                var bytes = Array(first.dropFirst(2))
                for f in list.dropFirst() where f[0] >> 4 == 2 { bytes += f.dropFirst() }
                out[head] = Array(bytes.prefix(total))
            }
        }
        return out
    }

    static func hexBytes(_ s: String) -> [UInt8] {
        let c = Array(s)
        guard c.count % 2 == 0 else { return [] }
        var out: [UInt8] = []
        var i = 0
        while i < c.count {
            guard let v = UInt8(String(c[i...i+1]), radix: 16) else { return [] }
            out.append(v); i += 2
        }
        return out
    }

    static func mode01(_ raw: String) -> [UInt8: Double] {
        let f = frames(raw)
        guard let b = f["7E8"] ?? f.values.first(where: { $0.first == 0x41 }), b.first == 0x41 else { return [:] }
        var out: [UInt8: Double] = [:]
        var i = 1
        while i < b.count {
            let pid = b[i]
            guard let n = len[pid], i + n < b.count else { break }
            if let v = decode(pid, Array(b[(i + 1)...(i + n)])) { out[pid] = v }
            i += 1 + n
        }
        return out
    }

    /// Returns supported PIDs for a 0100/0120/0140 reply.
    static func supported(_ raw: String, base: Int) -> Set<UInt8> {
        guard let b = frames(raw)["7E8"], b.count >= 6, b[0] == 0x41, Int(b[1]) == base else { return [] }
        let mask = UInt32(b[2]) << 24 | UInt32(b[3]) << 16 | UInt32(b[4]) << 8 | UInt32(b[5])
        var s: Set<UInt8> = []
        for i in 0..<32 where (mask >> (31 - i)) & 1 == 1 { s.insert(UInt8(base + i + 1)) }
        return s
    }

    static func dtcs(_ raw: String, service: UInt8) -> [String] {
        var out: [String] = []
        for (_, b) in frames(raw) {
            guard b.count >= 2, b[0] == service else { continue }
            var i = 2 // b[1] is the number of codes on CAN
            while i + 1 < b.count {
                if b[i] != 0 || b[i + 1] != 0 {
                    let letters = ["P", "C", "B", "U"]
                    let code = letters[Int(b[i] >> 6)] + String((b[i] >> 4) & 3) + String(b[i] & 0x0F, radix: 16)
                        + String(b[i + 1] >> 4, radix: 16) + String(b[i + 1] & 0x0F, radix: 16)
                    out.append(code.uppercased())
                }
                i += 2
            }
        }
        return out.sorted()
    }

    /// Mode 09 PID 02: seria de sasiu.
    static func vin(_ raw: String) -> String? {
        guard let b = frames(raw)["7E8"], b.count >= 20, b[0] == 0x49, b[1] == 0x02 else { return nil }
        let chars = b.suffix(from: 3).filter { $0 > 32 && $0 < 127 }
        return chars.count == 17 ? String(decoding: chars, as: UTF8.self) : nil
    }

    static func answered(_ raw: String, service: UInt8) -> Bool { frames(raw).values.contains { $0.first == service } }

    /// PID 01: martor de motor si monitoare de emisii (motor pe benzina).
    static func readiness(_ raw: String) -> (mil: Bool, lines: [String])? {
        guard let b = frames(raw)["7E8"], b.count >= 6, b[0] == 0x41, b[1] == 0x01 else { return nil }
        let a = b[2], bb = b[3], c = b[4], d = b[5]
        var lines: [String] = []
        for (i, name) in ["Rateuri", "Sistem combustibil", "Componente"].enumerated() where (bb >> i) & 1 == 1 {
            lines.append("\(name): \((bb >> (i + 4)) & 1 == 0 ? "complet" : "incomplet")")
        }
        let names = ["Catalizator", "Catalizator incalzit", "EVAP", "Aer secundar", "Clima", "Sonda lambda", "Incalzire sonda", "EGR/VVT"]
        for (i, name) in names.enumerated() where (c >> i) & 1 == 1 {
            lines.append("\(name): \((d >> i) & 1 == 0 ? "complet" : "incomplet")")
        }
        return (a & 0x80 != 0, lines)
    }

    /// Toyota service 21 (read only): payload after "61 pid".
    static func local(_ raw: String, pid: UInt8) -> [UInt8]? {
        for (_, b) in frames(raw) where b.count > 2 && b[0] == 0x61 && b[1] == pid { return Array(b.dropFirst(2)) }
        return nil
    }

    /// ATF temperatures from 21 82. Experimental, implausible values are dropped.
    static func atf(_ raw: String) -> (Double?, Double?) {
        guard let d = local(raw, pid: 0x82) else { return (nil, nil) }
        func temp(_ i: Int) -> Double? {
            guard d.count > i else { return nil }
            let v = Double(d[i]) - 40 + (d.count > i + 1 ? Double(d[i + 1]) / 256 : 0)
            return v > -30 && v < 160 && d[i] != 0 ? v : nil
        }
        return (temp(0), d.count >= 4 ? temp(2) : nil)
    }

    /// Mode 06 misfire monitor (MID A2...A7 = cylinders 1...6). TID 0B = 10 cycle average, 0C = last cycle.
    static func misfires(_ raw: String) -> [(cylinder: Int, average: Bool, count: Int)] {
        guard let b = frames(raw)["7E8"], b.first == 0x46 else { return [] }
        var out: [(cylinder: Int, average: Bool, count: Int)] = []
        var i = 1
        while i + 8 < b.count {
            let mid = Int(b[i]), tid = b[i + 1]
            if mid >= 0xA2 && mid <= 0xA7 && (tid == 0x0B || tid == 0x0C) {
                out.append((cylinder: mid - 0xA1, average: tid == 0x0B, count: Int(b[i + 3]) * 256 + Int(b[i + 4])))
            }
            i += 9
        }
        return out
    }
}

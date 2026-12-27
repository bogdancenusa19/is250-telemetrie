import SwiftUI
import Charts
import CoreBluetooth

@main
struct IS250App: App {
    @StateObject private var recorder = Recorder()
    var body: some Scene {
        WindowGroup { RootView().environmentObject(recorder).preferredColorScheme(.dark).tint(Theme.accent) }
    }
}

enum Theme {
    static let accent = Color(red: 0.36, green: 0.72, blue: 1.0)
    static let good = Color(red: 0.30, green: 0.86, blue: 0.60)
    static let warn = Color(red: 1.0, green: 0.72, blue: 0.22)
    static let bad = Color(red: 1.0, green: 0.33, blue: 0.33)
    static let dim = Color.white.opacity(0.55)
    static let card = LinearGradient(colors: [Color(red: 0.11, green: 0.13, blue: 0.17), Color(red: 0.075, green: 0.09, blue: 0.12)], startPoint: .top, endPoint: .bottom)
    static let background = LinearGradient(colors: [Color(red: 0.05, green: 0.08, blue: 0.13), Color(red: 0.012, green: 0.016, blue: 0.026)], startPoint: .top, endPoint: .center)
    static func date(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "ro_RO")))
    }
}

extension Level {
    var color: Color {
        switch self {
        case .good: return Theme.good
        case .info: return Theme.accent
        case .warn: return Theme.warn
        case .bad: return Theme.bad
        }
    }
    var icon: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warn: return "exclamationmark.triangle.fill"
        case .bad: return "exclamationmark.octagon.fill"
        }
    }
}

enum Page: String, CaseIterable {
    case engine = "Motor", errors = "Erori", trips = "Rapoarte", car = "Mașina"
    var icon: String {
        switch self {
        case .engine: return "gauge.with.needle"
        case .trips: return "doc.text"
        case .errors: return "exclamationmark.triangle"
        case .car: return "car"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var r: Recorder
    @State private var page = Page.engine
    @State private var drawer = false
    @State private var setup = false
    @AppStorage("profile") private var saved = Data()

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch page {
            case .engine: EngineView()
            case .trips: TripsView()
            case .errors: ErrorsView()
            case .car: if r.guest && r.phase != .idle { GuestCarView() } else { CarView() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { Drawer(page: $page, open: $drawer) }
        .sheet(item: $r.finished) { FinishedSheet(trip: $0) }
        .sheet(isPresented: $setup) { SetupSheet() }
        .onAppear { if saved.isEmpty && !ProcessInfo.processInfo.arguments.contains("-shot") { setup = true } }
        .task { await screenshotMode() }
    }

    /// Used only by the build server: launch with "-shot live|drawer|finished|reports|service".
    private func screenshotMode() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-shot"), i + 1 < args.count else { return }
        r.quiet = true
        let mode = args[i + 1]
        if mode == "home" { return }
        if mode == "other" {
            r.demo(other: true)
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            page = .errors
            r.demoStop()
            r.findModules()
            return
        }
        if mode == "setup" { setup = true; return }
        r.demo()
        for _ in 0..<80 {
            if (r.engine?.trip.samples.count ?? 0) > 14 { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if mode == "drawer" { drawer = true }
        if mode == "finished" { r.disconnect() }
        if mode == "reports" { r.disconnect(); r.finished = nil; page = .trips }
        if mode == "errors" { page = .errors }
        if mode == "car" { r.disconnect(); r.finished = nil; page = .car }
    }
}

// MARK: bottom drawer, hidden until swiped up

struct Drawer: View {
    @EnvironmentObject var r: Recorder
    @Binding var page: Page
    @Binding var open: Bool
    @State private var touched = 0

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Capsule().fill(Color.white.opacity(0.35)).frame(width: 44, height: 5)
                if !open {
                    Text(r.lastMark.map { "Marcat: \($0)" } ?? (r.phase == .recording ? "Trage în sus: marcaje și meniu" : "Trage în sus pentru meniu"))
                        .font(.caption).foregroundStyle(r.lastMark == nil ? Theme.dim : Theme.good).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .contentShape(Rectangle())
            .onTapGesture { toggle(!open) }
            .accessibilityLabel(open ? "Ascunde meniul" : "Arată meniul")
            .accessibilityAddTraits(.isButton)

            if open {
                if r.phase == .recording {
                    HStack(spacing: 10) {
                        mark("Zăngănit", "waveform", "zanganit")
                        mark("Benzină", "fuelpump.fill", "miros de benzina")
                        mark("Altceva", "flag.fill", "altceva (zgomot sau comportament ciudat)")
                    }
                }
                HStack(spacing: 4) {
                    ForEach(Page.allCases, id: \.self) { p in
                        Button { page = p; toggle(false) } label: {
                            VStack(spacing: 3) {
                                Image(systemName: p.icon).font(.title3)
                                Text(p.rawValue).font(.caption.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(page == p ? Theme.accent : Theme.dim)
                            .background(page == p ? Theme.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, open ? 8 : 0)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial).ignoresSafeArea(edges: .bottom)
        }
        .gesture(DragGesture(minimumDistance: 8).onEnded { v in
            if v.translation.height < -10 { toggle(true) }
            if v.translation.height > 10 { toggle(false) }
        })
        .task(id: touched) { // hides itself while driving
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled && r.phase == .recording && !r.quiet { toggle(false, restart: false) }
        }
    }

    private func toggle(_ value: Bool, restart: Bool = true) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { open = value }
        if restart { touched += 1 }
    }

    private func mark(_ title: String, _ icon: String, _ note: String) -> some View {
        Button { r.mark(note); toggle(false) } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.title2)
                Text(title).font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 66)
            .foregroundStyle(.white)
            .background(Theme.accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: building blocks

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.07)))
    }
}

struct SectionTitle: View {
    var text: String
    var body: some View {
        Text(text.uppercased()).font(.caption.weight(.semibold)).kerning(1.2).foregroundStyle(Theme.dim)
    }
}

struct Header: View {
    var title: String
    var subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 30, weight: .bold, design: .rounded))
            Text(subtitle).font(.subheadline).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PrimaryButton: View {
    var title: String
    var icon: String
    var color: Color = Theme.accent
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.black)
                .background(color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct CopyReportButton: View {
    @EnvironmentObject var r: Recorder
    @AppStorage("profile") private var saved = Data()
    var trip: Trip
    @State private var copied = false
    var body: some View {
        PrimaryButton(title: copied ? "Copiat. Lipește în chat." : "Copiază pentru Claude",
                      icon: copied ? "checkmark" : "doc.on.clipboard", color: copied ? Theme.good : Theme.accent) {
            UIPasteboard.general.string = Report.prompt(trip, car: Profile.load(saved).text, history: r.trips)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { copied = false }
        }
    }
}

struct Tile: View {
    var icon: String
    var label: String
    var value: String
    var unit: String = ""
    var color: Color = .white
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.caption)
                Text(label).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                Text(unit).font(.caption).foregroundStyle(Theme.dim)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.07)))
        .accessibilityElement(children: .combine)
    }
}

struct InsightList: View {
    var insights: [Insight]
    var body: some View {
        Card {
            SectionTitle(text: "Analiză")
            ForEach(insights) { i in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Image(systemName: i.level.icon).foregroundStyle(i.level.color).frame(width: 22)
                        Text(i.title).font(.subheadline.weight(.medium))
                        Spacer(minLength: 8)
                        Text(i.value).font(.subheadline.weight(.semibold)).monospacedDigit().multilineTextAlignment(.trailing)
                    }
                    Text(i.detail).font(.footnote).foregroundStyle(Theme.dim).padding(.leading, 32).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                if i.id != insights.last?.id { Divider().overlay(Color.white.opacity(0.06)) }
            }
        }
    }
}

struct Verdict: View {
    var insights: [Insight]
    var body: some View {
        let issues = insights.filter { $0.level == .warn || $0.level == .bad }
        let level: Level = issues.contains { $0.level == .bad } ? .bad : (issues.isEmpty ? .good : .warn)
        HStack(spacing: 14) {
            Image(systemName: level.icon).font(.title).foregroundStyle(level.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(issues.isEmpty ? "Nimic îngrijorător" : (issues.count == 1 ? "Un lucru de urmărit" : "\(issues.count) lucruri de urmărit"))
                    .font(.headline)
                if !issues.isEmpty {
                    Text(issues.map { $0.title }.joined(separator: ", ")).font(.footnote).foregroundStyle(Theme.dim)
                }
            }
            Spacer()
        }
        .padding(16)
        .background(level.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(level.color.opacity(0.35)))
    }
}

// MARK: engine page

struct EngineView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        if r.phase == .recording, let e = r.engine { LiveView(engine: e) }
        else { HomeView() }
    }
}

struct HomeView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Header(title: r.guest && r.phase != .idle ? (r.guestName.isEmpty ? "Altă mașină" : r.guestName) : "IS250",
                       subtitle: r.guest && r.phase != .idle ? "Diagnoză OBD standard" : "4GR-FSE · AWD")
                Card {
                    VStack(spacing: 12) {
                        ZStack {
                            Circle().trim(from: 0, to: 0.75).stroke(Theme.accent.opacity(0.25), style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(135))
                            Image(systemName: r.phase == .engineOff ? "engine.combustion" : "bolt.horizontal.fill").font(.system(size: 40)).foregroundStyle(Theme.accent)
                        }
                        .frame(width: 118, height: 118).padding(.top, 8)
                        Text(title).font(.title2.weight(.semibold))
                        if r.phase != .idle {
                            VStack(alignment: .leading, spacing: 4) {
                                LinkRow(name: "Adaptor Bluetooth", on: r.adapterOK)
                                LinkRow(name: "Comunicare cu mașina", on: r.vehicleOK)
                                LinkRow(name: "Date de la ECU motor", on: r.ecuOK)
                            }
                        }
                        Text(subtitle).font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
                        if r.phase == .connecting { ProgressView() }
                        ForEach(r.found, id: \.identifier) { p in
                            Button { r.pick(p) } label: { Label(p.name ?? "Adaptor", systemImage: "dot.radiowaves.left.and.right").frame(maxWidth: .infinity, minHeight: 44) }
                                .buttonStyle(.bordered)
                        }
                        if r.phase == .idle {
                            PrimaryButton(title: "Conectează Carista", icon: "bolt.horizontal.fill") { r.connect() }
                            Button("Încearcă demo") { r.demo() }.frame(minHeight: 44)
                        } else {
                            Button("Deconectează", role: .destructive) { r.disconnect() }.frame(minHeight: 44)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                if r.phase == .idle {
                    Button { r.connect(other: true) } label: {
                        Label("Diagnoză pe altă mașină", systemImage: "car.2").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.bordered)
                }
                if let last = r.trips.first { LastTripCard(trip: last) }
            }
            .padding(16)
        }
    }
    private var title: String {
        switch r.phase {
        case .idle: return "Gata de drum"
        case .connecting: return "Mă conectez"
        case .engineOff: return "Motor oprit"
        case .recording: return "Înregistrez"
        }
    }
    private var subtitle: String {
        r.phase == .idle ? "Pune contactul, închide aplicația Carista și conectează adaptorul." : r.status
    }
}

struct LastTripCard: View {
    var trip: Trip
    var body: some View {
        Card {
            SectionTitle(text: "Ultima tură")
            Text(Theme.date(trip.start)).font(.headline)
            TripStats(trip: trip)
            CopyReportButton(trip: trip)
        }
    }
}

struct TripStats: View {
    var trip: Trip
    var body: some View {
        let km = trip.distance
        HStack(spacing: 12) {
            item("Durată", Analysis.f(trip.duration < 60 ? trip.duration : trip.duration / 60, 0), trip.duration < 60 ? "s" : "min")
            item("Distanță", Analysis.f(km, 1), "km")
            item("Consum est.", km > 0.5 && !trip.guest ? Analysis.f(trip.fuelLitres / km * 100, 1) : "-", "L/100")
        }
    }
    private func item(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(Theme.dim)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Tachometer: View {
    var sample: Sample
    var guest = false
    private var cold: Bool { (sample.coolant ?? 99) < 70 }
    var body: some View {
        let limit = cold ? 3500.0 : 6200.0
        let over = sample.rpm > limit
        let gear = guest ? nil : Analysis.gear(rpm: sample.rpm, speed: sample.speed)
        ZStack {
            arc(1).foregroundStyle(Color.white.opacity(0.07))
            arc(min(sample.rpm, 7000) / 7000)
                .foregroundStyle(AngularGradient(colors: over ? [Theme.warn, Theme.bad] : [Theme.accent.opacity(0.5), Theme.accent], center: .center, startAngle: .degrees(0), endAngle: .degrees(270)))
                .shadow(color: (over ? Theme.bad : Theme.accent).opacity(0.5), radius: 10)
            Circle().trim(from: 0.75 * limit / 7000, to: 0.75).stroke(Theme.bad.opacity(0.7), lineWidth: 3).rotationEffect(.degrees(135)).padding(-12)
            VStack(spacing: 0) {
                Text(Analysis.f(sample.speed, 0)).font(.system(size: 76, weight: .bold, design: .rounded)).monospacedDigit()
                Text("km/h").font(.subheadline).foregroundStyle(Theme.dim)
                Text("\(Analysis.f(sample.rpm, 0)) rpm").font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(over ? Theme.bad : .white).padding(.top, 8)
            }
            VStack {
                Spacer()
                Text(gear.map { "treapta \($0)" } ?? (sample.speed < 2 ? "pe loc" : (guest ? "în mers" : "treapta -")))
                    .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Color.white.opacity(0.09), in: Capsule())
            }
        }
        .frame(width: 270, height: 270)
        .padding(12)
        .accessibilityElement(children: .combine)
    }
    private func arc(_ part: Double) -> some View {
        Circle().trim(from: 0, to: 0.75 * part).stroke(style: StrokeStyle(lineWidth: 16, lineCap: .round)).rotationEffect(.degrees(135))
    }
}

struct LiveView: View {
    @EnvironmentObject var r: Recorder
    var engine: Engine
    var body: some View {
        let insights = Analysis.insights(engine.trip)
        let s = r.live
        let cold = (s.coolant ?? 99) < 70
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Circle().fill(engine.trip.demo ? Theme.warn : Theme.bad).frame(width: 8, height: 8)
                    Text("\(r.status) · \(Report.clock(engine.trip.duration).components(separatedBy: ".")[0])").font(.footnote.monospacedDigit()).foregroundStyle(Theme.dim).lineLimit(1)
                    Spacer()
                    Button("Încheie") { r.disconnect() }.font(.footnote.weight(.semibold)).buttonStyle(.bordered)
                }
                if r.looksForeign {
                    Card {
                        Label("Seria de șasiu nu pare a Lexusului tău", systemImage: "car.2").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warn)
                        Button("Treci pe altă mașină") { r.connect(other: true) }.buttonStyle(.bordered)
                    }
                }
                Tachometer(sample: s, guest: r.guest)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    Tile(icon: "thermometer.medium", label: cold ? "Apă (rece)" : "Apă", value: Analysis.f(s.coolant, 0), unit: "°C", color: cold ? .cyan : ((s.coolant ?? 0) > 102 ? Theme.bad : .white))
                    if !r.guest { Tile(icon: "gearshape.2", label: "Ulei cutie", value: Analysis.f(s.atf1, 0), unit: "°C", color: (s.atf1 ?? 0) > 100 ? Theme.warn : .white) }
                    if !r.guest || engine.values[0x0F] != nil { Tile(icon: "wind", label: "Aer admisie", value: Analysis.f(s.iat, 0), unit: "°C") }
                    if !r.guest || engine.values[0x0E] != nil { Tile(icon: "bolt", label: "Avans", value: Analysis.f(s.timing, 1), unit: "°") }
                    if !r.guest || engine.values[0x10] != nil { Tile(icon: "aqi.medium", label: "MAF", value: Analysis.f(s.maf, 1), unit: "g/s") }
                    if r.guest && s.map != nil { Tile(icon: "gauge.medium", label: "Pres. admisie", value: Analysis.f(s.map, 0), unit: "kPa") }
                    if r.guest && s.rail != nil { Tile(icon: "fuelpump", label: "Rampă", value: Analysis.f(s.rail, 0), unit: "MPa") }
                    Tile(icon: "minus.plus.batteryblock", label: "Baterie", value: Analysis.f(s.volts, 1), unit: "V")
                }
                if !r.guest || s.trim1 != nil { TrimCard(sample: s) }
                Verdict(insights: insights)
                if !r.guest || engine.values[0x0E] != nil { TraceCard(samples: engine.recent) }
                InsightList(insights: insights)
                FaultsCard(trip: engine.trip)
                CopyReportButton(trip: engine.trip)
            }
            .padding(16)
        }
    }
}

struct TrimBar: View {
    var label: String
    var value: Double?
    var body: some View {
        let v = value ?? 0
        let color: Color = abs(v) > 15 ? Theme.bad : (abs(v) > 10 ? Theme.warn : Theme.good)
        HStack(spacing: 10) {
            Text(label).font(.footnote).foregroundStyle(Theme.dim).frame(width: 54, alignment: .leading)
            GeometryReader { g in
                let half = g.size.width / 2
                let w = half * min(abs(v), 30) / 30
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(color).frame(width: max(w, 2)).offset(x: v >= 0 ? half : half - w)
                    Rectangle().fill(Color.white.opacity(0.5)).frame(width: 1).offset(x: half)
                }
            }
            .frame(height: 10)
            Text(value == nil ? "-" : String(format: "%+.1f%%", v)).font(.subheadline.monospacedDigit().weight(.semibold)).frame(width: 66, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TrimCard: View {
    var sample: Sample
    var body: some View {
        Card {
            SectionTitle(text: "Corecție amestec")
            TrimBar(label: "Banca 1", value: sample.trim1)
            TrimBar(label: "Banca 2", value: sample.trim2)
            Text("Plus adaugă benzină, minus scoate. Normal: sub 10%.").font(.caption).foregroundStyle(Theme.dim)
        }
    }
}

struct TraceCard: View {
    var samples: [Sample]
    var body: some View {
        Card {
            SectionTitle(text: "Avans aprindere, 15 s")
            Chart {
                ForEach(Array(samples.enumerated()), id: \.offset) { _, s in
                    LineMark(x: .value("secunda", s.t), y: .value("grade", s.timing))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartXAxis(.hidden)
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 100)
        }
    }
}

struct FaultsCard: View {
    @EnvironmentObject var r: Recorder
    var trip: Trip
    var body: some View {
        let all = trip.dtcConfirmed + trip.dtcPending + trip.dtcPermanent
        Card {
            HStack {
                SectionTitle(text: "Erori motor")
                Spacer()
                Button("Scanează acum") { r.requestScan() }.font(.footnote).frame(minHeight: 32)
            }
            Text(!trip.scanned ? "Scanez..." : (all.isEmpty ? "Niciun cod" : all.joined(separator: "  ")))
                .font(.title3.weight(.semibold)).foregroundStyle(all.isEmpty ? Color.white : Theme.warn)
            ForEach(trip.misfires, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.dim) }
        }
    }
}

// MARK: after the engine stops, and history

struct FinishedSheet: View {
    @EnvironmentObject var r: Recorder
    @Environment(\.dismiss) private var dismiss
    var trip: Trip
    @State private var note = ""
    @State private var confirmDelete = false
    @State private var pdf: URL?
    var body: some View {
        var current = trip
        current.note = note
        let insights = Analysis.insights(trip)
        return NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Card { TripStats(trip: trip) }
                    PowerCard(trip: trip)
                    HealthCard(health: Health.of(trip))
                    Card {
                        SectionTitle(text: "Ce ai observat?")
                        TextField("ex: zăngănit când am ridicat piciorul", text: $note, axis: .vertical)
                            .lineLimit(2...5)
                            .padding(12)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    CopyReportButton(trip: current)
                    Verdict(insights: insights)
                    InsightList(insights: insights)
                    TripCharts(trip: trip)
                    Button { pdf = PDFExport.write(current) } label: { Label("Fă PDF", systemImage: "doc.richtext").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                    if let pdf { ShareLink("Salvează sau trimite PDF", item: pdf).frame(minHeight: 44) }
                    ShareLink("Trimite în altă parte", item: Report.text(current)).frame(minHeight: 44)
                    Button("Șterge raportul", role: .destructive) { confirmDelete = true }.frame(minHeight: 44)
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(Theme.date(trip.start))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gata") { dismiss() } } }
            .confirmationDialog("Ștergi raportul?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Șterge", role: .destructive) { r.delete(trip); note = trip.note ?? ""; deleted = true; dismiss() }
            }
        }
        .presentationDragIndicator(.visible)
        .onAppear { note = trip.note ?? "" }
        .onDisappear { if !deleted && note != (trip.note ?? "") { r.update(current) } }
    }
    @State private var deleted = false
}

struct TripsView: View {
    @EnvironmentObject var r: Recorder
    @State private var selected: Trip?
    @State private var confirmAll = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                Header(title: "Rapoarte", subtitle: r.trips.isEmpty ? "Nicio tură încă" : "Trage spre stânga ca să ștergi")
                if !r.trips.isEmpty {
                    Button("Șterge tot", role: .destructive) { confirmAll = true }.font(.footnote.weight(.semibold)).buttonStyle(.bordered)
                }
            }
            .padding(16)
            if r.trips.isEmpty {
                ContentUnavailableView("Nicio tură încă", systemImage: "road.lanes", description: Text("Turele apar aici după prima înregistrare."))
            } else {
                List {
                    ForEach(r.trips) { t in
                        TripRow(trip: t) { r.delete(t) }
                            .onTapGesture { selected = t }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .swipeActions { Button("Șterge", role: .destructive) { r.delete(t) } }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .sheet(item: $selected) { FinishedSheet(trip: $0) }
        .confirmationDialog("Ștergi toate rapoartele?", isPresented: $confirmAll, titleVisibility: .visible) {
            Button("Șterge tot", role: .destructive) { r.deleteAll() }
        }
    }
}

struct TripRow: View {
    var trip: Trip
    var delete: () -> Void
    @State private var confirm = false
    var body: some View {
        Card {
            HStack {
                Text(Theme.date(trip.start)).font(.headline)
                if trip.demo { Text("demo").font(.caption).foregroundStyle(Theme.warn) }
                if let v = trip.vehicle { Text(v).font(.caption).foregroundStyle(Theme.accent).lineLimit(1) }
                Spacer()
                Button { confirm = true } label: { Image(systemName: "trash").foregroundStyle(Theme.bad).frame(width: 44, height: 32) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Șterge raportul")
            }
            TripStats(trip: trip)
        }
        .contentShape(Rectangle())
        .confirmationDialog("Ștergi raportul?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Șterge", role: .destructive, action: delete)
        }
    }
}

// MARK: errors

struct ErrorsView: View {
    @EnvironmentObject var r: Recorder
    @State private var confirm = false
    var body: some View {
        let canScan = (r.phase == .recording || r.phase == .engineOff) && r.moduleProgress == nil
        let canClear = r.phase == .engineOff && !r.codes.isEmpty && !r.servicing && !r.scanning && r.moduleProgress == nil
        ScrollView {
            VStack(spacing: 12) {
                Header(title: "Erori", subtitle: r.scannedAt.map { "Scanat la \($0.formatted(date: .omitted, time: .shortened))" } ?? "Încă nescanat")
                if r.phase == .idle {
                    PrimaryButton(title: "Conectează Carista", icon: "bolt.horizontal.fill") { r.connect() }
                } else {
                    PrimaryButton(title: r.scanning ? "Scanez..." : "Scanează erorile", icon: "magnifyingglass") { r.scanErrors() }
                        .disabled(!canScan || r.scanning).opacity(canScan && !r.scanning ? 1 : 0.4)
                    if !canScan { Text(r.status).font(.footnote).foregroundStyle(Theme.dim) }
                }
                if r.scannedAt != nil && r.codes.isEmpty {
                    Card {
                        Label("Niciun cod în calculatorul motorului", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good).font(.headline)
                    }
                }
                ForEach(r.codes) { CodeCard(found: $0) }
                if !r.codes.isEmpty {
                    PrimaryButton(title: r.servicing ? "Lucrez..." : "Șterge toate codurile", icon: "trash", color: Theme.warn) { confirm = true }
                        .disabled(!canClear).opacity(canClear ? 1 : 0.35)
                    Text(r.phase == .engineOff
                         ? "Se șterg toate deodată, standardul OBD nu permite pe rând. Codurile permanente dispar singure după reparație. Se resetează și monitoarele de ITP."
                         : "Pentru ștergere: oprește motorul și lasă contactul pus. Codurile se șterg toate deodată.")
                        .font(.footnote).foregroundStyle(Theme.dim)
                }
                if let m = r.serviceMessage { Card { Text(m).font(.footnote.monospacedDigit()) } }
                if r.guest && r.phase != .idle { ModulesSection() }
                Text(r.guest ? "Butonul de ștergere acționează doar pe codurile de motor și transmisie. Din celelalte module doar se citește." : "Se citește calculatorul de motor și transmisie. ABS, airbag, navigație și caroserie (coduri B și C) nu sunt scanate.")
                    .font(.caption).foregroundStyle(Theme.dim)
            }
            .padding(16)
        }
        .confirmationDialog("Ștergi \(r.codes.map { $0.code }.joined(separator: ", "))?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Șterge toate", role: .destructive) { r.clearCodes() }
        }
    }
}

struct CodeCard: View {
    var found: FoundCode
    var body: some View {
        let d = DTC.info(found.code)
        let color: Color = d.severity.map { $0 >= 7 ? Theme.bad : ($0 >= 4 ? Theme.warn : Theme.accent) } ?? Theme.dim
        Card {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(found.code).font(.system(size: 26, weight: .bold, design: .rounded))
                    Text(found.status).font(.caption).foregroundStyle(Theme.dim)
                }
                Spacer()
                VStack(spacing: 0) {
                    Text(d.severity.map { "\($0)/10" } ?? "?").font(.title3.weight(.bold))
                    Text(d.severityLabel).font(.caption2)
                }
                .foregroundStyle(color)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text(d.title).font(.subheadline.weight(.semibold))
            Text(d.advice).font(.footnote).foregroundStyle(Theme.dim)
        }
    }
}

struct ModulesSection: View {
    @EnvironmentObject var r: Recorder
    @State private var copied = false
    var body: some View {
        VStack(spacing: 12) {
            SectionTitle(text: "Celelalte module (experimental)").frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            if let p = r.moduleProgress {
                Card {
                    ProgressView(value: p)
                    Text("Caut module. Lasă contactul pus și motorul oprit.").font(.footnote).foregroundStyle(Theme.dim)
                }
            } else {
                PrimaryButton(title: "Caută module", icon: "cpu") { r.findModules() }
                    .disabled(r.phase != .engineOff).opacity(r.phase == .engineOff ? 1 : 0.4)
                if r.phase != .engineOff { Text("Merge doar cu contactul pus și motorul oprit.").font(.footnote).foregroundStyle(Theme.dim) }
            }
            if r.modulesAt != nil {
                if r.modules.isEmpty {
                    Card { Text("Niciun modul nu a răspuns. Nu înseamnă că mașina nu are erori: multe folosesc un protocol pe care adaptorul nu îl poate citi așa.").font(.footnote) }
                }
                ForEach(r.modules) { m in
                    Card {
                        HStack {
                            Text(m.name).font(.headline)
                            Spacer()
                            Text(m.address).font(.caption.monospaced()).foregroundStyle(Theme.dim)
                        }
                        if let codes = m.codes {
                            if codes.isEmpty { Text("Niciun cod activ").font(.footnote).foregroundStyle(Theme.good) }
                            ForEach(codes, id: \.self) { c in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(c).font(.title3.weight(.semibold).monospaced()).foregroundStyle(Theme.warn)
                                    Text(DTC.info(String(c.prefix(5))).title).font(.caption).foregroundStyle(Theme.dim)
                                }
                            }
                        } else {
                            Text("A răspuns, dar nu a dat lista de coduri").font(.footnote).foregroundStyle(Theme.dim)
                        }
                    }
                }
                Button(copied ? "Copiat. Lipește în chat." : "Copiază pentru Claude") {
                    UIPasteboard.general.string = Modules.prompt(r.modules, car: r.guestName, vin: r.guestVin, engineCodes: r.codes.map { "\($0.code) (\($0.status))" })
                    copied = true
                }
                .frame(minHeight: 44).buttonStyle(.bordered)
            }
        }
    }
}

struct GuestCarView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Header(title: "Altă mașină", subtitle: "Lexusul tău rămâne neschimbat")
                Card {
                    SectionTitle(text: "Cum o cheamă")
                    TextField("ex: Golf 5+ 2007, tata", text: Binding(get: { r.guestName }, set: { r.rename($0) })).autocorrectionDisabled()
                    Text("Ținut minte după seria de șasiu.").font(.caption).foregroundStyle(Theme.dim)
                }
                Card {
                    SectionTitle(text: "Ce am detectat")
                    Text("Serie șasiu: \(r.guestVin.isEmpty ? "nu a fost trimisă" : r.guestVin)").font(.footnote)
                    Text("Marcă: \(CarProfile.make(vin: r.guestVin) ?? "necunoscută")").font(.footnote)
                    Text("Combustibil: \(r.engine?.trip.diesel.map { $0 ? "diesel" : "benzină sau altul" } ?? "nedeclarat")").font(.footnote)
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: the car

enum Profile {
    static func load(_ d: Data) -> CarProfile { (try? JSONDecoder().decode(CarProfile.self, from: d)) ?? CarProfile() }
}

struct CarForm: View {
    @EnvironmentObject var r: Recorder
    @Binding var car: CarProfile
    var body: some View {
        Card {
            SectionTitle(text: "Mașina mea")
            if !r.vin.isEmpty {
                Label("Serie șasiu din OBD: \(r.vin)", systemImage: "checkmark.seal").font(.footnote).foregroundStyle(Theme.good)
            } else {
                Text("Seria de șasiu și marca se citesc singure la prima conectare.").font(.caption).foregroundStyle(Theme.dim)
            }
            field("Marca", "Lexus", $car.make)
            field("Model", "IS 250", $car.model)
            field("An", "2008", $car.year)
            field("Motor", "4GR-FSE 2.5 V6", $car.engine)
            field("Tracțiune", "AWD", $car.drive)
            field("Kilometri", "170000", $car.km)
            field("Modificări", "admisie, evacuare, soft...", $car.mods)
        }
        .onAppear(perform: fill)
        .onChange(of: r.vin) { fill() }
    }
    private func fill() { if car.make.isEmpty, let m = CarProfile.make(vin: r.vin) { car.make = m } }
    private func field(_ label: String, _ hint: String, _ text: Binding<String>) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.subheadline).foregroundStyle(Theme.dim).frame(width: 92, alignment: .leading)
            TextField(hint, text: text, axis: .vertical).autocorrectionDisabled()
        }
        .padding(.vertical, 6)
    }
}

struct SetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("profile") private var saved = Data()
    @State private var car = CarProfile()
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Header(title: "Ce mașină ai?", subtitle: "Intră în raportul pentru diagnoză")
                CarForm(car: $car)
                PrimaryButton(title: "Salvează", icon: "checkmark") {
                    saved = (try? JSONEncoder().encode(car)) ?? Data()
                    dismiss()
                }
                .disabled(car.isEmpty).opacity(car.isEmpty ? 0.4 : 1)
                Button("Mai târziu") { dismiss() }.frame(minHeight: 44)
                Text("Turația pe trepte și calculele de motor sunt reglate pentru IS 250 (4GR-FSE).").font(.caption).foregroundStyle(Theme.dim)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background.ignoresSafeArea())
    }
}

struct CarView: View {
    @AppStorage("profile") private var saved = Data()
    @State private var car = CarProfile()
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Header(title: "Mașina", subtitle: "Se salvează automat")
                CarForm(car: $car)
                Card {
                    SectionTitle(text: "Codări confort")
                    Text("Geamuri din cheie, trapă și altele nu sunt aici: cer comenzi de scriere în calculatorul de caroserie pe care nu le pot verifica. Se fac cu Techstream.")
                        .font(.footnote).foregroundStyle(Theme.dim)
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { car = Profile.load(saved) }
        .onChange(of: car) { saved = (try? JSONEncoder().encode(car)) ?? Data() }
    }
}

struct LinkRow: View {
    var name: String
    var on: Bool
    var body: some View {
        Label(name, systemImage: on ? "checkmark.circle.fill" : "circle.dotted")
            .font(.footnote).foregroundStyle(on ? Theme.good : Theme.dim)
    }
}

struct HealthCard: View {
    var health: Health
    var body: some View {
        let score = health.score
        let color: Color = score.map { $0 >= 85 ? Theme.good : ($0 >= 65 ? Theme.warn : Theme.bad) } ?? Theme.dim
        Card {
            SectionTitle(text: "Scor sănătate motor")
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 9)
                    Circle().trim(from: 0, to: Double(score ?? 0) / 100).stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(score.map(String.init) ?? "-").font(.system(size: 30, weight: .bold, design: .rounded))
                }
                .frame(width: 88, height: 88)
                Text(score == nil ? "Date insuficiente: trebuie scanare și cel puțin un minut de mers la cald." : "Din ce s-a măsurat în această tură. Nu e o inspecție mecanică.")
                    .font(.footnote).foregroundStyle(Theme.dim)
            }
            ForEach(health.parts) { p in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.subheadline)
                        Text(p.reason).font(.caption).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    Text(p.penalty.map { $0 == 0 ? "ok" : "-\($0)" } ?? "?").font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(p.penalty.map { $0 == 0 ? Theme.good : Theme.warn } ?? Theme.dim)
                }
            }
        }
    }
}

struct PowerCard: View {
    var trip: Trip
    @State private var all = false
    var body: some View {
        let pulls = trip.pulls ?? []
        let shifts = (trip.shifts ?? []).filter { $0.throttle >= 40 }
        Card {
            SectionTitle(text: "Putere și cuplu (estimat)")
            if let s = Power.summary(trip) {
                HStack {
                    value("Maxim", s.maxHP, "CP", trip.guest ? nil : Power.stockHP)
                    value("Cuplu maxim", pulls.compactMap { $0.nm }.max(), "Nm", trip.guest ? nil : Power.stockNm)
                    value("Medie în mers", s.avgHP, "CP", nil)
                }
            } else {
                Text(trip.diesel == true ? "La diesel nu se poate estima din debitul de aer." : "Date insuficiente.").font(.footnote).foregroundStyle(Theme.dim)
            }
            if pulls.isEmpty {
                Text("Nicio accelerație serioasă în tura asta.").font(.footnote).foregroundStyle(Theme.dim)
            }
            ForEach(Array((all ? pulls : Array(pulls.suffix(5))).enumerated()), id: \.offset) { _, p in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(Analysis.f(p.fromSpeed, 0)) → \(Analysis.f(p.toSpeed, 0)) km/h").font(.subheadline.weight(.semibold))
                        Text("\(Report.clock(p.t)) · \(Analysis.f(p.seconds)) s · până la \(Analysis.f(p.maxRPM, 0)) rpm").font(.caption).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                    if p.hp != nil {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text("\(Analysis.f(p.hp, 0)) CP").font(.subheadline.weight(.semibold))
                            Text("\(Analysis.f(p.nm, 0)) Nm").font(.caption).foregroundStyle(Theme.dim)
                        }
                        .monospacedDigit()
                    }
                }
            }
            if !shifts.isEmpty {
                Divider().overlay(Color.white.opacity(0.08))
                SectionTitle(text: "Schimbări de treaptă în accelerație")
                ForEach(all ? shifts : Array(shifts.suffix(6))) { s in
                    HStack {
                        Text(s.from != nil && s.to != nil && !trip.guest ? "\(s.from!) → \(s.to!)" : "în sus").font(.subheadline.weight(.semibold)).frame(width: 52, alignment: .leading)
                        Text("\(Analysis.f(s.fromRPM, 0)) → \(Analysis.f(s.toRPM, 0)) rpm · ~\(Analysis.f(s.seconds)) s").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                        Spacer()
                        if !trip.guest {
                            Text(s.verdict).font(.caption.weight(.semibold)).foregroundStyle(s.verdict == "bine" ? Theme.good : (s.verdict == "relaxată" ? Theme.dim : Theme.warn))
                        }
                    }
                }
            }
            if pulls.count > 5 || shifts.count > 6 {
                Button(all ? "Mai puține" : "Arată tot") { all.toggle() }.font(.footnote).frame(minHeight: 32)
            }
            Text("Calculat din aerul aspirat, nu măsurat pe stand. Bun ca să compari turele între ele.").font(.caption).foregroundStyle(Theme.dim)
        }
    }
    private func value(_ label: String, _ v: Double?, _ unit: String, _ stock: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(Analysis.f(v, 0)).font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                Text(unit).font(.caption).foregroundStyle(Theme.dim)
            }
            if let stock, let v { Text("\(Analysis.f(v / stock * 100, 0))% din stoc").font(.caption2).foregroundStyle(Theme.dim) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TripCharts: View {
    var trip: Trip
    var body: some View {
        let step = max(1, trip.samples.count / 300)
        let s = stride(from: 0, to: trip.samples.count, by: step).map { trip.samples[$0] }
        chart("Viteză, km/h", s) { $0.speed }
        chart("Turație, rpm", s) { $0.rpm }
        chart("Temperatură apă, °C", s) { $0.coolant }
        chart("Corecție amestec banca 1, %", s) { $0.trim1 }
    }
    private func chart(_ title: String, _ s: [Sample], _ value: @escaping (Sample) -> Double?) -> some View {
        Card {
            SectionTitle(text: title)
            Chart {
                ForEach(Array(s.enumerated()), id: \.offset) { _, x in
                    if let v = value(x) { LineMark(x: .value("min", x.t / 60), y: .value(title, v)).foregroundStyle(Theme.accent) }
                }
            }
            .frame(height: 110)
        }
    }
}

enum PDFExport {
    static func write(_ trip: Trip) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 842, height: 595) // A4 lat, ca tabelele sa incapa
        let lines = Report.text(trip).components(separatedBy: "\n")
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 7.5, weight: .regular), .paragraphStyle: style]
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y = page.height
            for line in lines {
                if y > page.height - 40 { ctx.beginPage(); y = 30 }
                (line as NSString).draw(in: CGRect(x: 30, y: y, width: page.width - 60, height: 10), withAttributes: attributes)
                y += 10
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("raport \(Report.day(trip.start).replacingOccurrences(of: ":", with: "-")).pdf")
        do { try data.write(to: url); return url } catch { return nil }
    }
}

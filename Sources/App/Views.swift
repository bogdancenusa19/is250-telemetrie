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
    static let accent = Color(red: 0.24, green: 0.55, blue: 1.0)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let good = Color(red: 0.25, green: 0.80, blue: 0.55)
    static let warn = Color(red: 1.0, green: 0.69, blue: 0.13)
    static let bad = Color(red: 1.0, green: 0.30, blue: 0.26)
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
        case .bad: return "xmark.octagon.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var r: Recorder
    @State private var tab = 0
    var body: some View {
        TabView(selection: $tab) {
            EngineView().tabItem { Label("Motor", systemImage: "gauge.with.needle") }.tag(0)
            TripsView().tabItem { Label("Rapoarte", systemImage: "doc.text") }.tag(1)
        }
        .sheet(item: $r.finished) { FinishedSheet(trip: $0) }
        .task { await screenshotMode() }
    }

    /// Used only by the build server: launch with "-shot live|finished|reports".
    private func screenshotMode() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-shot"), i + 1 < args.count else { return }
        r.quiet = true
        let mode = args[i + 1]
        if mode == "home" { return }
        r.demo()
        try? await Task.sleep(nanoseconds: 20_000_000_000)
        if mode == "finished" { r.disconnect() }
        if mode == "reports" { r.disconnect(); r.finished = nil; tab = 1 }
    }
}

// MARK: building blocks

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct PrimaryButton: View {
    var title: String
    var icon: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .buttonBorderShape(.roundedRectangle(radius: 16))
    }
}

struct CopyReportButton: View {
    var trip: Trip
    @State private var copied = false
    var body: some View {
        PrimaryButton(title: copied ? "Copiat. Lipește-l în chat." : "Generează raport și copiază",
                      icon: copied ? "checkmark" : "doc.on.clipboard") {
            UIPasteboard.general.string = Report.text(trip)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { copied = false }
        }
    }
}

struct Stat: View {
    var label: String
    var value: String
    var unit: String = ""
    var color: Color = .primary
    var size: CGFloat = 30
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: size, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                Text(unit).font(.footnote).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct InsightCard: View {
    var insight: Insight
    var body: some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: insight.level.icon).foregroundStyle(insight.level.color)
                Text(insight.title).font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                Text(insight.value).font(.subheadline.weight(.semibold)).monospacedDigit().multilineTextAlignment(.trailing)
            }
            Text(insight.detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
                    Text(issues.map { $0.title }.joined(separator: ", ")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding(16)
        .background(level.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: engine tab

struct EngineView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        NavigationStack {
            Group {
                if r.phase == .recording, let e = r.engine { LiveView(engine: e) }
                else { HomeView() }
            }
            .background(Color.black)
            .navigationTitle("4GR-FSE")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if r.phase == .recording {
                    ToolbarItem(placement: .topBarTrailing) { Button("Încheie") { r.disconnect() } }
                }
            }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 12) {
                    Image(systemName: r.phase == .engineOff ? "engine.combustion" : "gauge.with.needle")
                        .font(.system(size: 64)).foregroundStyle(Theme.accent).padding(.top, 32)
                    Text(title).font(.title2.weight(.semibold))
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if r.phase == .connecting { ProgressView().padding(.top, 4) }
                }
                .padding(.bottom, 8)
                ForEach(r.found, id: \.identifier) { p in
                    Button { r.pick(p) } label: {
                        Card { Label(p.name ?? "Adaptor", systemImage: "dot.radiowaves.left.and.right") }
                    }
                    .buttonStyle(.plain)
                }
                if r.phase == .idle {
                    PrimaryButton(title: "Conectează Carista", icon: "bolt.horizontal.fill") { r.connect() }
                    Button("Încearcă demo") { r.demo() }.frame(minHeight: 44)
                } else {
                    Button("Oprește", role: .destructive) { r.disconnect() }.frame(minHeight: 44)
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
            Text("Ultima tură").font(.footnote).foregroundStyle(.secondary)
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
            Stat(label: "Durată", value: Analysis.f(trip.duration < 60 ? trip.duration : trip.duration / 60, 0), unit: trip.duration < 60 ? "s" : "min", size: 24)
            Stat(label: "Distanță", value: Analysis.f(km, 1), unit: "km", size: 24)
            Stat(label: "Consum", value: km > 0.5 ? Analysis.f(trip.fuelLitres / km * 100, 1) : "-", unit: "L/100", size: 24)
        }
    }
}

struct LiveView: View {
    @EnvironmentObject var r: Recorder
    var engine: Engine
    var body: some View {
        let insights = Analysis.insights(engine.trip)
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Circle().fill(engine.trip.demo ? Theme.warn : Theme.bad).frame(width: 8, height: 8)
                    Text(r.status).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Text(Report.clock(engine.trip.duration).components(separatedBy: ".")[0]).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                }
                GaugeCard(sample: r.live)
                Verdict(insights: insights)
                TrimCard(sample: r.live)
                TraceCard(samples: engine.recent)
                ForEach(insights) { InsightCard(insight: $0) }
                FaultsCard(trip: engine.trip)
                CopyReportButton(trip: engine.trip).padding(.top, 4)
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) { MarkBar() }
    }
}

struct GaugeCard: View {
    var sample: Sample
    private var cold: Bool { (sample.coolant ?? 99) < 70 }
    var body: some View {
        Card {
            HStack(alignment: .lastTextBaseline) {
                Stat(label: "Turație", value: Analysis.f(sample.rpm, 0), unit: "rpm", color: cold && sample.rpm > 3500 ? Theme.bad : .primary, size: 56)
                Stat(label: "Viteză", value: Analysis.f(sample.speed, 0), unit: "km/h", size: 40).frame(width: 130)
            }
            ProgressView(value: min(sample.rpm, 6800), total: 6800)
                .tint(cold && sample.rpm > 3500 ? Theme.bad : Theme.accent)
            HStack(spacing: 12) {
                Stat(label: cold ? "Apă, motor rece" : "Apă", value: Analysis.f(sample.coolant, 0), unit: "°C", color: cold ? .cyan : .primary, size: 24)
                Stat(label: "Aer admisie", value: Analysis.f(sample.iat, 0), unit: "°C", size: 24)
                Stat(label: "Avans", value: Analysis.f(sample.timing, 1), unit: "°", size: 24)
            }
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
            Text(label).font(.footnote).foregroundStyle(.secondary).frame(width: 54, alignment: .leading)
            GeometryReader { g in
                let half = g.size.width / 2
                let w = half * min(abs(v), 20) / 20
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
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
            Text("Corecție amestec acum").font(.subheadline.weight(.medium))
            TrimBar(label: "Banca 1", value: sample.trim1)
            TrimBar(label: "Banca 2", value: sample.trim2)
            Text("Plus înseamnă că adaugă benzină, minus că scoate.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TraceCard: View {
    var samples: [Sample]
    var body: some View {
        Card {
            Text("Avans aprindere, ultimele 15 s").font(.subheadline.weight(.medium))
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
            .frame(height: 110)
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
                Text("Erori motor").font(.subheadline.weight(.medium))
                Spacer()
                Button("Scanează acum") { r.requestScan() }.font(.footnote).frame(minHeight: 32)
            }
            Text(!trip.scanned ? "Scanez..." : (all.isEmpty ? "Niciun cod" : all.joined(separator: "  ")))
                .font(.title3.weight(.semibold)).foregroundStyle(all.isEmpty ? Color.primary : Theme.warn)
            ForEach(trip.misfires, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
        }
    }
}

struct MarkBar: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        VStack(spacing: 8) {
            Text(r.lastMark.map { "Marcat: \($0)" } ?? "Apasă când se întâmplă")
                .font(.footnote).foregroundStyle(r.lastMark == nil ? Color.secondary : Theme.good)
                .lineLimit(1)
            HStack(spacing: 10) {
                button("Zăngănit", "waveform", "zanganit")
                button("Benzină", "fuelpump.fill", "miros de benzina")
                button("Altceva", "flag.fill", "altceva (zgomot sau comportament ciudat)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }
    private func button(_ title: String, _ icon: String, _ note: String) -> some View {
        Button { r.mark(note) } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.footnote.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 14))
    }
}

// MARK: after the engine stops, and history

struct FinishedSheet: View {
    @Environment(\.dismiss) private var dismiss
    var trip: Trip
    var body: some View {
        let insights = Analysis.insights(trip)
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    Card { TripStats(trip: trip) }
                    Verdict(insights: insights)
                    ForEach(insights) { InsightCard(insight: $0) }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    CopyReportButton(trip: trip)
                    ShareLink("Trimite în altă parte", item: Report.text(trip)).font(.subheadline).frame(minHeight: 36)
                }
                .padding(16)
                .background(.ultraThinMaterial)
            }
            .navigationTitle("Tură încheiată")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gata") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
    }
}

struct TripsView: View {
    @EnvironmentObject var r: Recorder
    @State private var selected: Trip?
    var body: some View {
        NavigationStack {
            Group {
                if r.trips.isEmpty {
                    ContentUnavailableView("Nicio tură încă", systemImage: "road.lanes", description: Text("Turele apar aici după prima înregistrare."))
                } else {
                    List {
                        ForEach(r.trips) { t in
                            Button { selected = t } label: { TripRow(trip: t) }
                                .buttonStyle(.plain)
                                .swipeActions { Button("Șterge", role: .destructive) { r.delete(t) } }
                        }
                    }
                }
            }
            .navigationTitle("Rapoarte")
            .sheet(item: $selected) { FinishedSheet(trip: $0) }
        }
    }
}

struct TripRow: View {
    var trip: Trip
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Theme.date(trip.start)).font(.headline)
                if trip.demo { Text("demo").font(.caption).foregroundStyle(Theme.warn) }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.secondary)
            }
            TripStats(trip: trip)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

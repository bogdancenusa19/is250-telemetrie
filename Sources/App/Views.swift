import SwiftUI
import Charts

@main
struct IS250App: App {
    @StateObject private var recorder = Recorder()
    var body: some Scene {
        WindowGroup {
            TabView {
                EngineView().tabItem { Label("Motor", systemImage: "engine.combustion") }
                TripsView().tabItem { Label("Rapoarte", systemImage: "doc.text") }
            }
            .environmentObject(recorder)
            .preferredColorScheme(.dark)
        }
    }
}

extension Level {
    var color: Color {
        switch self {
        case .good: return .green
        case .info: return .blue
        case .warn: return .orange
        case .bad: return .red
        }
    }
}

struct Big: View {
    var label: String
    var value: String
    var color: Color = .primary
    var body: some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct InsightRow: View {
    var insight: Insight
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(insight.level.color).frame(width: 10, height: 10).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(insight.title).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Text(insight.value).font(.headline).monospacedDigit()
                }
                Text(insight.detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct EngineView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(r.status).foregroundStyle(.secondary)
                    if r.active {
                        Button("Opreste", role: .destructive) { r.disconnect() }
                    } else {
                        Button("Conecteaza Carista") { r.connect() }.font(.headline)
                        Button("Incearca demo") { r.demo() }
                    }
                    ForEach(r.found, id: \.identifier) { p in
                        Button(p.name ?? "adaptor") { r.pick(p) }
                    }
                }
                if let e = r.engine {
                    Section {
                        HStack {
                            Big(label: "rpm", value: Analysis.f(r.live.rpm, 0), color: (r.live.coolant ?? 99) < 70 && r.live.rpm > 3500 ? .red : .primary)
                            Big(label: "km/h", value: Analysis.f(r.live.speed, 0))
                            Big(label: "apa °C", value: Analysis.f(r.live.coolant, 0), color: (r.live.coolant ?? 99) < 70 ? .cyan : .primary)
                        }
                        HStack {
                            Big(label: "trim B1 %", value: Analysis.f(r.live.trim1))
                            Big(label: "trim B2 %", value: Analysis.f(r.live.trim2))
                            Big(label: "avans °", value: Analysis.f(r.live.timing))
                        }
                    }
                    Section("Apasa cand se intampla") {
                        HStack {
                            MarkButton(title: "Zanganit", note: "zanganit")
                            MarkButton(title: "Benzina", note: "miros de benzina")
                            MarkButton(title: "Altceva", note: "altceva (zgomot sau comportament ciudat)")
                        }
                    }
                    Section("Ultimele 15 secunde") {
                        Chart {
                            ForEach(Array(e.recent.enumerated()), id: \.offset) { _, s in
                                LineMark(x: .value("t", s.t), y: .value("avans", s.timing), series: .value("serie", "Avans °"))
                                    .foregroundStyle(by: .value("serie", "Avans °"))
                                LineMark(x: .value("t", s.t), y: .value("rpm", s.rpm / 100), series: .value("serie", "RPM / 100"))
                                    .foregroundStyle(by: .value("serie", "RPM / 100"))
                            }
                        }
                        .chartXScale(domain: .automatic(includesZero: false))
                        .chartXAxis(.hidden)
                        .frame(height: 140)
                    }
                    Section("Ce vede motorul") {
                        ForEach(Analysis.insights(e.trip)) { InsightRow(insight: $0) }
                    }
                    Section("Erori") {
                        if e.trip.scanned {
                            let all = e.trip.dtcConfirmed + e.trip.dtcPending + e.trip.dtcPermanent
                            Text(all.isEmpty ? "Niciun cod de motor" : all.joined(separator: "  "))
                            ForEach(e.trip.misfires, id: \.self) { Text($0).font(.footnote) }
                        }
                        Button("Scaneaza din nou la urmatoarea tura") { r.connect() }
                            .disabled(e.trip.demo)
                    }
                    Section { ReportButtons(trip: e.trip) }
                }
            }
            .navigationTitle("4GR-FSE")
        }
    }
}

struct MarkButton: View {
    @EnvironmentObject var r: Recorder
    var title: String
    var note: String
    var body: some View {
        Button(title) { r.mark(note) }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

struct ReportButtons: View {
    var trip: Trip
    @State private var copied = false
    var body: some View {
        Button(copied ? "Copiat. Lipeste-l in chat." : "Genereaza raport si copiaza") {
            UIPasteboard.general.string = Report.text(trip)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { copied = false }
        }
        .font(.headline)
    }
}

struct TripsView: View {
    @EnvironmentObject var r: Recorder
    var body: some View {
        NavigationStack {
            List {
                if r.trips.isEmpty { Text("Turele apar aici dupa prima inregistrare.").foregroundStyle(.secondary) }
                ForEach(r.trips) { t in
                    NavigationLink {
                        TripDetail(trip: t)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(t.start.formatted(date: .abbreviated, time: .shortened) + (t.demo ? " (demo)" : ""))
                            Text("\(Analysis.f(t.duration / 60, 0)) min, \(Analysis.f(t.distance, 1)) km, \(t.events.count) evenimente")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions { Button("Sterge", role: .destructive) { r.delete(t) } }
                }
            }
            .navigationTitle("Rapoarte")
        }
    }
}

struct TripDetail: View {
    var trip: Trip
    var body: some View {
        List {
            Section {
                ReportButtons(trip: trip)
                ShareLink("Trimite raportul", item: Report.text(trip))
            }
            Section("Concluzii") { ForEach(Analysis.insights(trip)) { InsightRow(insight: $0) } }
        }
        .navigationTitle("Tura")
    }
}

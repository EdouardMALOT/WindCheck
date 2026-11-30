import SwiftUI
import WindCore

enum Selection: Hashable {
    case all
    case lesson
    case sessions
    case day(Date)
}

extension Selection {
    private static let key = "sidebarTab"
    /// Last fixed tab shown; a day is not kept since it will have passed.
    static var saved: Selection {
        switch UserDefaults.standard.string(forKey: key) {
        case "lesson": .lesson
        case "sessions": .sessions
        default: .all
        }
    }
    func save() {
        let name: String? = switch self {
        case .all: "all"
        case .lesson: "lesson"
        case .sessions: "sessions"
        case .day: nil
        }
        if let name { UserDefaults.standard.set(name, forKey: Self.key) }
    }
}

struct MainWindow: View {
    @EnvironmentObject var model: AppModel
    @State private var selection: Selection? = CommandLine.arguments.contains("--tab-sessions") ? .sessions : Selection.saved


    var body: some View {
        // Plain sidebar + detail: NavigationSplitView laid its sidebar out taller
        // than the window here, leaving it blank.
        HStack(spacing: 0) {
            List(selection: $selection) {
                Label("Mes sessions", systemImage: "figure.sailing").tag(Selection.sessions)
                Label("Tous les créneaux", systemImage: "list.bullet").tag(Selection.all)
                Label("Cours collectif", systemImage: "person.3").tag(Selection.lesson)
                Section("Jours") {
                    ForEach(model.days) { d in
                        HStack {
                            Circle().fill(d.best.color).frame(width: 9, height: 9)
                            Text(Format.dayTitle(d.day))
                        }
                        .foregroundStyle(model.isPast(d.day) ? .secondary : .primary)
                        .opacity(model.isPast(d.day) ? 0.7 : 1)
                        .tag(Selection.day(d.day))
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of: selection) { _, new in new?.save() }
            .frame(width: 220)
            Divider()
            VStack(spacing: 0) {
                switch selection ?? .all {
                case .all: SlotListView()
                case .lesson: LessonView()
                case .sessions: SessionsView()
                case let .day(d): DayDetailView(day: d)
                }
                Divider()
                ModelCheckLine().padding(.horizontal, 10).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
                Disclaimer().padding(10).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toolbar {
                ToolbarItem { UpdateStatus() }
                ToolbarItem {
                    Button { Task { await model.refresh() } } label: {
                        Label("Actualiser", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.isLoading)
                }
            }
        }
        .navigationTitle(model.config.spot.name)
    }
}

/// All slots of the week, one section per day.
struct SlotListView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let days = model.days.filter { !model.isPast($0.day) && !model.slots(on: $0.day).isEmpty }
        if days.isEmpty {
            ContentUnavailableView("Aucun créneau", systemImage: "wind",
                                   description: Text("Aucune heure ne remplit les règles sur les 7 jours."))
        } else {
            List {
                ForEach(days) { d in
                    Section(Format.dayTitle(d.day)) {
                        ForEach(model.slots(on: d.day)) { SlotRow(slot: $0) }
                    }
                }
            }
        }
    }
}

struct SlotRow: View {
    var slot: Slot

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 3).fill(slot.category.color).frame(width: 6)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("\(Format.hour.string(from: slot.start))–\(Format.hour.string(from: slot.end))")
                        .font(.headline.monospacedDigit())
                    Label(slot.category.label, systemImage: slot.category.symbol)
                        .foregroundStyle(slot.category.color)
                    LimitBadge(level: slot.limitLevel)
                }
                HStack(spacing: 14) {
                    Text("Vent \(Format.knots(slot.maxWind)) nds · rafales \(Format.knots(slot.maxGust))")
                    if let sail = slot.sail {
                        Label(sail, systemImage: "sailboat.fill").fontWeight(.semibold).foregroundStyle(slot.category.color)
                            .help("Taille de voile conseillée")
                    }
                    DirectionLabel(degrees: slot.direction, sector: slot.sector.tag)
                    Text("Vagues \(Format.wave(slot.maxWave))")
                }
                .font(.callout.monospacedDigit())
                if let board = slot.board { Text(board).font(.callout) }
                ForEach(slot.warnings, id: \.self) { w in
                    Label(w, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

import AppKit
import SwiftUI
import WindCore

/// Dev aid: `--capture-main <file.png>` opens the real main window and captures it.
struct CaptureMainWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content.onAppear {
            let args = CommandLine.arguments
            guard let i = args.firstIndex(of: "--capture-main"), i + 1 < args.count else { return }
            let out = URL(fileURLWithPath: args[i + 1])
            openWindow(id: "main")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                for w in NSApp.windows where w.title.contains("Almanarre") || w.identifier?.rawValue.contains("main") == true {
                    guard let v = w.contentView?.superview ?? w.contentView,
                          let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: out)
                    print("captured", w.title, w.frame)
                }
                exit(0)
            }
        }
    }
}

/// Dev aid: `WindCheck --snapshot <dir>` renders the panel and each day view to PNG
/// from the cached forecast, prints the slots, then exits.
@MainActor
enum Snapshot {
    static func runIfRequested(model: AppModel) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let j = args.firstIndex(of: "--session-demo"), j + 1 < args.count {
            Task { @MainActor in
                await sessionDemo(gpx: URL(fileURLWithPath: args[j + 1]), model: model, dir: dir)
                exit(0)
            }
            return
        }
        if args.contains("--window") {
            Task { @MainActor in
                await renderWindow(MainWindow().environmentObject(model), size: CGSize(width: 1100, height: 700),
                                   to: dir.appendingPathComponent("window.png"))
                exit(0)
            }
            return
        }
        Task { @MainActor in
            await model.refresh()
            write(model: model, to: dir)
        }
    }

    private static func write(model: AppModel, to dir: URL) {

        for e in model.evaluations where e.category != .ashore || !e.reasons.isEmpty {
            print(Format.stamp.string(from: e.sample.time), e.sample.wind ?? -1, e.sample.gust ?? -1,
                  e.sample.direction ?? -1, e.sample.wave ?? -1, e.category.label, e.reasons.joined())
        }
        for s in model.slots { print("SLOT", Format.slotTime(s), s.category.label) }
        if let a = model.lessonAdvice {
            print("LESSON verdict:", a.verdict)
            for o in [a.booked] + a.alternatives {
                print("LESSON", Format.lessonTime(o), o.rating.label, o.reason, o.minWind ?? -1, o.maxWind ?? -1, o.maxGust ?? -1, o.lowConfidence)
            }
        }
        if let c = model.modelCheck { print("CHECK bias", c.meanBias, "hours", c.hours, "last", c.lastObservation) }
        print("OBS", model.observations.count, model.observationError ?? "")
        print("AIRPORT", model.airport.count, model.airport.last.map { "\($0)" } ?? "")

        render(MenuBarPanel().environmentObject(model), to: dir.appendingPathComponent("panel.png"))
        try? Data(SessionAIExport.text(model.sessions, config: model.config, profile: defaultRiderProfile,
                                       calorieFactor: model.calorieFactor).utf8)
            .write(to: dir.appendingPathComponent("export-ia.txt"))
        render(ProgressionContent(sessions: model.sessions).frame(width: 700),
               to: dir.appendingPathComponent("progression.png"))
        render(SlotListView().environmentObject(model).frame(width: 700, height: 500),
               to: dir.appendingPathComponent("list.png"))
        for d in model.days {
            render(DayDetailContent(day: d.day).environmentObject(model).frame(width: 900),
                   to: dir.appendingPathComponent("day-\(Format.shortDay.string(from: d.day)).png"))
        }
        exit(0)
    }

    /// Imports a GPX into a temporary store (never the user's), prints it and renders the detail.
    private static func sessionDemo(gpx: URL, model: AppModel, dir: URL) async {
        let store = SessionStore(directory: dir)
        guard var s = try? store.makeSession(from: gpx, planingSpeed: model.config.planingSpeedKnots) else {
            print("no session"); return
        }
        s.weather = await SessionWeatherService().fetch(for: s.stats, config: model.config)
        s.sailSize = 6.2; s.feeling = 4; s.notes = "Premiers bords au harnais"
        print("STATS", s.stats)
        print("WEATHER", s.weather as Any)
        render(SessionDetailContent(session: .constant(s), refreshing: .constant(false))
                .environmentObject(model).frame(width: 760), to: dir.appendingPathComponent("session.png"))
        try? SessionCSV.export([s]).write(to: dir.appendingPathComponent("sessions.csv"))
    }

    /// Real AppKit rendering of a whole window (List, Table, Form), unlike ImageRenderer.
    static func renderWindow(_ view: some View, size: CGSize, to url: URL) async {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderFront(nil)
        try? await Task.sleep(for: .seconds(2))
        guard let v = window.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }

    private static func render(_ view: some View, to url: URL) {
        let r = ImageRenderer(content: view.background(Color.white).environment(\.colorScheme, .light))
        r.scale = 1
        guard let image = r.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
    }
}

import SwiftUI
import WebKit
import WindCore

/// Keeps one web view per webcam alive, so reopening the preview does not reload the player.
@MainActor
final class WebcamStore {
    static let shared = WebcamStore()
    private var views: [String: WKWebView] = [:]

    func view(for url: String) -> WKWebView {
        if let v = views[url] { return v }
        let v = Self.makeView(url)
        views[url] = v
        return v
    }

    func reload(_ url: String) { if let v = views[url] { Self.load(url, in: v) } }

    static func makeView(_ url: String) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        let v = WKWebView(frame: .zero, configuration: config)
        load(url, in: v)
        return v
    }

    /// A YouTube link is played through its embed player inside a local page: loaded directly,
    /// the embed fails with error 153 because it gets no referrer.
    static func load(_ url: String, in view: WKWebView) {
        if let id = youTubeID(url) {
            let html = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width">
            <style>html,body{margin:0;height:100%;background:#000}iframe{border:0;width:100%;height:100%}</style></head>
            <body><iframe src="https://www.youtube.com/embed/\(id)?autoplay=1&mute=1&playsinline=1&rel=0"
            allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
            referrerpolicy="strict-origin-when-cross-origin" allowfullscreen></iframe></body></html>
            """
            view.loadHTMLString(html, baseURL: URL(string: "https://local.almanarre.wind"))
        } else if let u = URL(string: url) {
            view.load(URLRequest(url: u))
        }
    }

    /// Video id of a youtube.com/watch?v=, youtu.be/ or youtube.com/live/ link.
    static func youTubeID(_ url: String) -> String? {
        guard let c = URLComponents(string: url), let host = c.host?.lowercased() else { return nil }
        if host.hasSuffix("youtu.be") { return c.path.split(separator: "/").first.map(String.init) }
        guard host.hasSuffix("youtube.com") else { return nil }
        if let v = c.queryItems?.first(where: { $0.name == "v" })?.value { return v }
        let parts = c.path.split(separator: "/")
        if parts.count >= 2, ["live", "embed"].contains(parts[0]) { return String(parts[1]) }
        return nil
    }
}

/// Official embeddable player of the webcam provider.
struct WebcamPlayer: NSViewRepresentable {
    var url: String
    /// The window gets its own web view; the popover reuses the cached one.
    var shared = true

    func makeNSView(context: Context) -> WKWebView {
        shared ? WebcamStore.shared.view(for: url) : WebcamStore.makeView(url)
    }

    func updateNSView(_ view: WKWebView, context: Context) {}
}

/// Camera icon: hovering shows the live webcam, which stays open while the mouse is over it.
struct WebcamButton: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var overIcon = false
    @State private var overPreview = false
    @State private var shown = false
    @State private var pinned = false

    var body: some View {
        Image(systemName: shown ? "video.fill" : "video")
            .foregroundStyle(shown ? Color.accentColor : .secondary)
            .contentShape(Rectangle())
            .help("Webcam en direct (survol ; clic pour la garder ouverte)")
            .onHover { overIcon = $0; update() }
            .onTapGesture { pinned.toggle(); update() }
            .popover(isPresented: $shown, arrowEdge: .bottom) {
                WebcamPreview(pinned: $pinned) {
                    openWindow(id: "webcam")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .environmentObject(model)
                .onHover { overPreview = $0; update() }
            }
            .disabled(model.config.webcams.isEmpty)
    }

    private func update() {
        if overIcon || overPreview || pinned {
            shown = true
        } else {
            // Short grace period to move the mouse from the icon to the preview.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                if !(overIcon || overPreview || pinned) { shown = false }
            }
        }
    }
}

struct WebcamPreview: View {
    @EnvironmentObject var model: AppModel
    @Binding var pinned: Bool
    var openLarge: () -> Void
    @AppStorage("webcamIndex") private var index = 0

    var body: some View {
        let cams = model.config.webcams
        let i = min(index, max(cams.count - 1, 0))
        VStack(spacing: 6) {
            HStack {
                if cams.count > 1 {
                    Picker("", selection: $index) {
                        ForEach(cams.indices, id: \.self) { Text(cams[$0].name).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                } else if let c = cams.first {
                    Text(c.name).font(.headline)
                }
                Spacer()
                Button { pinned.toggle() } label: { Image(systemName: pinned ? "pin.fill" : "pin") }
                    .help(pinned ? "Ne plus garder ouvert" : "Garder ouvert")
                Button { WebcamStore.shared.reload(cams[i].url) } label: { Image(systemName: "arrow.clockwise") }
                    .help("Recharger")
                Button(action: openLarge) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .help("Ouvrir en grand")
            }
            .buttonStyle(.borderless)
            if !cams.isEmpty {
                WebcamPlayer(url: cams[i].url)
                    .id(cams[i].url)
                    .frame(width: 560, height: 330)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            if let host = cams.isEmpty ? nil : URL(string: cams[i].url)?.host {
                Text("Source : \(host.replacingOccurrences(of: "www.", with: ""))").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(10)
    }
}

/// Resizable window with the selected webcam.
struct WebcamWindow: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("webcamIndex") private var index = 0

    var body: some View {
        let cams = model.config.webcams
        if cams.isEmpty {
            ContentUnavailableView("Aucune webcam", systemImage: "video.slash")
        } else {
            let i = min(index, cams.count - 1)
            VStack(spacing: 0) {
                if cams.count > 1 {
                    Picker("", selection: $index) {
                        ForEach(cams.indices, id: \.self) { Text(cams[$0].name).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().padding(8)
                }
                WebcamPlayer(url: cams[i].url, shared: false).id(cams[i].url)
            }
        }
    }
}

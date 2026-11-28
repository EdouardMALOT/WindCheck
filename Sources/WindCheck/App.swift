import AppKit
import SwiftUI
import WindCore

@main
struct WindCheckApp: App {
    @StateObject private var model: AppModel

    init() {
        let model = AppModel()
        Snapshot.runIfRequested(model: model)
        _model = StateObject(wrappedValue: model)
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel()
                .environmentObject(model)
        } label: {
            Image(nsImage: MenuBarIcon.image(for: model.best48h))
                .modifier(CaptureMainWindow())
        }
        .menuBarExtraStyle(.window)

        Window("WindCheck", id: "main") {
            MainWindow()
                .environmentObject(model)
                .frame(minWidth: 900, minHeight: 600)
        }
        // Without it the sidebar column is laid out taller than the window and shows nothing.
        .defaultSize(width: 1150, height: 760)

        Window("Webcam", id: "webcam") {
            WebcamWindow()
                .environmentObject(model)
                .frame(minWidth: 480, minHeight: 300)
        }
        .defaultSize(width: 960, height: 580)

        Settings {
            SettingsView(model: model)
        }
    }
}

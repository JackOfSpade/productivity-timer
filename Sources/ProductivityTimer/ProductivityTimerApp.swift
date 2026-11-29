import SwiftUI
import AppKit
import TimerCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`) rather than a bundle.
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct ProductivityTimerApp: App {
    static let mainWindowID = "main"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Productivity Timer", id: Self.mainWindowID) {
            ContentView(model: model)
        }
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            MenuLabel(model: model)
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuLabel: View {
    let model: AppModel

    var body: some View {
        let rate = model.state.active.rate
        let arrow = rate < 0 ? "▼" : (rate > 0 ? "▲" : "■")
        BalanceText(model: model, prefix: "\(arrow) ")
    }
}

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ForEach(model.state.allActivities) { activity in
            Button {
                model.select(id: activity.id)
            } label: {
                let title = activity.kind == .countdown ? "Free time countdown" : activity.name
                if activity.id == model.state.activeID {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }
        }
        Divider()
        Button("Open Window") {
            openWindow(id: ProductivityTimerApp.mainWindowID)
            NSApp.activate()
        }
        Button("Quit") {
            NSApp.terminate(nil)
        }
    }
}

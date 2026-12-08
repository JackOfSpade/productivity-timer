import SwiftUI
import AppKit
import TimerCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched as a bare executable (`swift run`) rather than a bundle.
        NSApp.setActivationPolicy(.regular)
        let log = AppLogger.shared
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "dev"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let pid = ProcessInfo.processInfo.processIdentifier
        let path = log.file?.url.path ?? "none"
        log.info(
            "app launched: version=\(version) os=\(os) pid=\(pid) log=\(path)",
            category: "app")
        MiniPanelController.shared.start(model: .shared)
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.shared.info("app terminating", category: "app")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct ProductivityTimerApp: App {
    static let mainWindowID = "main"
    static let mainWindowTitle = "Productivity Timer"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window(Self.mainWindowTitle, id: Self.mainWindowID) {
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
    private let miniPanel = MiniPanelController.shared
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
        Toggle(
            "Show Mini Panel",
            isOn: Binding(get: { miniPanel.isVisible }, set: { miniPanel.setVisible($0) }))
        Toggle(
            "Mini Panel Click-Through",
            isOn: Binding(
                get: { miniPanel.clickThrough }, set: { miniPanel.setClickThrough($0) }))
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

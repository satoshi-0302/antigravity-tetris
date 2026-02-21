import SwiftUI
import UserNotifications

@main
struct MacTetrisApp: App {
    @AppStorage("autoPauseWhenInactive") private var autoPauseWhenInactive = true
    @AppStorage("controlScheme") private var controlScheme = ControlScheme.wasd.rawValue

    init() {
        // Request notification permission at launch
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    var body: some Scene {
        WindowGroup("Antigravity-Tetris") {
            TetrisView()
        }
        .commands {
            CommandGroup(replacing: .appInfo) { }
            CommandGroup(replacing: .newItem) { }
            CommandGroup(replacing: .pasteboard) { }
            CommandGroup(replacing: .undoRedo) { }
            CommandGroup(replacing: .windowSize) { }
            CommandGroup(replacing: .windowList) { }
            CommandGroup(replacing: .help) { }

            CommandMenu("Settings") {
                Picker("Controls", selection: $controlScheme) {
                    Text(ControlScheme.wasd.menuLabel).tag(ControlScheme.wasd.rawValue)
                    Text(ControlScheme.arrows.menuLabel).tag(ControlScheme.arrows.rawValue)
                }

                Divider()

                Button("Dock Left")  { post(.tetrisDockLeft) }
                Button("Dock Right") { post(.tetrisDockRight) }

                Divider()

                Toggle("Auto Pause When Inactive", isOn: $autoPauseWhenInactive)
                
                Divider()
                
                Button("Open Scores CSV") {
                    let url = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Documents/antigravity-tetris-scores.csv")
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private func post(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }
}

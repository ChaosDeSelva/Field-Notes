import SwiftUI
import AppKit

@main
struct FieldnotesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var workspace = Workspace()

    var body: some Scene {
        Window("Fieldnotes", id: "workspace") {
            ContentView().environmentObject(workspace)
                .onAppear { delegate.connect(workspace) }
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Paste a Note…") { workspace.showPaste = true }
                    .keyboardShortcut("n")
                Button("Import Files…") { workspace.chooseFiles() }
                    .keyboardShortcut("o")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { workspace.showSettings = true }
                    .keyboardShortcut(",")
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var workspace: Workspace?
    private var incoming: [URL] = []
    func connect(_ workspace: Workspace) {
        self.workspace = workspace
        if !incoming.isEmpty { workspace.importFiles(incoming); incoming.removeAll() }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        if let workspace { workspace.importFiles(urls) } else { incoming += urls }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

import SwiftUI

@main
struct TranscriptApp: App {
    init() {
        #if os(macOS)
        // Start with an empty window ready for a drop, not a file browser.
        UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false])
        #else
        // Settings from a restored backup or an earlier version can name a model this phone can't run.
        UserDefaults.standard.set(Preferences.model.rawValue, forKey: Preferences.modelKey)
        #endif
    }

    var body: some Scene {
        #if os(iOS)
        WindowGroup { PhoneHome() }
            .commands { TranscriptCommands() }
        #else
        DocumentGroup { document in
            TranscriptWindow(document: document)
        } makeDocument: { configuration, _ in
            TranscriptDocument(configuration: configuration)
        }
        .defaultSize(width: 980, height: 640)
        .commands { TranscriptCommands() }

        Settings { SettingsView() }
        #endif
    }
}

import SwiftUI

@main
struct TranscriptApp: App {
    init() {
        #if os(macOS)
        // Start with an empty window ready for a drop, not a file browser.
        UserDefaults.standard.register(defaults: ["NSShowAppCentricOpenPanelInsteadOfUntitledFile": false])
        #endif
    }

    var body: some Scene {
        DocumentGroup { document in
            TranscriptWindow(document: document)
        } makeDocument: { configuration, _ in
            TranscriptDocument(configuration: configuration)
        }
        #if os(macOS)
        .defaultSize(width: 980, height: 640)
        #endif
        .commands { TranscriptCommands() }

        #if os(macOS)
        Settings { SettingsView() }
        #else
        PhoneLaunchScene()
        #endif
    }
}

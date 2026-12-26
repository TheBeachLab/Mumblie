import AppIntents
import SwiftUI

@main
struct MumblieApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var radio = Radio.shared

    var body: some Scene {
        WindowGroup {
            RadioView(radio: radio)
                .preferredColorScheme(.dark)
                .onChange(of: phase, initial: true) { _, value in radio.sceneChanged(value) }
        }
    }
}

struct TalkIntent: AppIntent {
    static var title: LocalizedStringResource = "Alternar transmisión"
    static var description = IntentDescription("Enciende la radio si está apagada. Con la radio conectada, inicia o detiene la transmisión.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @MainActor
    func perform() async throws -> some IntentResult {
        Radio.shared.toggleShortcut()
        return .result()
    }
}

struct MumblieShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkIntent(), phrases: [
            "Alternar transmisión en \(.applicationName)",
            "Hablar con \(.applicationName)"
        ], shortTitle: "Alternar transmisión", systemImageName: "waveform")
    }
    static var shortcutTileColor: ShortcutTileColor { .orange }
}

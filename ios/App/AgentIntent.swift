import Foundation
import AppIntents

struct AgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Edge Agent"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Command", requestValueDialog: "What can I do for you?")
    var command: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let response = try await AgentRuntime.shared.run(command) { message in
            try await self.$command.requestConfirmation(for: self.command, dialog: "\(message)")
        }
        return .result(value: response, dialog: "\(response)")
    }
}

struct AgentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AgentIntent(), phrases: [
            "Ask \(.applicationName)",
            "Talk to \(.applicationName)"
        ], shortTitle: "Run Edge Agent", systemImageName: "waveform")
    }
}

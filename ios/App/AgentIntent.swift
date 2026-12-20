import Foundation
import AppIntents
import OSLog

// Only fixed stage names belong in this category. Never log inputs, outputs or errors.
private let intentLog = Logger(subsystem: "org.embeddedintelligencelab.edgeagent", category: "Siri")

private enum SiriFailure: Error, CustomLocalizedStringResourceConvertible {
    case emptyCommand
    case confirmation
    case rejected(String)
    case runtime

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .emptyCommand: return "No command received. Please say a command."
        case .confirmation: return "Siri could not confirm the action. Nothing was saved."
        case .rejected(let message): return "\(message)"
        case .runtime: return "Edge Agent could not finish the command. Check the app diagnostics."
        }
    }
}

struct AgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Edge Agent"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Command", requestValueDialog: "What can I do for you?")
    var command: String

    static var parameterSummary: some ParameterSummary {
        Summary("Run Edge Agent with \(\.$command)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        // iOS resolves required parameters and authentication before entering perform().
        intentLog.notice("command.entered")
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            intentLog.error("parameter.empty")
            throw SiriFailure.emptyCommand
        }
        do {
            try Task.checkCancellation()
            intentLog.notice("runtime.started")
            let response = try await AgentRuntime.shared.run(command) { message in
                intentLog.notice("confirmation.requested")
                do {
                    return try await self.$command.requestConfirmation(for: self.command, dialog: "\(message)")
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw SiriFailure.confirmation
                }
            }
            intentLog.notice("command.returning")
            return .result(value: response, dialog: "\(response)")
        } catch is CancellationError {
            intentLog.notice("command.cancelled")
            throw CancellationError()
        } catch let failure as SiriFailure {
            intentLog.error("confirmation.failed")
            throw failure
        } catch let error as AgentError {
            // AgentError contains user-facing policy and tool messages only.
            intentLog.error("runtime.rejected")
            throw SiriFailure.rejected(error.localizedDescription)
        } catch {
            intentLog.error("runtime.failed")
            throw SiriFailure.runtime
        }
    }
}

struct TestEdgeAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Test Edge Agent"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    func perform() async throws -> some IntentResult & ProvidesDialog {
        intentLog.notice("diagnostic.returning")
        return .result(dialog: "Edge Agent is responding.")
    }
}

struct AgentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AgentIntent(), phrases: [
            "Ask \(.applicationName)",
            "Talk to \(.applicationName)"
        ], shortTitle: "Run Edge Agent", systemImageName: "waveform")
        AppShortcut(intent: TestEdgeAgentIntent(), phrases: [
            "Test \(.applicationName)"
        ], shortTitle: "Test Edge Agent", systemImageName: "checkmark.circle")
    }
}

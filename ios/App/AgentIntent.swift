import Foundation
import AppIntents
import OSLog

// Only fixed stage names belong in this category. Never log inputs, outputs or errors.
private let intentLog = Logger(subsystem: "org.embeddedintelligencelab.edgeagent", category: "Siri")

private enum SiriFailure: Error, CustomLocalizedStringResourceConvertible {
    case echoUnavailable
    case emptyCommand
    case confirmation
    case rejected(String)
    case runtime

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .echoUnavailable: return "Enable one echo in Diagnostics and use a short synthetic phrase."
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
        let log = DiagnosticLog.shared
        log.record(.intent, .started)
        intentLog.notice("command.entered")
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            log.record(.input, .empty)
            intentLog.error("parameter.empty")
            throw SiriFailure.emptyCommand
        }
        do {
            try Task.checkCancellation()
            intentLog.notice("runtime.started")
            let result = try await AgentRuntime.shared.run(command) { message in
                log.record(.confirmation, .started)
                intentLog.notice("confirmation.requested")
                do {
                    let accepted = try await self.$command.requestConfirmation(for: self.command, dialog: "\(message)")
                    log.record(.confirmation, accepted ? .ok : .declined)
                    return accepted
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw SiriFailure.confirmation
                }
            }
            let response = result.text
            log.record(.intent, .ok)
            intentLog.notice("command.returning")
            return .result(value: response, dialog: "\(response)")
        } catch is CancellationError {
            log.record(.intent, .cancelled)
            intentLog.notice("command.cancelled")
            throw CancellationError()
        } catch let failure as SiriFailure {
            log.record(.confirmation, .confirmationFailed)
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
        await DiagnosticLog.shared.record(.intent, .ok)
        intentLog.notice("diagnostic.returning")
        return .result(dialog: "Edge Agent is responding.")
    }
}

struct EchoEdgeAgentIntent: AppIntent {
    static var title: LocalizedStringResource = "Echo Edge Agent"
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Synthetic input", requestValueDialog: "Say a synthetic test phrase without personal information.")
    var sample: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let report = DiagnosticLog.shared.echo(sample) else { throw SiriFailure.echoUnavailable }
        return .result(value: report, dialog: "\(report)")
    }
}

struct AgentShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AgentIntent(), phrases: [
            "Ask \(.applicationName)",
            "Talk to \(.applicationName)"
        ], shortTitle: "Run Edge Agent", systemImageName: "waveform")
        AppShortcut(intent: EchoEdgeAgentIntent(), phrases: [
            "Echo \(.applicationName)"
        ], shortTitle: "Echo Edge Agent", systemImageName: "text.bubble")
        AppShortcut(intent: TestEdgeAgentIntent(), phrases: [
            "Test \(.applicationName)"
        ], shortTitle: "Test Edge Agent", systemImageName: "checkmark.circle")
    }
}

import Foundation
import Observation

struct AgentRunResult {
    let text: String
    let tool: String
    let seconds: Double
}

// One transient interaction per view. No history or state restoration.
@MainActor @Observable
final class CommandSession {
    var command = "" {
        didSet {
            result = nil
            failure = nil
        }
    }
    private(set) var result: AgentRunResult?
    private(set) var failure: String?
    private(set) var confirmation: String?
    private var decision: CheckedContinuation<Bool, Never>?
    private var task: Task<Void, Never>?
    private let log: DiagnosticLog

    init(log: DiagnosticLog) { self.log = log }

    var running: Bool { task != nil }
    var canRun: Bool { !running && !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func start(authenticate: @escaping @MainActor () async -> Bool,
               execute: @escaping @MainActor (String) async throws -> AgentRunResult) {
        guard canRun else { return }
        let input = command
        result = nil
        failure = nil
        log.record(.app, .started)
        task = Task {
            defer { task = nil }
            do {
                try Task.checkCancellation()
                let authenticated = await authenticate()
                try Task.checkCancellation()
                guard authenticated else {
                    log.record(.app, .authenticationFailed)
                    failure = Language.preferred.say("Device authentication required.", "Geräteauthentifizierung erforderlich.")
                    return
                }
                let response = try await execute(input)
                try Task.checkCancellation()
                result = response
                log.record(.app, .ok)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    log.record(.app, .cancelled)
                } else {
                    failure = (error as? AgentError)?.errorDescription ?? Language.preferred.say(
                        "Command failed. Check the diagnostic console.", "Befehl fehlgeschlagen. Prüfe die Diagnosekonsole.")
                }
            }
        }
    }

    func confirm(_ message: String) async -> Bool {
        guard running, !Task.isCancelled, decision == nil else { return false }
        log.record(.confirmation, .started)
        return await withCheckedContinuation { pending in
            decision = pending
            confirmation = message
        }
    }

    func resolve(_ approved: Bool) {
        guard let pending = decision else { return }
        decision = nil
        confirmation = nil
        log.record(.confirmation, approved ? .ok : .declined)
        pending.resume(returning: approved)
    }

    func clear() {
        task?.cancel()
        resolve(false)
        command = ""
        result = nil
        failure = nil
    }
}

import SwiftUI
import LocalAuthentication

struct CommandPanel: View {
    @ObservedObject var agent: AgentRuntime
    @Bindable var session: CommandSession
    @State private var authentication: LAContext?
    @Environment(\.scenePhase) private var phase
    @FocusState private var editing: Bool

    var body: some View {
        Section("Command") {
            TextField("Type or dictate a command", text: $session.command, axis: .vertical)
                .lineLimit(1...4)
                .focused($editing)
                .disabled(session.running)
            HStack {
                Button("Run Agent") {
                    editing = false
                    session.start(authenticate: authenticate) { input in
                        try await agent.run(input, source: .app) { message in
                            await session.confirm(message)
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!session.canRun || agent.busy || phase != .active)
                if session.running { ProgressView() }
                Spacer()
                Button("Clear") {
                    editing = false
                    session.clear()
                }
                .buttonStyle(.borderless)
                .disabled(session.running)
            }
            if let message = session.confirmation {
                Text(verbatim: message).font(.headline)
                HStack {
                    Button("Cancel", role: .cancel) { session.resolve(false) }
                    Spacer()
                    Button("Save Reminder") { session.resolve(true) }
                        .disabled(phase != .active)
                }
                .buttonStyle(.bordered)
            }
            if let failure = session.failure {
                Text(verbatim: failure).foregroundStyle(.red)
            }
            if let result = session.result {
                Text("Response").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: result.text)
                LabeledContent("Selected tool", value: result.tool)
                LabeledContent("Execution time", value: String(format: "%.3f s", result.seconds))
            }
        }
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .onChange(of: phase) { _, value in
            if value == .background { authentication?.invalidate() }
        }
    }

    private func authenticate() async -> Bool {
        let context = LAContext()
        authentication = context
        defer { authentication = nil }
        let reason = String(localized: "Authenticate to run this command.")
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }
}

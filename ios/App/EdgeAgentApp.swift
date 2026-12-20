import SwiftUI
import EventKit
import UniformTypeIdentifiers

@main
struct EdgeAgentApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @ObservedObject private var agent = AgentRuntime.shared
    @Environment(\.scenePhase) private var phase
    @State private var commandSession = CommandSession(log: .shared)
    @State private var choosing = false
    @State private var calendarAllowed = false
    @State private var authorized = false

    var body: some View {
        NavigationStack {
            Form {
                CommandPanel(agent: agent, session: commandSession)
                Section("Siri") {
                    Text("Say “Hey Siri, ask Edge Agent”, then give a command.")
                    Text("Try “What time is it?” or “Remind me to buy milk”.")
                        .foregroundStyle(.secondary)
                }
                Section("Calendar") {
                    if calendarAllowed {
                        Label("Access granted", systemImage: "checkmark.circle")
                    } else {
                        Button("Allow Calendar access") {
                            Task {
                                await agent.configure(.calendar)
                                refreshAccess()
                            }
                        }
                    }
                    Text("Edge Agent only reads appointments.").font(.footnote)
                }
                .disabled(agent.busy)
                Section("Reminders") {
                    if authorized {
                        Label("Access granted", systemImage: "checkmark.circle")
                    } else {
                        Button("Allow Reminders access") {
                            Task {
                                await agent.configure(.reminders)
                                refreshAccess()
                            }
                        }
                    }
                    Text("Saves only after confirmation, without a date or alert.")
                        .font(.footnote)
                }
                .disabled(agent.busy)
                Section("Local questions") {
                    if let file = agent.file {
                        Text(verbatim: file.lastPathComponent)
                    } else {
                        Text("Import Qwen2.5-0.5B-Instruct to answer questions.")
                    }
                    Button("Import GGUF") { choosing = true }
                    Picker("Mode", selection: $agent.mode) {
                        Text("CPU only").tag(ExecutionMode.cpu)
                        Text("Request GPU offload").tag(ExecutionMode.gpu)
                    }.disabled(agent.loaded)
                    if agent.loaded {
                        Button("Unload model") { Task { await agent.configure(.unload) } }
                    } else {
                        Button("Load model") { Task { await agent.configure(.load) } }
                            .disabled(agent.file == nil)
                    }
                    Text("Questions load the model automatically. GPU use is unverified.")
                        .font(.footnote)
                }
                .disabled(agent.busy)
                Section("Diagnostics") {
                    NavigationLink("Diagnostic Console") { DiagnosticConsole() }
                    if agent.busy { ProgressView() }
                    if let failure = agent.failure { Text(verbatim: failure).foregroundStyle(.red) }
                    if let speed = agent.lastSpeed {
                        LabeledContent("Tokens per second", value: String(format: "%.2f", speed))
                    }
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                }
            }
            .navigationTitle("EILab Edge Agent")
            .task { await agent.refreshDiagnostics() }
            .onChange(of: phase, initial: true) { _, state in
                if state == .background { commandSession.clear() }
                refreshAccess()
            }
            .onDisappear { commandSession.clear() }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data]) { selection in
                switch selection {
                case .success(let url): Task { await agent.configure(.replace(url)) }
                case .failure(let error): agent.failure = error.localizedDescription
                }
            }
        }
    }

    private func refreshAccess() {
        calendarAllowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        authorized = EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }
}

import SwiftUI
import UniformTypeIdentifiers

@main
struct EdgeAgentApp: App {
    @StateObject private var session = AgentSession()

    var body: some Scene {
        WindowGroup {
            ContentView(session: session)
        }
    }
}

@MainActor
final class AgentSession: ObservableObject {
    @Published private(set) var file: URL?
    @Published private(set) var loaded = false
    @Published private(set) var activity: String?
    @Published private(set) var result: Generation?
    @Published var mode = ExecutionMode.cpu
    @Published var prompt = ""
    @Published var failure: String?

    private let runtime = LlamaRuntime()

    init() {
        perform("Checking local model") {
            self.file = try await Task.detached { try ModelStore.current() }.value
        }
    }

    private func perform(_ label: String, operation: @escaping @MainActor () async throws -> Void) {
        guard activity == nil else { return }
        activity = label
        failure = nil
        result = nil
        Task {
            defer { activity = nil }
            do { try await operation() }
            catch { failure = "\(label) failed. \(error.localizedDescription)" }
        }
    }

    func importModel(_ source: URL) {
        perform("Importing GGUF") {
            let copy = try await Task.detached(priority: .userInitiated) {
                try ModelStore.importModel(from: source)
            }.value
            self.file = copy
        }
    }

    func toggleLoad() {
        guard let file else { return }
        perform(loaded ? "Unloading model" : "Loading model") {
            if self.loaded {
                await self.runtime.unload()
                self.loaded = false
            } else {
                try await self.runtime.load(file, mode: self.mode)
                self.loaded = true
            }
        }
    }

    func generate() {
        perform("Generating") {
            self.result = try await self.runtime.generate(self.prompt)
        }
    }
}

struct ContentView: View {
    @ObservedObject var session: AgentSession
    @State private var choosingFile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(session.file?.lastPathComponent ?? "No model imported")
                    Button("Import GGUF") { choosingFile = true }
                        .disabled(session.loaded)
                    Picker("Mode", selection: $session.mode) {
                        ForEach(ExecutionMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .disabled(session.loaded)
                    LabeledContent("Status", value: session.loaded ? "Loaded" : "Not loaded")
                    Button(session.loaded ? "Unload model" : "Load model") { session.toggleLoad() }
                        .disabled(session.file == nil)
                } header: {
                    Text("Qwen2.5-0.5B-Instruct")
                } footer: {
                    Text("Unload to change models or modes. GPU offload is requested when selected. Actual GPU use is unverified.")
                }

                if let activity = session.activity {
                    HStack {
                        ProgressView()
                        Text(activity)
                    }
                }
                if let failure = session.failure {
                    Text(failure).foregroundStyle(.red)
                }

                Section("Prompt") {
                    TextField("Ask a question", text: $session.prompt, axis: .vertical)
                        .lineLimit(3...8)
                    Button("Generate") { session.generate() }
                        .disabled(!session.loaded || session.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let result = session.result {
                    Section("Response") {
                        Text(verbatim: result.text.isEmpty ? "No text generated." : result.text)
                            .textSelection(.enabled)
                        LabeledContent("Inference time", value: String(format: "%.2f s", result.seconds))
                        LabeledContent("Generated tokens", value: String(result.tokens))
                        LabeledContent("Tokens per second", value: String(format: "%.2f", result.tokensPerSecond))
                    }
                }
                Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0")")
                    .foregroundStyle(.secondary)
            }
            .disabled(session.activity != nil)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("EILab Edge Agent")
            .fileImporter(isPresented: $choosingFile,
                          allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data]) { selection in
                switch selection {
                case .success(let url): session.importModel(url)
                case .failure(let error): session.failure = error.localizedDescription
                }
            }
        }
    }
}

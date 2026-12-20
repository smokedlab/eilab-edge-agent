import SwiftUI

@main
struct EdgeAgentApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {

    @State private var engineStatus = "Not initialized"
    @State private var gpuStatus = "Unknown"

    var body: some View {

        VStack(spacing: 20) {

            Text("EILab Edge Agent")
                .font(.largeTitle)
                .bold()

            Text("Version 0.2.0")

            Text("Engine: \(engineStatus)")

            Text("GPU offload: \(gpuStatus)")

            Button("Initialize Engine") {

                let supported = LlamaRuntime.gpuOffloadSupported

                engineStatus = "Initialized"
                gpuStatus = supported ? "Supported" : "Unavailable"

            }
            .buttonStyle(.borderedProminent)

            Text("Execution mode: Local")

        }
        .padding()
    }
}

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
    var body: some View {
        VStack(spacing: 20) {
            Text("EILab Edge Agent")
                .font(.largeTitle)
                .bold()

            Text("Application running")
                .foregroundStyle(.green)

            Text("Inference engine: Not initialized")

            Text("Execution mode: Local")
        }
        .padding()
    }
}
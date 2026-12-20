import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DiagnosticConsole: View {
    private let log = DiagnosticLog.shared
    @State private var copied = false

    var body: some View {
        List {
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    Toggle("Enable one echo", isOn: Binding(
                        get: { log.armed(at: timeline.date) },
                        set: { log.arm($0) }
                    ))
                }
            } footer: {
                Text("For synthetic input only. Run Echo Edge Agent within five minutes. Siri and Shortcuts receive the exact text and Unicode codes. The console never stores them.")
            }
            Section {
                HStack {
                    Button(copied ? LocalizedStringKey("Copied") : LocalizedStringKey("Copy Logs")) {
                        UIPasteboard.general.setItems(
                            [[UTType.utf8PlainText.identifier: log.export]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)]
                        )
                        copied = true
                    }
                    .disabled(log.entries.isEmpty)
                    Spacer()
                    Button("Clear Logs", role: .destructive) {
                        log.clear()
                        copied = false
                    }
                }
                .buttonStyle(.borderless)
                if log.storageFailed {
                    Text("Local storage failed. Changes may not survive restart.").foregroundStyle(.red)
                }
            } footer: {
                Text("Last 120 entries, newest first. Times are UTC. Clipboard expires after five minutes.")
            }
            if log.entries.isEmpty {
                Text("No diagnostic entries")
            }
            ForEach(Array(log.entries.reversed().enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.time.ISO8601Format(.init(includingFractionalSeconds: true)))
                        .foregroundStyle(.secondary)
                    Text(verbatim: "\(entry.stage.rawValue)  \(entry.code.rawValue)")
                        .foregroundStyle([DiagnosticCode.started, .normalized, .ok].contains(entry.code)
                                         ? Color.primary : Color.orange)
                }
                .font(.system(.caption, design: .monospaced))
            }
        }
        .onChange(of: log.entries.last?.time) { copied = false }
        .navigationTitle("Diagnostic Console")
        .navigationBarTitleDisplayMode(.inline)
    }
}

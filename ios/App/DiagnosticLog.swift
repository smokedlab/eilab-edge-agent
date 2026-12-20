import Foundation
import Observation

// Only these closed sets and a timestamp can enter storage or the clipboard.
enum DiagnosticStage: String, Codable {
    case app, intent, input, routing, planning, json, authorization, confirmation, execution, echo
}

enum DiagnosticCode: String, Codable {
    case started, ok, normalized, cancelled
    case empty, tooLong, forbidden, unmatched, invalidTitle, busy, plannerFailed
    case invalidJSON, mismatch, accessDenied, duplicate, declined, confirmationFailed, toolFailed
    case disabled, expired, authenticationFailed
}

struct DiagnosticEntry: Codable {
    let time: Date
    let stage: DiagnosticStage
    let code: DiagnosticCode

    var line: String {
        let stamp = time.ISO8601Format(.init(includingFractionalSeconds: true))
        return "\(stamp)  \(stage.rawValue)  \(code.rawValue)"
    }
}

@MainActor @Observable
final class DiagnosticLog {
    static let shared = DiagnosticLog(file: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("agent-stages.json"))
    static let limit = 120
    private let file: URL
    private(set) var entries: [DiagnosticEntry] = []
    private(set) var storageFailed = false
    private var armedUntil: Date?

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([DiagnosticEntry].self, from: data) {
            entries = Array(saved.suffix(Self.limit))
        }
    }

    var export: String { entries.map(\.line).joined(separator: "\n") }

    func record(_ stage: DiagnosticStage, _ code: DiagnosticCode) {
        entries.append(DiagnosticEntry(time: Date(), stage: stage, code: code))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        save()
    }

    func checked<T>(_ stage: DiagnosticStage, failure: DiagnosticCode,
                    _ operation: () async throws -> T) async throws -> T {
        record(stage, .started)
        do {
            return try await operation()
        } catch {
            if error is CancellationError {
                record(stage, .cancelled)
            } else if let reason = (error as? AgentError)?.reason, stage != .json {
                record(reason == .accessDenied || reason == .duplicate ? .authorization : stage, reason)
            } else {
                record(stage, failure)
            }
            throw error
        }
    }

    func clear() {
        armedUntil = nil
        entries.removeAll()
        save()
    }

    private func save() {
        do {
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
            options.insert(.completeFileProtection)
            #endif
            try JSONEncoder().encode(entries).write(to: file, options: options)
            storageFailed = false
        } catch { storageFailed = true }
    }

    // One-shot consent never survives process termination. No echo text is kept here.
    func arm(_ enabled: Bool, now: Date = Date()) {
        armedUntil = enabled ? now.addingTimeInterval(300) : nil
    }

    func armed(at now: Date) -> Bool { armedUntil.map { now < $0 } ?? false }

    func echo(_ text: String, now: Date = Date()) -> String? {
        defer { armedUntil = nil }
        guard armed(at: now) else {
            record(.echo, armedUntil == nil ? .disabled : .expired)
            return nil
        }
        guard !text.isEmpty, text.utf8.count <= 256 else {
            record(.echo, text.isEmpty ? .empty : .tooLong)
            return nil
        }
        let scalars = text.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
        record(.echo, .ok)
        return "⟦\(text)⟧\n\(scalars)"
    }
}

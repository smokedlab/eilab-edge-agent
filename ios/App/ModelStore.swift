import Foundation

enum ModelStore {
    private static func directory() throws -> URL {
        let files = FileManager.default
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
        var folder = support.appendingPathComponent("Models", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }

    static func current() throws -> URL? {
        let folder = try directory()
        let files = FileManager.default
        let manifest = folder.appendingPathComponent("current")
        guard files.fileExists(atPath: manifest.path) else { return nil }
        let name = try String(contentsOf: manifest, encoding: .utf8)
        guard let id = UUID(uuidString: name) else { throw CocoaError(.fileReadCorruptFile) }
        let contents = try files.contentsOfDirectory(at: folder.appendingPathComponent(id.uuidString),
                                                     includingPropertiesForKeys: nil)
        guard let model = contents.first(where: { $0.pathExtension.lowercased() == "gguf" })
        else { throw CocoaError(.fileNoSuchFile) }
        return model
    }

    static func importModel(from source: URL) throws -> URL {
        guard source.startAccessingSecurityScopedResource() else {
            throw CocoaError(.fileReadNoPermission)
        }
        defer { source.stopAccessingSecurityScopedResource() }
        guard source.pathExtension.lowercased() == "gguf",
              try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw CocoaError(.fileReadCorruptFile) }

        let folder = try directory()
        let files = FileManager.default
        let id = UUID().uuidString
        let staging = folder.appendingPathComponent(id, isDirectory: true)
        let model = staging.appendingPathComponent(source.lastPathComponent)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            try files.copyItem(at: source, to: model)
            let file = try FileHandle(forReadingFrom: model)
            defer { try? file.close() }
            guard try file.read(upToCount: 4) == Data("GGUF".utf8) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // Publish only a completed copy. The app container path can change on update.
            try id.write(to: folder.appendingPathComponent("current"), atomically: true, encoding: .utf8)
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
        if let entries = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for entry in entries where entry.lastPathComponent != id && UUID(uuidString: entry.lastPathComponent) != nil {
                try? files.removeItem(at: entry)
            }
        }
        return model
    }
}

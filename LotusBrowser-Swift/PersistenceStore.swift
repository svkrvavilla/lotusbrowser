import Foundation

// MARK: - PERSISTENCE STORE (ISOLATED JSON STORAGE WITH ATOMIC WRITES)

public enum PersistenceStore {
    private static var appSupportURL: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LotusBrowser", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }
    
    public static func fileURL(for filename: String) -> URL {
        appSupportURL.appendingPathComponent(filename)
    }
    
    public static func load<T: Decodable>(_ type: T.Type, from filename: String) -> T? {
        let url = fileURL(for: filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
    
    @discardableResult
    public static func save<T: Encodable>(_ value: T, to filename: String) -> Bool {
        let url = fileURL(for: filename)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

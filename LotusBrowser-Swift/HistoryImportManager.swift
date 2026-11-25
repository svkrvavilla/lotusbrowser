import Foundation
import SQLite3

public enum HistorySourceType: String, CaseIterable, Identifiable {
    case chrome = "Google Chrome / Chromium / Brave / Edge"
    case firefox = "Mozilla Firefox"
    case safari = "Apple Safari"
    case json = "JSON History Export"
    case unknown = "Unknown Format"
    
    public var id: String { rawValue }
}

public struct ImportedHistoryEntry: Identifiable, Equatable {
    public let id = UUID()
    public let title: String
    public let url: String
    public let visitedAt: Date
    public let sourceBrowser: String
    
    public init(title: String, url: String, visitedAt: Date, sourceBrowser: String) {
        self.title = title
        self.url = url
        self.visitedAt = visitedAt
        self.sourceBrowser = sourceBrowser
    }
}

public struct HistoryImportPreview {
    public let sourceType: HistorySourceType
    public let totalRecords: Int
    public let uniqueUrls: Int
    public let earliestDate: Date?
    public let latestDate: Date?
    public let sampleEntries: [ImportedHistoryEntry]
    public let parsedEntries: [ImportedHistoryEntry]
}

public struct DetectedBrowserProfile: Identifiable {
    public let id = UUID()
    public let name: String
    public let browserIcon: String
    public let historyURL: URL
    public let isFound: Bool
}

public final class HistoryImportManager {
    public static let shared = HistoryImportManager()
    
    private init() {}
    
    // MARK: - Installed Profile Detection
    
    public func detectInstalledBrowserProfiles() -> [DetectedBrowserProfile] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates: [(String, String, URL)] = [
            ("Google Chrome", "globe", home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/History")),
            ("Brave Browser", "shield", home.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/Default/History")),
            ("Microsoft Edge", "globe", home.appendingPathComponent("Library/Application Support/Microsoft Edge/Default/History")),
            ("Apple Safari", "safari", home.appendingPathComponent("Library/Safari/History.db"))
        ]
        
        var results: [DetectedBrowserProfile] = []
        for (name, icon, url) in candidates {
            let exists = FileManager.default.fileExists(atPath: url.path)
            results.append(DetectedBrowserProfile(name: name, browserIcon: icon, historyURL: url, isFound: exists))
        }
        
        let ffProfiles = home.appendingPathComponent("Library/Application Support/Firefox/Profiles")
        if let subdirs = try? FileManager.default.contentsOfDirectory(at: ffProfiles, includingPropertiesForKeys: nil) {
            for dir in subdirs {
                let places = dir.appendingPathComponent("places.sqlite")
                if FileManager.default.fileExists(atPath: places.path) {
                    results.append(DetectedBrowserProfile(name: "Firefox (\(dir.lastPathComponent))", browserIcon: "flame", historyURL: places, isFound: true))
                    break
                }
            }
        }
        return results
    }
    
    // MARK: - Safe Read-Only Inspection with WAL Consistency
    
    public func inspectHistoryFile(at fileURL: URL) throws -> HistoryImportPreview {
        // Check read permission
        guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
            throw NSError(domain: "LotusHistoryImport", code: 403, userInfo: [
                NSLocalizedDescriptionKey: "Permission denied reading '\(fileURL.lastPathComponent)'. macOS permissions require you to grant read access via the open dialog."
            ])
        }
        
        let ext = fileURL.pathExtension.lowercased()
        if ext == "json" {
            return try parseJSONHistory(at: fileURL)
        }
        
        // Isolate to a temporary sandbox directory to handle WAL/SHM locks safely without touching the live file
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("lotus_hist_import_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }
        
        let tempDB = tempDir.appendingPathComponent("history.sqlite")
        try FileManager.default.copyItem(at: fileURL, to: tempDB)
        
        // Copy companion WAL and SHM if present
        let walURL = fileURL.deletingPathExtension().appendingPathExtension(fileURL.pathExtension + "-wal")
        let shmURL = fileURL.deletingPathExtension().appendingPathExtension(fileURL.pathExtension + "-shm")
        if FileManager.default.fileExists(atPath: walURL.path) {
            let tempWal = tempDir.appendingPathComponent("history.sqlite-wal")
            try? FileManager.default.copyItem(at: walURL, to: tempWal)
        }
        if FileManager.default.fileExists(atPath: shmURL.path) {
            let tempShm = tempDir.appendingPathComponent("history.sqlite-shm")
            try? FileManager.default.copyItem(at: shmURL, to: tempShm)
        }
        
        // Open SQLite database in strictly READ-ONLY mode
        var db: OpaquePointer?
        if sqlite3_open_v2(tempDB.path, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK {
            let errMsg = String(cString: sqlite3_errmsg(db))
            sqlite3_close(db)
            throw NSError(domain: "LotusHistoryImport", code: 500, userInfo: [
                NSLocalizedDescriptionKey: "Failed to open database: \(errMsg)"
            ])
        }
        defer {
            sqlite3_close(db)
        }
        
        // Detect format based on schema tables
        let tables = getTableNames(db: db)
        
        if tables.contains("moz_places") {
            return try parseFirefox(db: db)
        } else if tables.contains("history_items") {
            return try parseSafari(db: db)
        } else if tables.contains("urls") {
            return try parseChromium(db: db)
        } else {
            throw NSError(domain: "LotusHistoryImport", code: 400, userInfo: [
                NSLocalizedDescriptionKey: "Unsupported database format. Found tables: \(tables.joined(separator: ", "))"
            ])
        }
    }
    
    // MARK: - Schema Helpers
    
    private func getTableNames(db: OpaquePointer?) -> Set<String> {
        var names = Set<String>()
        var stmt: OpaquePointer?
        let sql = "SELECT name FROM sqlite_master WHERE type='table';"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let cStr = sqlite3_column_text(stmt, 0) {
                    names.insert(String(cString: cStr).lowercased())
                }
            }
        }
        sqlite3_finalize(stmt)
        return names
    }
    
    // MARK: - Chromium (Chrome / Brave / Edge / Arc)
    
    private func parseChromium(db: OpaquePointer?) throws -> HistoryImportPreview {
        var entries: [ImportedHistoryEntry] = []
        var stmt: OpaquePointer?
        
        // Chromium visits: visit_time is microseconds since Jan 1, 1601 UTC
        let sql = """
        SELECT u.url, u.title, v.visit_time
        FROM visits v
        JOIN urls u ON v.url = u.id
        WHERE u.url IS NOT NULL AND length(u.url) > 0
        ORDER BY v.visit_time DESC;
        """
        
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let urlStr = String(cString: sqlite3_column_text(stmt, 0))
                let titleStr = sqlite3_column_text(stmt, 1) != nil ? String(cString: sqlite3_column_text(stmt, 1)) : urlStr
                let chromeTime = sqlite3_column_int64(stmt, 2)
                
                // Convert Chromium timestamp to Date
                let secsSince1970 = Double(chromeTime) / 1_000_000.0 - 11644473600.0
                let date = secsSince1970 > 0 ? Date(timeIntervalSince1970: secsSince1970) : Date()
                
                if !urlStr.lowercased().hasPrefix("chrome://") && !urlStr.lowercased().hasPrefix("edge://") {
                    entries.append(ImportedHistoryEntry(
                        title: titleStr.isEmpty ? urlStr : titleStr,
                        url: urlStr,
                        visitedAt: date,
                        sourceBrowser: "Chromium"
                    ))
                }
            }
        }
        sqlite3_finalize(stmt)
        
        return buildPreview(sourceType: .chrome, entries: entries)
    }
    
    // MARK: - Mozilla Firefox
    
    private func parseFirefox(db: OpaquePointer?) throws -> HistoryImportPreview {
        var entries: [ImportedHistoryEntry] = []
        var stmt: OpaquePointer?
        
        // Firefox visit_date is microseconds since Jan 1, 1970 UTC
        let sql = """
        SELECT p.url, p.title, v.visit_date
        FROM moz_historyvisits v
        JOIN moz_places p ON v.place_id = p.id
        WHERE p.url IS NOT NULL AND length(p.url) > 0
        ORDER BY v.visit_date DESC;
        """
        
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let urlStr = String(cString: sqlite3_column_text(stmt, 0))
                let titleStr = sqlite3_column_text(stmt, 1) != nil ? String(cString: sqlite3_column_text(stmt, 1)) : urlStr
                let microSecs = sqlite3_column_int64(stmt, 2)
                let date = Date(timeIntervalSince1970: Double(microSecs) / 1_000_000.0)
                
                if !urlStr.lowercased().hasPrefix("about:") {
                    entries.append(ImportedHistoryEntry(
                        title: titleStr.isEmpty ? urlStr : titleStr,
                        url: urlStr,
                        visitedAt: date,
                        sourceBrowser: "Firefox"
                    ))
                }
            }
        }
        sqlite3_finalize(stmt)
        
        return buildPreview(sourceType: .firefox, entries: entries)
    }
    
    // MARK: - Apple Safari
    
    private func parseSafari(db: OpaquePointer?) throws -> HistoryImportPreview {
        var entries: [ImportedHistoryEntry] = []
        var stmt: OpaquePointer?
        
        // Safari visit_time is seconds since Jan 1, 2001 (Apple Core Data reference date)
        let sql = """
        SELECT i.url, v.title, v.visit_time
        FROM history_visits v
        JOIN history_items i ON v.history_item = i.id
        WHERE i.url IS NOT NULL AND length(i.url) > 0
        ORDER BY v.visit_time DESC;
        """
        
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let urlStr = String(cString: sqlite3_column_text(stmt, 0))
                let titleStr = sqlite3_column_text(stmt, 1) != nil ? String(cString: sqlite3_column_text(stmt, 1)) : urlStr
                let refSecs = sqlite3_column_double(stmt, 2)
                let date = Date(timeIntervalSinceReferenceDate: refSecs)
                
                entries.append(ImportedHistoryEntry(
                    title: titleStr.isEmpty ? urlStr : titleStr,
                    url: urlStr,
                    visitedAt: date,
                    sourceBrowser: "Safari"
                ))
            }
        }
        sqlite3_finalize(stmt)
        
        return buildPreview(sourceType: .safari, entries: entries)
    }
    
    // MARK: - JSON History Format
    
    private func parseJSONHistory(at fileURL: URL) throws -> HistoryImportPreview {
        let data = try Data(contentsOf: fileURL)
        guard let jsonArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "LotusHistoryImport", code: 422, userInfo: [
                NSLocalizedDescriptionKey: "Invalid JSON history structure. Expected array of objects with 'url', 'title', and 'visitedAt'."
            ])
        }
        
        var entries: [ImportedHistoryEntry] = []
        for obj in jsonArray {
            guard let url = obj["url"] as? String, !url.isEmpty else { continue }
            let title = obj["title"] as? String ?? url
            var date = Date()
            if let ts = obj["timestamp"] as? Double {
                date = Date(timeIntervalSince1970: ts)
            } else if let dateStr = obj["visitedAt"] as? String {
                let formatter = ISO8601DateFormatter()
                date = formatter.date(from: dateStr) ?? Date()
            }
            entries.append(ImportedHistoryEntry(title: title, url: url, visitedAt: date, sourceBrowser: "JSON"))
        }
        
        return buildPreview(sourceType: .json, entries: entries)
    }
    
    // MARK: - Preview Aggregation & Deduplication
    
    private func buildPreview(sourceType: HistorySourceType, entries: [ImportedHistoryEntry]) -> HistoryImportPreview {
        // Deduplicate visits without discarding legitimate repeated visits on different timestamps
        var seen = Set<String>()
        var deduped: [ImportedHistoryEntry] = []
        
        for e in entries {
            let key = "\(e.url)_\(Int(e.visitedAt.timeIntervalSince1970))"
            if !seen.contains(key) {
                seen.insert(key)
                deduped.append(e)
            }
        }
        
        let uniqueUrls = Set(deduped.map { $0.url }).count
        let sorted = deduped.sorted { $0.visitedAt > $1.visitedAt }
        let earliest = sorted.last?.visitedAt
        let latest = sorted.first?.visitedAt
        let sample = Array(sorted.prefix(15))
        
        return HistoryImportPreview(
            sourceType: sourceType,
            totalRecords: deduped.count,
            uniqueUrls: uniqueUrls,
            earliestDate: earliest,
            latestDate: latest,
            sampleEntries: sample,
            parsedEntries: sorted
        )
    }
}

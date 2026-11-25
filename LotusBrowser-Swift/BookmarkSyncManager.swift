import Foundation

public struct ImportedBookmarkItem: Identifiable, Equatable {
    public let id = UUID()
    public let title: String
    public let url: String
    public let folderPath: String
    public let favicon: String?
    public let dateAdded: Date
    public var isDuplicate: Bool = false
    
    public init(title: String, url: String, folderPath: String = "", favicon: String? = nil, dateAdded: Date = Date(), isDuplicate: Bool = false) {
        self.title = title
        self.url = url
        self.folderPath = folderPath
        self.favicon = favicon
        self.dateAdded = dateAdded
        self.isDuplicate = isDuplicate
    }
}

public struct BookmarkImportPreview {
    public let totalParsed: Int
    public let duplicateCount: Int
    public let uniqueCount: Int
    public let folderCount: Int
    public let items: [ImportedBookmarkItem]
    public let discoveredFolders: [String]
}

public final class BookmarkSyncManager {
    public static let shared = BookmarkSyncManager()
    
    private init() {}
    
    public func generatePreview(from fileURL: URL, existingBookmarks: [BookmarkItem]) throws -> BookmarkImportPreview {
        let content = try String(contentsOf: fileURL, encoding: .utf8)
        let existingURLs = Set(existingBookmarks.map { $0.url })
        return parseNetscapeHTML(content: content, existingURLs: existingURLs)
    }
    
    public func exportBookmarksHTML(_ bookmarks: [BookmarkItem], to fileURL: URL) throws {
        let html = exportNetscapeHTML(bookmarks: bookmarks)
        try html.write(to: fileURL, atomically: true, encoding: .utf8)
    }
    
    // MARK: - Safe Netscape Bookmarks HTML Parser
    
    public func parseNetscapeHTML(content: String, existingURLs: Set<String> = []) -> BookmarkImportPreview {
        var items: [ImportedBookmarkItem] = []
        var folderStack: [String] = []
        var allFolders = Set<String>()
        
        let lines = content.components(separatedBy: .newlines)
        
        // Regex patterns for folder headers, bookmark links, icons, and folder closers
        let h3Regex = try? NSRegularExpression(pattern: "<[hH]3[^>]*>(.*?)</[hH]3>", options: [.caseInsensitive])
        let aRegex = try? NSRegularExpression(pattern: "<[aA]\\s+[^>]*[hH][rR][eE][fF]=[\"']([^\"']+)[\"'][^>]*>(.*?)</[aA]>", options: [.caseInsensitive])
        let iconRegex = try? NSRegularExpression(pattern: "[iI][cC][oO][nN]=[\"']([^\"']+)[\"']", options: [.caseInsensitive])
        let dlCloseRegex = try? NSRegularExpression(pattern: "</[dD][lL]>", options: [.caseInsensitive])
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            
            // Check for folder header <H3>
            if let h3Match = h3Regex?.firstMatch(in: line, options: [], range: NSRange(location: 0, length: line.utf16.count)) {
                if let r = Range(h3Match.range(at: 1), in: line) {
                    let folderName = unescapeHTML(String(line[r])).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !folderName.isEmpty {
                        folderStack.append(folderName)
                        let fullPath = folderStack.joined(separator: " / ")
                        allFolders.insert(fullPath)
                    }
                }
            }
            
            // Check for bookmark item <A HREF="...">
            if let aMatch = aRegex?.firstMatch(in: line, options: [], range: NSRange(location: 0, length: line.utf16.count)) {
                if let urlRange = Range(aMatch.range(at: 1), in: line),
                   let titleRange = Range(aMatch.range(at: 2), in: line) {
                    let rawUrl = String(line[urlRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let rawTitle = unescapeHTML(String(line[titleRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                    
                    // Reject unsafe javascript: or data: pseudo URLs
                    if rawUrl.lowercased().hasPrefix("javascript:") || rawUrl.lowercased().hasPrefix("data:") {
                        continue
                    }
                    
                    var iconString: String? = nil
                    if let iconMatch = iconRegex?.firstMatch(in: line, options: [], range: NSRange(location: 0, length: line.utf16.count)),
                       let iconRange = Range(iconMatch.range(at: 1), in: line) {
                        iconString = String(line[iconRange])
                    }
                    
                    if !rawUrl.isEmpty {
                        let isDup = existingURLs.contains(rawUrl)
                        let folderPath = folderStack.isEmpty ? "Bookmarks Bar" : folderStack.joined(separator: " / ")
                        let item = ImportedBookmarkItem(
                            title: rawTitle.isEmpty ? rawUrl : rawTitle,
                            url: rawUrl,
                            folderPath: folderPath,
                            favicon: iconString,
                            dateAdded: Date(),
                            isDuplicate: isDup
                        )
                        items.append(item)
                    }
                }
            }
            
            // Check for folder closing </DL>
            if let _ = dlCloseRegex?.firstMatch(in: line, options: [], range: NSRange(location: 0, length: line.utf16.count)) {
                if !folderStack.isEmpty {
                    folderStack.removeLast()
                }
            }
        }
        
        let duplicates = items.filter { $0.isDuplicate }.count
        let uniques = items.count - duplicates
        
        return BookmarkImportPreview(
            totalParsed: items.count,
            duplicateCount: duplicates,
            uniqueCount: uniques,
            folderCount: allFolders.count,
            items: items,
            discoveredFolders: Array(allFolders).sorted()
        )
    }
    
    // MARK: - Export to Netscape Bookmarks HTML
    
    public func exportNetscapeHTML(bookmarks: [BookmarkItem]) -> String {
        var html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!-- This is an automatically generated file.
             It will be read and overwritten.
             DO NOT EDIT! -->
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
        
        """
        
        // Group by folder
        let grouped = Dictionary(grouping: bookmarks, by: { $0.folder.isEmpty ? "Bookmarks Bar" : $0.folder })
        for (folder, items) in grouped.sorted(by: { $0.key < $1.key }) {
            html += "    <DT><H3>\(escapeHTML(folder))</H3>\n    <DL><p>\n"
            for bm in items {
                let escapedTitle = escapeHTML(bm.title)
                let escapedUrl = escapeHTML(bm.url)
                let timestamp = Int(bm.dateAdded.timeIntervalSince1970)
                let iconAttr = bm.favicon.map { " ICON=\"\(escapeHTML($0))\"" } ?? ""
                html += "        <DT><A HREF=\"\(escapedUrl)\" ADD_DATE=\"\(timestamp)\"\(iconAttr)>\(escapedTitle)</A>\n"
            }
            html += "    </DL><p>\n"
        }
        
        html += "</DL><p>\n"
        return html
    }
    
    // MARK: - HTML Entity Utilities
    
    public func unescapeHTML(_ string: String) -> String {
        var res = string
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
        
        // Match decimal entity references like &#8217;
        let decRegex = try? NSRegularExpression(pattern: "&#(\\d+);")
        if let matches = decRegex?.matches(in: res, range: NSRange(location: 0, length: res.utf16.count)) {
            for match in matches.reversed() {
                if let numRange = Range(match.range(at: 1), in: res),
                   let fullRange = Range(match.range(at: 0), in: res),
                   let code = UInt32(res[numRange]),
                   let scalar = UnicodeScalar(code) {
                    res.replaceSubrange(fullRange, with: String(Character(scalar)))
                }
            }
        }
        return res
    }
    
    public func escapeHTML(_ string: String) -> String {
        return string
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

// ========================================================
// LOTUS SHIELDS: RULE CONVERTER FOR WEBKIT CONTENT BLOCKER
// ========================================================
// Translates Adblock Plus / EasyList filter syntax into native
// WebKit WKContentRuleList JSON specifications.
//
// Attributions & References:
// 1. Kylmora (https://github.com/kylmora/kylmora)
//    Licensed under Apache License 2.0 / MIT.
//    Adblock Plus syntax parsing, resource-type mapping,
//    element hiding conversion, and exception ordering concepts.
// 2. Kestrel (https://github.com/bishosilwal/kestrel-browser)
//    Licensed under MIT.
//    Regex pattern generation with hostname boundaries and
//    content blocker verification patterns.
// 3. Apple WebKit Content Blocker Specification
//    https://webkit.org/blog/3476/content-blockers-first-look/
// ========================================================

import Foundation
import WebKit

public struct LotusShieldsRuleConverter: Sendable {
    
    public struct Rule: Equatable, Sendable {
        public var urlFilter: String
        public var isCaseSensitive: Bool = false
        public var resourceTypes: [String]? = nil
        public var loadTypes: [String]? = nil
        public var ifDomain: [String]? = nil
        public var unlessDomain: [String]? = nil
        public var ifTopURL: [String]? = nil
        public var unlessTopURL: [String]? = nil
        public var actionType: String
        public var selector: String? = nil
        
        public init(
            urlFilter: String,
            isCaseSensitive: Bool = false,
            resourceTypes: [String]? = nil,
            loadTypes: [String]? = nil,
            ifDomain: [String]? = nil,
            unlessDomain: [String]? = nil,
            ifTopURL: [String]? = nil,
            unlessTopURL: [String]? = nil,
            actionType: String,
            selector: String? = nil
        ) {
            self.urlFilter = urlFilter
            self.isCaseSensitive = isCaseSensitive
            self.resourceTypes = resourceTypes
            self.loadTypes = loadTypes
            self.ifDomain = ifDomain
            self.unlessDomain = unlessDomain
            self.ifTopURL = ifTopURL
            self.unlessTopURL = unlessTopURL
            self.actionType = actionType
            self.selector = selector
        }
        
        public var jsonObject: [String: Any] {
            var trigger: [String: Any] = ["url-filter": urlFilter]
            if isCaseSensitive { trigger["url-filter-is-case-sensitive"] = true }
            if let resourceTypes = resourceTypes, !resourceTypes.isEmpty { trigger["resource-type"] = resourceTypes }
            if let loadTypes = loadTypes, !loadTypes.isEmpty { trigger["load-type"] = loadTypes }
            if let ifDomain = ifDomain, !ifDomain.isEmpty { trigger["if-domain"] = ifDomain }
            if let unlessDomain = unlessDomain, !unlessDomain.isEmpty { trigger["unless-domain"] = unlessDomain }
            if let ifTopURL = ifTopURL, !ifTopURL.isEmpty { trigger["if-top-url"] = ifTopURL }
            if let unlessTopURL = unlessTopURL, !unlessTopURL.isEmpty { trigger["unless-top-url"] = unlessTopURL }
            
            var action: [String: Any] = ["type": actionType]
            if let selector = selector, !selector.isEmpty { action["selector"] = selector }
            return ["trigger": trigger, "action": action]
        }
    }
    
    public struct ConversionResult: Sendable {
        public var rules: [Rule]
        public var skippedCount: Int
        public var truncatedCount: Int
        public var unsupportedReasons: [String: Int]
        
        public init(rules: [Rule], skippedCount: Int, truncatedCount: Int, unsupportedReasons: [String: Int] = [:]) {
            self.rules = rules
            self.skippedCount = skippedCount
            self.truncatedCount = truncatedCount
            self.unsupportedReasons = unsupportedReasons
        }
        
        public func encodedJSON() throws -> String {
            let jsonList = rules.map(\.jsonObject)
            let data = try JSONSerialization.data(withJSONObject: jsonList, options: [])
            return String(decoding: data, as: UTF8.self)
        }
    }
    
    /// WebKit maximum rule limit per compiled list
    public static let maximumRules = 150_000
    public static let version = 2
    
    // Character class for Adblock separator '^' matching any character not letter, digit, _, -, ., %
    private static let separatorPattern = "[^-_.%a-zA-Z0-9]"
    private static let hostPrefix = "^[^:]+:(//)?([^/]+\\.)?"
    
    private static let resourceTypeMap: [String: String] = [
        "script": "script",
        "image": "image",
        "stylesheet": "style-sheet",
        "css": "style-sheet",
        "xmlhttprequest": "raw",
        "xhr": "raw",
        "subdocument": "document",
        "frame": "document",
        "font": "font",
        "media": "media",
        "popup": "popup",
        "websocket": "raw",
        "ping": "ping",
        "beacon": "ping",
        "other": "raw"
    ]
    
    private static let allResourceTypes = ["script", "image", "style-sheet", "raw", "document", "font", "media", "popup", "ping"]
    
    // Pseudo-classes / procedural rules unsupported by native WebKit declarative CSS engine
    private static let unsupportedSelectorMarkers = [
        ":has(", ":-abp-", ":style(", ":xpath(", ":matches-css", ":contains(", ":upward(", ":remove(",
        ":watch-attr", ":min-text-length", ":nth-ancestor", ":matches-path", ":others(", ":matches-attr",
        ":if(", ":if-not(", ":has-text(", ":matches-media", ":remove-attr", ":remove-class", "+js("
    ]
    
    public init() {}
    
    public func convert(_ text: String) -> ConversionResult {
        var blocks: [Rule] = []
        var hides: [Rule] = []
        var exceptions: [Rule] = []
        var skipped = 0
        var unsupportedReasons: [String: Int] = [:]
        
        func recordSkip(_ reason: String) {
            skipped += 1
            unsupportedReasons[reason, default: 0] += 1
        }
        
        text.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            
            // Comments & headers
            if trimmed.hasPrefix("!") || trimmed.hasPrefix("[") {
                return
            }
            
            // Element hiding rules: domain##selector or ##selector
            if let hiding = Self.splitHiding(trimmed) {
                if let rule = Self.hidingRule(domains: hiding.domains, selector: hiding.selector) {
                    hides.append(rule)
                } else {
                    recordSkip("unsupported_selector")
                }
                return
            }
            
            // ABP procedural / scriptlet / snippet markers not expressible in native declarative WebKit
            if trimmed.contains("#@#") || trimmed.contains("#?#") || trimmed.contains("#$#") ||
                trimmed.contains("#%#") || trimmed.contains("#@?#") || trimmed.contains("#$?#") {
                recordSkip("procedural_hiding")
                return
            }
            
            // Plain domain entries (e.g. "doubleclick.net" without ABP prefixes)
            if !trimmed.contains("/") && !trimmed.contains("*") && !trimmed.contains("$") && !trimmed.contains("||") && !trimmed.contains("|") && !trimmed.contains(" ") {
                let cleanDomain = trimmed.lowercased()
                if cleanDomain.contains(".") && cleanDomain.utf8.allSatisfy({ $0 < 128 }) {
                    let escaped = Self.escape(cleanDomain)
                    let filter = Self.hostPrefix + escaped + Self.separatorPattern
                    blocks.append(Rule(urlFilter: filter, actionType: "block"))
                    return
                }
            }
            
            // Network filter rules
            switch Self.networkRule(trimmed) {
            case .block(let rule):
                blocks.append(rule)
            case .exception(let rule):
                exceptions.append(rule)
            case .unsupported(let reason):
                recordSkip(reason)
            }
        }
        
        // Exceptions must follow block and hide rules so WebKit "ignore-previous-rules" takes precedence
        var rules = blocks + hides + exceptions
        var truncated = 0
        
        if rules.count > Self.maximumRules {
            let keepHides = max(0, hides.count - (rules.count - Self.maximumRules))
            let droppedHides = hides.count - keepHides
            rules = blocks + Array(hides.prefix(keepHides)) + exceptions
            truncated += droppedHides
            if rules.count > Self.maximumRules {
                let over = rules.count - Self.maximumRules
                rules = Array(blocks.dropLast(over)) + Array(hides.prefix(keepHides)) + exceptions
                truncated += over
            }
        }
        
        return ConversionResult(
            rules: rules,
            skippedCount: skipped,
            truncatedCount: truncated,
            unsupportedReasons: unsupportedReasons
        )
    }
    
    // MARK: - Element Hiding
    
    private static func splitHiding(_ line: String) -> (domains: String, selector: String)? {
        guard let range = line.range(of: "##") else { return nil }
        let before = line[..<range.lowerBound]
        if before.hasSuffix("#") { return nil }
        return (String(before), String(line[range.upperBound...]))
    }
    
    private static func hidingRule(domains: String, selector: String) -> Rule? {
        let selector = selector.trimmingCharacters(in: .whitespaces)
        guard !selector.isEmpty, selector.utf8.allSatisfy({ $0 < 128 }) else { return nil }
        guard !unsupportedSelectorMarkers.contains(where: { selector.contains($0) }) else {
            return nil
        }
        guard let (include, exclude) = parseDomains(domains) else { return nil }
        var rule = Rule(urlFilter: ".*", actionType: "css-display-none", selector: selector)
        if !include.isEmpty {
            rule.ifDomain = include
        } else if !exclude.isEmpty {
            rule.unlessDomain = exclude
        }
        return rule
    }
    
    private static func parseDomains(_ text: String) -> (include: [String], exclude: [String])? {
        var include: [String] = []
        var exclude: [String] = []
        for raw in text.split(separator: ",") where !raw.isEmpty {
            var domain = String(raw).trimmingCharacters(in: .whitespaces)
            let negated = domain.hasPrefix("~")
            if negated { domain.removeFirst() }
            guard !domain.isEmpty, !domain.contains("*"), domain.utf8.allSatisfy({ $0 < 128 }) else { return nil }
            if negated {
                exclude.append("*" + domain.lowercased())
            } else {
                include.append("*" + domain.lowercased())
            }
        }
        return (include, exclude)
    }
    
    // MARK: - Network Filter Rules
    
    private enum NetworkOutcome {
        case block(Rule)
        case exception(Rule)
        case unsupported(String)
    }
    
    private static func networkRule(_ line: String) -> NetworkOutcome {
        var body = Substring(line)
        let isException = body.hasPrefix("@@")
        if isException { body = body.dropFirst(2) }
        
        // Regex rules enclosed in slashes (/.../) are incompatible with WebKit matcher syntax
        if body.hasPrefix("/") && body.hasSuffix("/") && body.count > 2 {
            return .unsupported("raw_regex")
        }
        
        var pattern = body
        var options: [Substring] = []
        if let dollar = body.lastIndex(of: "$"), !body[body.index(after: dollar)...].contains("/") {
            pattern = body[..<dollar]
            options = body[body.index(after: dollar)...].split(separator: ",")
        }
        guard pattern.utf8.allSatisfy({ $0 < 128 }) else { return .unsupported("non_ascii") }
        
        var resourceTypes: Set<String> = []
        var excludedTypes: Set<String> = []
        var loadTypes: [String]? = nil
        var include: [String] = []
        var exclude: [String] = []
        var caseSensitive = false
        var wholePage = false
        
        for rawOpt in options {
            let option = rawOpt.trimmingCharacters(in: .whitespaces)
            let negated = option.hasPrefix("~")
            let name = negated ? String(option.dropFirst()) : option
            
            if name.hasPrefix("domain=") || name.hasPrefix("from=") {
                let list = name.drop { $0 != "=" }.dropFirst()
                guard let parsed = parseDomains(list.replacingOccurrences(of: "|", with: ",")) else {
                    return .unsupported("invalid_domain_option")
                }
                include = parsed.include
                exclude = parsed.exclude
                continue
            }
            
            switch name {
            case "third-party", "3p":
                loadTypes = [negated ? "first-party" : "third-party"]
            case "first-party", "1p":
                loadTypes = [negated ? "third-party" : "first-party"]
            case "match-case":
                caseSensitive = true
            case "document", "doc", "elemhide", "ehide", "generichide", "ghide", "genericblock":
                guard isException else { return .unsupported("document_block_not_supported") }
                wholePage = true
            case "important", "all":
                break
            case "badfilter":
                return .unsupported("badfilter")
            default:
                if let mapped = resourceTypeMap[name] {
                    if negated { excludedTypes.insert(mapped) } else { resourceTypes.insert(mapped) }
                } else {
                    // Unsupported extensions: redirect, csp, removeparam, replace, header, denyallow, etc.
                    let optionName = name.components(separatedBy: "=").first ?? name
                    return .unsupported("unsupported_option_\(optionName)")
                }
            }
        }
        
        if resourceTypes.isEmpty && !excludedTypes.isEmpty {
            resourceTypes = Set(allResourceTypes).subtracting(excludedTypes)
        }
        
        guard let urlFilter = regex(for: String(pattern)) else {
            return .unsupported("regex_compilation_failed")
        }
        
        if isException {
            var rule = Rule(urlFilter: wholePage ? ".*" : urlFilter, actionType: "ignore-previous-rules")
            if wholePage {
                rule.ifTopURL = [urlFilter]
            } else {
                if !resourceTypes.isEmpty { rule.resourceTypes = allResourceTypes.filter(resourceTypes.contains) }
                rule.loadTypes = loadTypes
                if !include.isEmpty { rule.ifDomain = include } else if !exclude.isEmpty { rule.unlessDomain = exclude }
            }
            rule.isCaseSensitive = caseSensitive
            return .exception(rule)
        }
        
        guard !wholePage else { return .unsupported("whole_page_block") }
        var rule = Rule(urlFilter: urlFilter, actionType: "block")
        rule.isCaseSensitive = caseSensitive
        if !resourceTypes.isEmpty { rule.resourceTypes = allResourceTypes.filter(resourceTypes.contains) }
        rule.loadTypes = loadTypes
        if !include.isEmpty { rule.ifDomain = include } else if !exclude.isEmpty { rule.unlessDomain = exclude }
        return .block(rule)
    }
    
    public static func regex(for pattern: String) -> String? {
        var p = Substring(pattern)
        var out = ""
        if p.hasPrefix("||") {
            out += hostPrefix
            p = p.dropFirst(2)
        } else if p.hasPrefix("|") {
            out += "^"
            p = p.dropFirst()
        }
        var anchoredEnd = false
        if p.hasSuffix("|") {
            anchoredEnd = true
            p = p.dropLast()
        }
        if p.isEmpty && out.isEmpty { return ".*" }
        for character in p {
            switch character {
            case "*":
                out += ".*"
            case "^":
                out += separatorPattern
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "|", "\\", "$":
                out += "\\" + String(character)
            default:
                out.append(character)
            }
        }
        if anchoredEnd { out += "$" }
        return out
    }
    
    private static func escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            if "\\^$.|?*+()[]{}".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }
}

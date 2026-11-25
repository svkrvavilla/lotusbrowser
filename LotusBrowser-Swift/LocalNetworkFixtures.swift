import Foundation
import Darwin
import CryptoKit

// MARK: - SAFE SOCKET WRITE HELPERS
// Ensures complete buffer transmission over POSIX sockets, preventing
// socket send-buffer truncation (e.g. 64 KB macOS Darwin limit).

@discardableResult
public func safeWriteAll(fd: Int32, data: Data) -> Bool {
    return data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress, rawBuffer.count > 0 else { return true }
        var sent = 0
        let total = rawBuffer.count
        while sent < total {
            let chunk = base.advanced(by: sent)
            let toSend = total - sent
            let n = Darwin.write(fd, chunk, toSend)
            if n <= 0 {
                return false
            }
            sent += n
        }
        return true
    }
}

@discardableResult
public func safeWriteAll(fd: Int32, buffer: UnsafeRawPointer, count: Int) -> Bool {
    guard count > 0 else { return true }
    var sent = 0
    while sent < count {
        let chunk = buffer.advanced(by: sent)
        let toSend = count - sent
        let n = Darwin.write(fd, chunk, toSend)
        if n <= 0 {
            return false
        }
        sent += n
    }
    return true
}

@discardableResult
public func safeWriteAll(fd: Int32, string: String) -> Bool {
    let utf8 = [UInt8](string.utf8)
    return utf8.withUnsafeBufferPointer { ptr in
        guard let base = ptr.baseAddress else { return true }
        return safeWriteAll(fd: fd, buffer: base, count: ptr.count)
    }
}

// MARK: - LOCAL DETERMINISTIC HTTP FIXTURE SERVER
// Serves known binary fixtures with byte-range (HTTP 206) support,
// Content-Disposition, ETag validators, and fault-injection modes.

public enum HttpFaultMode: Sendable {
    case normal
    case return200InsteadOf206
    case contentRangeMismatch
    case truncatedChunk
    case etagChanged
    case failWith403
    case failWith404
}

public final class LocalHttpServer: @unchecked Sendable {
    public let port: Int
    public let serverFd: Int32
    public let sourceData: Data
    public let sourceSHA256: String
    
    private let lock = NSLock()
    private var isRunning = true
    private var _faultMode: HttpFaultMode = .normal
    private var _delayPerChunk: TimeInterval = 0.0
    private var _customETag: String? = "\"etag-v1-valid\""
    private var _customLastModified: String? = nil
    private var _omitValidators: Bool = false
    
    public var faultMode: HttpFaultMode {
        get { lock.lock(); defer { lock.unlock() }; return _faultMode }
        set { lock.lock(); defer { lock.unlock() }; _faultMode = newValue }
    }
    
    public var delayPerChunk: TimeInterval {
        get { lock.lock(); defer { lock.unlock() }; return _delayPerChunk }
        set { lock.lock(); defer { lock.unlock() }; _delayPerChunk = newValue }
    }
    
    public var customETag: String? {
        get { lock.lock(); defer { lock.unlock() }; return _customETag }
        set { lock.lock(); defer { lock.unlock() }; _customETag = newValue }
    }
    
    public var customLastModified: String? {
        get { lock.lock(); defer { lock.unlock() }; return _customLastModified }
        set { lock.lock(); defer { lock.unlock() }; _customLastModified = newValue }
    }
    
    public var omitValidators: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _omitValidators }
        set { lock.lock(); defer { lock.unlock() }; _omitValidators = newValue }
    }
    
    public init(dataSize: Int = 1024 * 1024) {
        signal(SIGPIPE, SIG_IGN)
        
        var pattern = Data(count: dataSize)
        for i in 0..<dataSize {
            pattern[i] = UInt8((i * 41 + 17) & 0xFF)
        }
        self.sourceData = pattern
        
        let hash = SHA256.hash(data: pattern)
        self.sourceSHA256 = hash.compactMap { String(format: "%02x", $0) }.joined()
        
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(0)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        
        _ = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.getsockname(fd, sa, &len)
            }
        }
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        self.serverFd = fd
        listen(fd, 128)
        
        Thread.detachNewThread { [weak self] in
            self?.runLoop()
        }
    }
    
    private func runLoop() {
        while isRunning {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(serverFd, sa, &clientLen)
                }
            }
            guard clientFd >= 0 else { continue }
            
            var yes: Int32 = 1
            setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(fd: clientFd)
            }
        }
    }
    
    private func handleClient(fd: Int32) {
        defer { close(fd) }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count)
        guard n > 0, let req = String(bytes: buf[0..<n], encoding: .utf8) else { return }
        
        let currentMode = self.faultMode
        let delay = self.delayPerChunk
        if delay > 0 {
            Thread.sleep(forTimeInterval: delay)
        }
        
        // Fault modes: 403 & 404
        if currentMode == .failWith403 {
            let res = "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: res)
            return
        }
        if currentMode == .failWith404 {
            let res = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: res)
            return
        }
        
        let lines = req.components(separatedBy: "\r\n")
        var rangeHeader: String? = nil
        for line in lines {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line
            }
        }
        
        // Parse requested range
        var start: Int64 = 0
        var end: Int64 = Int64(sourceData.count - 1)
        var hasRange = false
        
        if let rh = rangeHeader, rh.contains("bytes=") {
            hasRange = true
            let parts = rh.components(separatedBy: "bytes=")[1].components(separatedBy: "-")
            start = Int64(parts[0].trimmingCharacters(in: .whitespaces)) ?? 0
            if parts.count > 1 && !parts[1].trimmingCharacters(in: .whitespaces).isEmpty {
                end = Int64(parts[1].trimmingCharacters(in: .whitespaces)) ?? end
            } else {
                end = Int64(sourceData.count - 1)
            }
        }
        
        let s = max(0, min(start, Int64(sourceData.count - 1)))
        let e = max(s, min(end, Int64(sourceData.count - 1)))
        let sliceLen = e - s + 1
        
        // Is this a range probe (Range: bytes=0-0)?
        let isProbe = (hasRange && s == 0 && e == 0)
        
        var validatorHeaders = ""
        if !omitValidators {
            if let etag = customETag {
                validatorHeaders += "ETag: \(etag)\r\n"
            }
            if let lm = customLastModified {
                validatorHeaders += "Last-Modified: \(lm)\r\n"
            }
        }
        
        if isProbe {
            // Normal range probe response: 206 with Content-Range: bytes 0-0/total
            let probeHeader = "HTTP/1.1 206 Partial Content\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                "Content-Disposition: attachment; filename=\"deterministic_fixture.bin\"\r\n" +
                validatorHeaders +
                "Accept-Ranges: bytes\r\n" +
                "Content-Range: bytes 0-0/\(sourceData.count)\r\n" +
                "Content-Length: 1\r\n" +
                "Connection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: probeHeader)
            var b = sourceData[0]
            safeWriteAll(fd: fd, buffer: &b, count: 1)
            return
        }
        
        // Chunk request handling with fault injection support:
        switch currentMode {
        case .return200InsteadOf206:
            // Fault: Server sends 200 OK ignoring range request
            let resHdr = "HTTP/1.1 200 OK\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                "Content-Disposition: attachment; filename=\"deterministic_fixture.bin\"\r\n" +
                validatorHeaders +
                "Content-Length: \(sourceData.count)\r\n" +
                "Connection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: resHdr)
            safeWriteAll(fd: fd, data: sourceData)
            
        case .contentRangeMismatch:
            // Fault: Server sends 206 with corrupt Content-Range header
            let corruptHdr = "HTTP/1.1 206 Partial Content\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                validatorHeaders +
                "Content-Range: bytes 99999-99999/\(sourceData.count)\r\n" +
                "Content-Length: \(sliceLen)\r\n" +
                "Connection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: corruptHdr)
            let slice = sourceData.subdata(in: Int(s)..<Int(e + 1))
            safeWriteAll(fd: fd, data: slice)
            
        case .truncatedChunk:
            // Fault: Server advertises sliceLen, but sends only 8 bytes and abruptly terminates
            let truncHdr = "HTTP/1.1 206 Partial Content\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                validatorHeaders +
                "Content-Range: bytes \(s)-\(e)/\(sourceData.count)\r\n" +
                "Content-Length: \(sliceLen)\r\n" +
                "Connection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: truncHdr)
            var dummy: [UInt8] = [1, 2, 3, 4, 5, 6, 7, 8]
            safeWriteAll(fd: fd, buffer: &dummy, count: dummy.count)
            // Socket closes here, truncating the stream
            
        case .etagChanged:
            // Fault: Server returns a different ETag mid-download
            let changedHdr = "HTTP/1.1 206 Partial Content\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                "ETag: \"etag-v2-modified-resource\"\r\n" +
                "Content-Range: bytes \(s)-\(e)/\(sourceData.count)\r\n" +
                "Content-Length: \(sliceLen)\r\n" +
                "Connection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: changedHdr)
            let slice = sourceData.subdata(in: Int(s)..<Int(e + 1))
            safeWriteAll(fd: fd, data: slice)
            
        case .normal, .failWith403, .failWith404:
            // Normal 206 partial chunk response
            let resHdr = "HTTP/1.1 206 Partial Content\r\n" +
                "Content-Type: application/octet-stream\r\n" +
                "Content-Disposition: attachment; filename=\"deterministic_fixture.bin\"\r\n" +
                validatorHeaders +
                "Accept-Ranges: bytes\r\n" +
                "Content-Range: bytes \(s)-\(e)/\(sourceData.count)\r\n" +
                "Content-Length: \(sliceLen)\r\n" +
                "Connection: close\r\n\r\n"
            safeWriteAll(fd: fd, string: resHdr)
            let slice = sourceData.subdata(in: Int(s)..<Int(e + 1))
            safeWriteAll(fd: fd, data: slice)
        }
    }
    
    public func stop() {
        isRunning = false
        close(serverFd)
    }
}

// MARK: - LOCAL DETERMINISTIC SOCKS5 PROXY LISTENER
// Listens on a distinct local port and forwards requests to the target HTTP server.
// Logs all received byte ranges and tunnel port requests for deterministic verification.

public struct ChunkRange: Equatable, Sendable, CustomStringConvertible {
    public let start: Int64
    public let end: Int64
    
    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }
    
    public var description: String { "\(start)-\(end)" }
}

public final class LocalSocks5Proxy: @unchecked Sendable {
    public let port: Int
    public let serverFd: Int32
    public let targetHttpPort: Int
    
    private let lock = NSLock()
    private var isRunning = true
    private var _recordedRanges: [ChunkRange] = []
    private var _recordedRequests: [String] = []
    private var _connectionCount: Int = 0
    
    public var connectionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _connectionCount
    }
    
    public var recordedRequests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedRequests
    }
    
    public var recordedRanges: [ChunkRange] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedRanges
    }
    
    public func clearRecordedRanges() {
        lock.lock()
        _recordedRanges.removeAll()
        _recordedRequests.removeAll()
        _connectionCount = 0
        lock.unlock()
    }
    
    public init(targetHttpPort: Int) {
        signal(SIGPIPE, SIG_IGN)
        self.targetHttpPort = targetHttpPort
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(0)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        
        _ = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.getsockname(fd, sa, &len)
            }
        }
        self.port = Int(UInt16(bigEndian: addr.sin_port))
        self.serverFd = fd
        listen(fd, 128)
        
        Thread.detachNewThread { [weak self] in
            self?.runLoop()
        }
    }
    
    private func runLoop() {
        while isRunning {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    accept(serverFd, sa, &clientLen)
                }
            }
            guard clientFd >= 0 else { continue }
            
            var yes: Int32 = 1
            setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
            
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(clientFd: clientFd)
            }
        }
    }
    
    private func handleClient(clientFd: Int32) {
        defer { close(clientFd) }
        
        lock.lock()
        _connectionCount += 1
        lock.unlock()
        
        // 1. SOCKS5 Greeting
        var greet = [UInt8](repeating: 0, count: 256)
        let n1 = Darwin.read(clientFd, &greet, greet.count)
        guard n1 >= 2, greet[0] == 0x05 else { return }
        
        // Reply: Version 5, No Authentication Required
        var reply: [UInt8] = [0x05, 0x00]
        guard safeWriteAll(fd: clientFd, buffer: &reply, count: 2) else { return }
        
        // 2. SOCKS5 Connection Request
        var req = [UInt8](repeating: 0, count: 512)
        let n2 = Darwin.read(clientFd, &req, req.count)
        guard n2 >= 4, req[0] == 0x05, req[1] == 0x01 else { return }
        
        // Connect to target local HTTP fixture server
        let targetFd = socket(AF_INET, SOCK_STREAM, 0)
        guard targetFd >= 0 else { return }
        defer { close(targetFd) }
        
        var yes: Int32 = 1
        setsockopt(targetFd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        
        var targetAddr = sockaddr_in()
        targetAddr.sin_family = sa_family_t(AF_INET)
        targetAddr.sin_port = in_port_t(UInt16(targetHttpPort).bigEndian)
        targetAddr.sin_addr.s_addr = inet_addr("127.0.0.1")
        
        let connRes = withUnsafePointer(to: &targetAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(targetFd, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connRes == 0 else { return }
        
        // Reply SOCKS5 Success
        var okReply: [UInt8] = [0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]
        guard safeWriteAll(fd: clientFd, buffer: &okReply, count: okReply.count) else { return }
        
        // Read initial data from client (HTTP Request Line & Headers)
        var clientBuf = [UInt8](repeating: 0, count: 8192)
        let initialN = Darwin.read(clientFd, &clientBuf, clientBuf.count)
        guard initialN > 0 else { return }
        
        if let httpStr = String(bytes: clientBuf[0..<initialN], encoding: .utf8) {
            let firstLine = httpStr.components(separatedBy: "\r\n").first ?? ""
            self.lock.lock()
            self._recordedRequests.append(firstLine)
            self.lock.unlock()
            
            for line in httpStr.components(separatedBy: "\r\n") {
                if line.lowercased().hasPrefix("range:") {
                    if let rIdx = line.range(of: "bytes=") {
                        let rangePart = String(line[rIdx.upperBound...])
                        let parts = rangePart.components(separatedBy: "-")
                        if parts.count == 2,
                           let s = Int64(parts[0].trimmingCharacters(in: .whitespaces)),
                           let e = Int64(parts[1].trimmingCharacters(in: .whitespaces)) {
                            self.lock.lock()
                            self._recordedRanges.append(ChunkRange(start: s, end: e))
                            self.lock.unlock()
                        }
                    }
                }
            }
        }
        
        // Forward initial request to HTTP server
        guard safeWriteAll(fd: targetFd, buffer: &clientBuf, count: initialN) else { return }
        
        // Forward HTTP response from server back to client
        var targetBuf = [UInt8](repeating: 0, count: 32768)
        while true {
            let n = Darwin.read(targetFd, &targetBuf, targetBuf.count)
            if n <= 0 { break }
            let ok = safeWriteAll(fd: clientFd, buffer: &targetBuf, count: n)
            if !ok { break }
        }
    }
    
    public func stop() {
        isRunning = false
        close(serverFd)
    }
}

// MARK: - SHIELDS INTEGRATION TEST SERVER (REAL LOCAL REQUEST LOGGING)

public final class ShieldsTestHttpServer: @unchecked Sendable {
    public let port: Int
    public let serverFd: Int32
    private var isRunning: Bool = true
    private let lock = NSLock()
    private var _recordedRequests: [String] = []
    
    public var recordedRequests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedRequests
    }
    
    public func recordRequest(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        _recordedRequests.append(path)
    }
    
    public init() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "ShieldsServer", code: 1) }
        
        var opt: Int32 = 1
        Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &opt, socklen_t(MemoryLayout<Int32>.size))
        
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // Ephemeral port assigned by OS
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        
        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            Darwin.close(fd)
            throw NSError(domain: "ShieldsServer", code: 2)
        }
        
        var actualAddr = sockaddr_in()
        var actualLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &actualAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &actualLen)
            }
        }
        self.port = Int(UInt16(bigEndian: actualAddr.sin_port))
        self.serverFd = fd
        
        Darwin.listen(fd, 32)
        startAcceptLoop()
    }
    
    private func startAcceptLoop() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            while let self = self, self.isRunning {
                var clientAddr = sockaddr_in()
                var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFd = withUnsafeMutablePointer(to: &clientAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.accept(self.serverFd, $0, &clientLen)
                    }
                }
                guard clientFd >= 0 else {
                    if !self.isRunning { break }
                    continue
                }
                self.handleClient(clientFd)
            }
        }
    }
    
    private func handleClient(_ clientFd: Int32) {
        defer { Darwin.close(clientFd) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = Darwin.read(clientFd, &buffer, buffer.count)
        guard n > 0 else { return }
        
        let raw = String(decoding: buffer[0..<n], as: UTF8.self)
        let firstLine = raw.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let path = String(parts[1])
        
        self.recordRequest(path)
        
        let responseBody: String
        let contentType: String
        
        switch path {
        case "/index.html":
            contentType = "text/html"
            responseBody = """
            <!DOCTYPE html>
            <html>
            <head>
                <title>Lotus Shields Test</title>
                <style>
                    .content { font-family: sans-serif; }
                    .chat-widget { color: green; }
                </style>
            </head>
            <body>
                <div id="legit-content" class="content">Permitted Application Content</div>
                <div id="ad-banner" class="adsbygoogle" style="height: 50px; width: 250px;">Advertisement Slot</div>
                <div id="chat-widget" class="chat-widget" style="height: 40px; width: 120px;">Support Chat</div>
            </body>
            </html>
            """
        case "/static/app.js":
            contentType = "application/javascript"
            responseBody = "window.appLoaded = true; console.log('app loaded');"
        case "/static/logo.png":
            contentType = "image/png"
            responseBody = "PNG_FIXTURE_BYTES"
        case "/ads/tracker.js":
            contentType = "application/javascript"
            responseBody = "window.trackerLoaded = true;"
        case "/ad-banner/test.png":
            contentType = "image/png"
            responseBody = "AD_PNG_FIXTURE_BYTES"
        default:
            contentType = "text/plain"
            responseBody = "OK"
        }
        
        let headerStr = "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nContent-Length: \(responseBody.utf8.count)\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n"
        safeWriteAll(fd: clientFd, string: headerStr)
        safeWriteAll(fd: clientFd, string: responseBody)
    }
    
    public func stop() {
        isRunning = false
        Darwin.close(serverFd)
    }
}


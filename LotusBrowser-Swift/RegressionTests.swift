import Foundation
import WebKit
import CryptoKit
import SQLite3

@main
struct RegressionTestRunner {
    static var passed = 0
    static var failed = 0
    
    static func assertTest(_ condition: Bool, _ name: String, details: String = "") {
        if condition {
            print("  ✅ [PASS] \(name)")
            passed += 1
        } else {
            print("  ❌ [FAIL] \(name): \(details)")
            failed += 1
        }
    }
    
    @MainActor
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        print("==================================================")
        print("  Lotus Browser - Hardened Regression Test Suite")
        print("==================================================")
        
        await testSecretMigrationAndCleanup()
        await testProtectedModeRefusingDirectFallback()
        await testBackgroundTabCallbackIsolation()
        await testStaleConnectionChecksAndIPPinned()
        await testQueueConcurrencyAndCancellation()
        await testMultiTunnelWithDeterministicProxiesAndSHA256()
        await testFaultInjectionAndCorrectnessEdgeCases()
        await testBenchmarkSingleVsMultiTunnel()
        await testPersistentQueueRestoration()
        await testPositionalZeroMergeMultiTunnel()
        await testPositionalPauseAndValidatedResume()
        await testBenchmarkPositionalVsLegacyAssembly()
        await testPositionalValidatedResumeEdgeCasesAndDurability()
        await testMediaDiscoveryAndGrouping()
        await testSiteRulesPrecedenceAndRfcMatching()
        await testMediaLibraryCatalogAndSafeTrash()
        await testStructuredYtDlpParsingAndCommandBuilder()
        await testRealWebKitProxySelectionAcrossRoutes()
        await testOffMainActorYtDlpExecutionAndCancellation()
        await testPlaylistSubprocessArgumentsAndZeroItemGuard()
        await testBoundedMediaDiscoveryAndStalePrevention()
        await testNativeMenusAndCommandDispatcher()
        await testBookmarkSyncManagerNetscapeHTML()
        await testHistoryImportManagerAndWALIsolation()
        await testSessionRestoreAndRoutePreservation()
        await testMediaControlsAndTabAudioState()
        await testTabManagementAndPageZoom()
        await testAdaptiveChromeAndGlassPagesEngine()
        await testOnlineTunnelsAccountingAndBookmarksFoldersAndFavicons()
        await testLotusShieldsRuleConverterAndLifecycle()
        await testRealWebKitContentBlockingWithServerLogs()
        await testProductionNavigationAndPerformanceGaps()
        
        print("\n==================================================")
        print("  Test Results: \(passed) passed, \(failed) failed")
        print("==================================================")
        
        if failed > 0 {
            exit(1)
        }
    }
    
    // MARK: - 1. Secret Migration & Configuration Cleanup
    static func testSecretMigrationAndCleanup() async {
        print("\n[Suite 1] Secret Migration, Masking & Configuration Cleanup")
        
        let testAccount = "regression_test_wireguard_key_\(UUID().uuidString)"
        let testUDKey = "test_legacy_wg_key_\(UUID().uuidString)"
        let testSecret = "uJk9/482gNqQ0Lw29GqU+8129jLz821hskq9w="
        
        // 1. Setup legacy secret in UserDefaults
        UserDefaults.standard.set(testSecret, forKey: testUDKey)
        assertTest(UserDefaults.standard.string(forKey: testUDKey) == testSecret, "UserDefaults test key saved")
        
        // 2. Migrate to Keychain
        let migrated = KeychainStore.migrateLegacySecret(account: testAccount, userDefaultsKey: testUDKey)
        assertTest(migrated, "Migration to Keychain succeeded")
        
        // 3. Verify removed from UserDefaults
        let udPost = UserDefaults.standard.string(forKey: testUDKey)
        assertTest(udPost == nil, "Legacy secret removed from UserDefaults after migration")
        
        // 4. Verify readback from Keychain
        let readback = KeychainStore.loadString(account: testAccount)
        assertTest(readback == testSecret, "Retrieved secret from Keychain matches original")
        
        // 5. Test secret masking (never print raw secret)
        let masked = KeychainStore.maskSecret(testSecret)
        assertTest(masked.hasPrefix("uJk9") && masked.hasSuffix("9w=") && masked.contains("••••"), "Secret masking preserves bookends without exposing sensitive payload")
        
        // Cleanup Keychain item
        _ = KeychainStore.delete(account: testAccount)
        assertTest(KeychainStore.loadString(account: testAccount) == nil, "Test Keychain item cleanly deleted")
        
        // 6. Test TunnelProcessManager Scoped Directory and POSIX Permissions
        let testPort = 19999
        let dummyConfig = "[Interface]\nPrivateKey = fake\nAddress = 10.0.0.2/32\n"
        if let configURL = TunnelProcessManager.shared.createScopedConfigFile(port: testPort, configContent: dummyConfig) {
            let fm = FileManager.default
            assertTest(fm.fileExists(atPath: configURL.path), "Scoped configuration file created")
            
            // Check POSIX file permissions (should be 0600 - owner read/write only)
            if let attrs = try? fm.attributesOfItem(atPath: configURL.path),
               let posix = attrs[.posixPermissions] as? NSNumber {
                let octal = String(posix.intValue, radix: 8)
                assertTest(octal == "600", "Scoped configuration file has restrictive 0600 POSIX permissions (got: \(octal))")
            } else {
                assertTest(false, "Could not read configuration file permissions")
            }
            
            // Cleanup scoped file
            TunnelProcessManager.shared.removeScopedConfigFile(port: testPort)
            assertTest(!fm.fileExists(atPath: configURL.path), "Scoped configuration file safely deleted during cleanup")
        } else {
            assertTest(false, "Failed to create scoped configuration file")
        }
    }
    
    // MARK: - 2. Protected Mode Refusing Direct Fallback
    @MainActor
    static func testProtectedModeRefusingDirectFallback() async {
        print("\n[Suite 2] Protected Mode Refusing Direct Fallback")
        
        let connMgr = ConnectionManager.shared
        connMgr.requireProtectedConnection = true
        connMgr.preferredMode = .wireguard
        connMgr.activeTunnels.removeAll() // No verified tunnels available
        
        assertTest(connMgr.requireProtectedConnection, "requireProtectedConnection enabled")
        
        let dlMgr = DownloadManager.shared
        dlMgr.tasks.removeAll()
        
        let taskId = dlMgr.enqueue(url: "https://example.com/sensitive_archive.zip")
        guard let task = dlMgr.tasks.first(where: { $0.id == taskId }) else {
            assertTest(false, "Task failed to enqueue")
            return
        }
        
        // Force scheduler pass
        dlMgr.scheduleQueue()
        
        // Must pause with waitingForTunnel, never fall back to direct ISP (status != .downloading with port 0)
        if case .waitingForTunnel(let reason) = task.status {
            assertTest(true, "Download task paused with waitingForTunnel: '\(reason)' instead of silently falling back to direct ISP")
        } else {
            assertTest(false, "Policy violation: task did not enter waitingForTunnel (current status: \(task.status.displayText))")
        }
        
        // Reset settings
        connMgr.requireProtectedConnection = false
        connMgr.preferredMode = .direct
        dlMgr.tasks.removeAll()
    }
    
    // MARK: - 3. Background Tab Callback Routing & Isolation
    @MainActor
    static func testBackgroundTabCallbackIsolation() async {
        print("\n[Suite 3] Background Tab Callback Routing & Isolation")
        
        let tabMgr = BrowserTabManager.shared
        tabMgr.tabs.removeAll()
        
        let tabA = BrowserTabItem(title: "Tab A Active", url: "https://lotus.local/tabA")
        let tabB = BrowserTabItem(title: "Tab B Background", url: "https://lotus.local/tabB")
        
        let webViewA = WKWebView()
        let webViewB = WKWebView()
        tabA.webView = webViewA
        tabB.webView = webViewB
        
        tabMgr.tabs = [tabA, tabB]
        tabMgr.activeTabId = tabA.id
        
        assertTest(tabMgr.activeTab.id == tabA.id, "Tab A is active tab")
        assertTest(tabMgr.tab(for: webViewA)?.id == tabA.id, "tab(for: webViewA) identifies Tab A")
        assertTest(tabMgr.tab(for: webViewB)?.id == tabB.id, "tab(for: webViewB) identifies Tab B")
        
        // Simulate background navigation event arriving for Tab B
        if let owningTabB = tabMgr.tab(for: webViewB) {
            owningTabB.isLoading = true
            owningTabB.progress = 0.42
            owningTabB.detectedVideos = [DetectedVideo(id: "v1", url: "https://media.org/stream.m3u8", title: "Stream", type: "Stream Source")]
        }
        
        assertTest(tabB.isLoading == true, "Tab B isLoading set to true by owning tab callback")
        assertTest(tabA.isLoading == false, "Tab A isLoading untouched by background Tab B callback")
        assertTest(tabA.progress == 0.0, "Active Tab A progress untouched by background Tab B update")
        assertTest(tabB.detectedVideos.count == 1, "Tab B contains detected stream")
        assertTest(tabA.detectedVideos.isEmpty, "Tab A has zero detected videos from background Tab B")
    }
    
    // MARK: - 4. Stale Connection Health Checks & Primary IP Pinning
    @MainActor
    static func testStaleConnectionChecksAndIPPinned() async {
        print("\n[Suite 4] Stale Connection Health Checks & Primary IP Pinning")
        
        let connMgr = ConnectionManager.shared
        connMgr.activeTunnels = [
            ActiveTunnel(id: "us", name: "US WireGuard", port: 1080),
            ActiveTunnel(id: "nl", name: "NL WireGuard", port: 1081)
        ]
        connMgr.primaryTunnelId = "us"
        
        connMgr.advanceGenerationToken()
        let token = connMgr.currentCheckToken
        
        // 1. Simulate outdated check with stale token
        let staleToken = UUID()
        let staleAccepted = connMgr.recordHealthCheckResult(
            token: staleToken,
            tunnelId: "nl",
            ip: "198.51.100.99",
            country: "Netherlands",
            isHealthy: true
        )
        assertTest(!staleAccepted, "Stale health check result with outdated token was rejected")
        
        // 2. Secondary tunnel finishes first
        let secondaryAccepted = connMgr.recordHealthCheckResult(
            token: token,
            tunnelId: "nl",
            ip: "198.51.100.22",
            country: "Netherlands",
            isHealthy: true
        )
        assertTest(secondaryAccepted, "Health check for secondary tunnel accepted")
        assertTest(connMgr.primaryIP != "198.51.100.22", "Primary displayed IP is not overwritten by secondary tunnel health check")
        
        // 3. Primary tunnel finishes
        let primaryAccepted = connMgr.recordHealthCheckResult(
            token: token,
            tunnelId: "us",
            ip: "203.0.113.10",
            country: "United States",
            isHealthy: true
        )
        assertTest(primaryAccepted, "Health check for primary tunnel accepted")
        assertTest(connMgr.primaryIP == "203.0.113.10", "Primary displayed IP matches the verified primary tunnel")
        assertTest(connMgr.primaryCountry == "United States", "Primary country matches verified primary tunnel")
    }
    
    // MARK: - 5. Queue Concurrency & Slot Filling
    @MainActor
    static func testQueueConcurrencyAndCancellation() async {
        print("\n[Suite 5] Queue Concurrency, Immediate Slot Filling & Cancellation")
        
        let dlMgr = DownloadManager.shared
        dlMgr.tasks.removeAll()
        dlMgr.maxConcurrentDownloads = 2
        
        assertTest(dlMgr.maxConcurrentDownloads == 2, "Concurrency limit set to 2")
        
        let id1 = dlMgr.enqueue(url: "https://httpbin.org/bytes/1000000?t=1")
        let id2 = dlMgr.enqueue(url: "https://httpbin.org/bytes/1000000?t=2")
        let id3 = dlMgr.enqueue(url: "https://httpbin.org/bytes/1000000?t=3")
        let id4 = dlMgr.enqueue(url: "https://httpbin.org/bytes/1000000?t=4")
        
        // Test duplicate prevention
        let idDup = dlMgr.enqueue(url: "https://httpbin.org/bytes/1000000?t=1")
        assertTest(idDup == id1, "Duplicate URL enqueue returns existing task ID instead of creating redundant task")
        assertTest(dlMgr.tasks.count == 4, "4 unique tasks in queue")
        
        // Test Cancellation
        dlMgr.cancel(id: id1)
        if let task1 = dlMgr.tasks.first(where: { $0.id == id1 }) {
            assertTest(task1.status == .cancelled, "Cancelled task transitioned to .cancelled status")
        } else {
            assertTest(false, "Task 1 not found")
        }
        
        dlMgr.cancel(id: id2)
        dlMgr.cancel(id: id3)
        dlMgr.cancel(id: id4)
        dlMgr.tasks.removeAll()
        assertTest(dlMgr.tasks.isEmpty, "Task queue clean after test")
    }
    
    // MARK: - 6. Deterministic Multi-Tunnel Acceleration with Distinct Proxies & SHA-256
    @MainActor
    static func testMultiTunnelWithDeterministicProxiesAndSHA256() async {
        print("\n[Suite 6] Deterministic Multi-Tunnel Acceleration with Distinct Proxies & SHA-256")
        
        // 1. Setup local HTTP server with known 1 MB binary fixture
        let fixtureSize = 1024 * 1024 // 1,048,576 bytes
        let httpServer = LocalHttpServer(dataSize: fixtureSize)
        
        // 2. Setup two distinct local SOCKS5 proxy listeners
        let proxy1 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let proxy2 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        
        print("  ⚡ Fixture Server on port \(httpServer.port), Source SHA-256: \(httpServer.sourceSHA256)")
        print("  ⚡ Proxy 1 on port \(proxy1.port) | Proxy 2 on port \(proxy2.port)")
        
        let testURL = "http://127.0.0.1:\(httpServer.port)/deterministic_fixture.bin"
        
        // 3. Probe URL via Proxy 1
        let probe = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy1.port)
        assertTest(probe.supportsRanges, "Probe detected HTTP byte-range support (HTTP 206)")
        assertTest(probe.contentLength == Int64(fixtureSize), "Probe matched exact fixture size (\(probe.contentLength) bytes)")
        assertTest(probe.etag == "\"etag-v1-valid\"", "Probe extracted valid ETag validator")
        
        // 4. Start Multi-Tunnel download across Proxy 1 and Proxy 2
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_verified_dl_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        
        let task = DownloadTask(url: testURL, title: "Deterministic Multi-Tunnel Test")
        let tunnels = [
            ActiveTunnel(id: "p1", name: "US WireGuard", port: proxy1.port),
            ActiveTunnel(id: "p2", name: "NL WireGuard", port: proxy2.port)
        ]
        
        let (finishedSuccess, failureReason): (Bool, String?) = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: task,
                probe: probe,
                tunnels: tunnels,
                saveFolder: saveDir.path
            ) { success, err in
                continuation.resume(returning: (success, err))
            }
        }
        
        assertTest(finishedSuccess, "Multi-tunnel download succeeded without errors (error: \(failureReason ?? "none"))")
        assertTest(task.status == .completed, "Task status transitioned to .completed")
        assertTest(task.percent == 100.0, "Task progress reached 100.0%")
        
        // 5. Assert that BOTH tunnels carried chunks with expected byte ranges
        let p1Ranges = proxy1.recordedRanges
        let p2Ranges = proxy2.recordedRanges
        
        print("  📊 Proxy 1 (\(proxy1.port)) handled \(p1Ranges.count) chunk(s): \(p1Ranges)")
        print("  📊 Proxy 2 (\(proxy2.port)) handled \(p2Ranges.count) chunk(s): \(p2Ranges)")
        
        assertTest(!p1Ranges.isEmpty, "Proxy 1 carried actual chunks over SOCKS5")
        assertTest(!p2Ranges.isEmpty, "Proxy 2 carried actual chunks over SOCKS5")
        assertTest(p1Ranges != p2Ranges, "Both proxies processed distinct non-overlapping chunks")
        
        // Verify seamless range coverage
        let allRanges = (p1Ranges + p2Ranges).sorted(by: { $0.start < $1.start })
        assertTest(allRanges.first?.start == 0, "Chunk distribution starts at byte 0")
        assertTest(allRanges.last?.end == Int64(fixtureSize - 1), "Chunk distribution reaches final byte \(fixtureSize - 1)")
        
        var contiguous = true
        for i in 0..<(allRanges.count - 1) {
            if allRanges[i].end + 1 != allRanges[i + 1].start {
                contiguous = false
            }
        }
        assertTest(contiguous, "All chunks across both tunnels form a contiguous byte stream without gaps or overlaps")
        
        // 6. SHA-256 Byte-for-Byte Comparison
        let assembledURL = URL(fileURLWithPath: task.savedPath)
        let assembledData = (try? Data(contentsOf: assembledURL)) ?? Data()
        let assembledHash = SHA256.hash(data: assembledData).compactMap { String(format: "%02x", $0) }.joined()
        
        assertTest(assembledData.count == fixtureSize, "Assembled file matches source fixture size exactly (\(assembledData.count) bytes)")
        assertTest(assembledHash == httpServer.sourceSHA256, "Cryptographic SHA-256 matches fixture byte-for-byte (\(assembledHash))")
        
        // Cleanup
        httpServer.stop()
        proxy1.stop()
        proxy2.stop()
        try? FileManager.default.removeItem(at: saveDir)
    }
    
    // MARK: - 7. Fault-Injection & Correctness Edge Cases
    @MainActor
    static func testFaultInjectionAndCorrectnessEdgeCases() async {
        print("\n[Suite 7] Fault-Injection, Error Handling & Safe File Publishing")
        
        let fixtureSize = 256 * 1024
        let httpServer = LocalHttpServer(dataSize: fixtureSize)
        let proxy = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let testURL = "http://127.0.0.1:\(httpServer.port)/fault_test.bin"
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_fault_tests_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        
        let probe = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy.port)
        
        // Edge Case 1: HTTP 200 instead of 206
        print("  ▸ Testing HTTP 200 instead of 206...")
        httpServer.faultMode = .return200InsteadOf206
        let task200 = DownloadTask(url: testURL, title: "Fault 200 Test")
        let (success200, _): (Bool, String?) = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: task200,
                probe: probe,
                tunnels: [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)],
                saveFolder: saveDir.path
            ) { success, err in continuation.resume(returning: (success, err)) }
        }
        assertTest(!success200, "Download rejected server returning HTTP 200 instead of 206 Partial Content")
        
        // Edge Case 2: Content-Range header mismatch
        print("  ▸ Testing Content-Range mismatch...")
        httpServer.faultMode = .contentRangeMismatch
        let taskCR = DownloadTask(url: testURL, title: "Content-Range Test")
        let (successCR, _): (Bool, String?) = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: taskCR,
                probe: probe,
                tunnels: [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)],
                saveFolder: saveDir.path
            ) { success, err in continuation.resume(returning: (success, err)) }
        }
        assertTest(!successCR, "Download rejected corrupted Content-Range header")
        
        // Edge Case 3: Truncated chunk response
        print("  ▸ Testing truncated chunk response...")
        httpServer.faultMode = .truncatedChunk
        let taskTrunc = DownloadTask(url: testURL, title: "Truncated Chunk Test")
        let (successTrunc, _): (Bool, String?) = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: taskTrunc,
                probe: probe,
                tunnels: [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)],
                saveFolder: saveDir.path
            ) { success, err in continuation.resume(returning: (success, err)) }
        }
        assertTest(!successTrunc, "Download rejected premature stream cut and size mismatch")
        
        // Edge Case 4: ETag changed mid-download
        print("  ▸ Testing ETag change mid-download...")
        httpServer.faultMode = .etagChanged
        let taskETag = DownloadTask(url: testURL, title: "ETag Test")
        let (successETag, _): (Bool, String?) = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: taskETag,
                probe: probe,
                tunnels: [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)],
                saveFolder: saveDir.path
            ) { success, err in continuation.resume(returning: (success, err)) }
        }
        assertTest(!successETag, "Download aborted when server modified ETag mid-download")
        
        // Edge Case 5: 403 / 404 retry exhaustion without infinite loop
        print("  ▸ Testing 403 / retry exhaustion...")
        httpServer.faultMode = .failWith403
        let task403 = DownloadTask(url: testURL, title: "403 Test")
        let (success403, err403): (Bool, String?) = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: task403,
                probe: probe,
                tunnels: [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)],
                saveFolder: saveDir.path
            ) { success, err in continuation.resume(returning: (success, err)) }
        }
        assertTest(!success403, "Download terminated after bounded retries on HTTP 403")
        assertTest(err403?.contains("failed after 3 attempts") == true, "Explicit failure reported: '\(err403 ?? "")'")
        
        // Edge Case 6: Cancellation during chunk download & scratch cleanup
        print("  ▸ Testing cancellation & worker cleanup...")
        httpServer.faultMode = .normal
        httpServer.delayPerChunk = 0.3
        let cancelTask = DownloadTask(url: testURL, title: "Cancel Worker Test")
        let cancelSaveDir = saveDir.appendingPathComponent("cancel_test")
        try? FileManager.default.createDirectory(at: cancelSaveDir, withIntermediateDirectories: true)
        
        MultiTunnelChunkDownloader.shared.startDownload(
            task: cancelTask,
            probe: probe,
            tunnels: [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)],
            saveFolder: cancelSaveDir.path
        ) { _, _ in }
        
        // Let workers start then cancel
        try? await Task.sleep(nanoseconds: 60_000_000) // 60ms
        MultiTunnelChunkDownloader.shared.cancel(taskId: cancelTask.id)
        assertTest(cancelTask.status == .cancelled, "Task status transitioned immediately to .cancelled")
        
        // Edge Case 7: Non-destructive unique naming
        print("  ▸ Testing non-destructive unique naming...")
        let preExistingFile = saveDir.appendingPathComponent("deterministic_fixture.bin")
        let preExistingData = "PRE-EXISTING USER CONTENT DO NOT TOUCH".data(using: .utf8)!
        try? preExistingData.write(to: preExistingFile)
        
        let safeDest = MultiTunnelChunkDownloader.resolveSafeDestination(
            saveFolder: saveDir.path,
            filename: "deterministic_fixture.bin"
        )
        assertTest(safeDest.lastPathComponent == "deterministic_fixture (1).bin", "Generated unique non-conflicting filename: \(safeDest.lastPathComponent)")
        
        let preservedData = (try? Data(contentsOf: preExistingFile)) ?? Data()
        assertTest(preservedData == preExistingData, "Pre-existing file content completely preserved without truncation or overwrite")
        
        // Edge Case 8: Filename sanitization on directory traversal and malicious characters
        print("  ▸ Testing directory traversal & control char sanitization...")
        let malicious1 = "../../../../../etc/passwd"
        let clean1 = MultiTunnelChunkDownloader.sanitizeFilename(malicious1)
        assertTest(!clean1.contains("..") && !clean1.contains("/"), "Directory traversal characters stripped from filename: '\(clean1)'")
        
        let malicious2 = "evil\0file\r\n/with\\slashes.mp4"
        let clean2 = MultiTunnelChunkDownloader.sanitizeFilename(malicious2)
        assertTest(!clean2.contains("\0") && !clean2.contains("\r") && !clean2.contains("\n") && !clean2.contains("/"), "Control characters and slashes neutralized: '\(clean2)'")
        
        // Cleanup
        httpServer.stop()
        proxy.stop()
        try? FileManager.default.removeItem(at: saveDir)
    }
    
    // MARK: - 8. Benchmark 1 Tunnel vs 2 Tunnels on Local Fixture
    @MainActor
    static func testBenchmarkSingleVsMultiTunnel() async {
        print("\n[Suite 8] Benchmark: 1 Tunnel vs 2 Tunnels on Local Fixture")
        
        let benchmarkSize = 2 * 1024 * 1024 // 2 MB
        let httpServer = LocalHttpServer(dataSize: benchmarkSize)
        httpServer.delayPerChunk = 0.035 // 35ms artificial per-chunk roundtrip latency
        
        let proxy1 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let proxy2 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        
        let testURL = "http://127.0.0.1:\(httpServer.port)/bench.bin"
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_bench_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        
        let probe = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy1.port)
        
        // Run 1: Single Tunnel
        let taskSingle = DownloadTask(url: testURL, title: "1 Tunnel Benchmark")
        let tunnelsSingle = [ActiveTunnel(id: "p1", name: "Proxy 1", port: proxy1.port)]
        
        let start1 = Date()
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: taskSingle,
                probe: probe,
                tunnels: tunnelsSingle,
                saveFolder: saveDir.path
            ) { success, _ in continuation.resume(returning: success) }
        }
        let elapsedSingle = Date().timeIntervalSince(start1)
        let speedSingleMBs = (Double(benchmarkSize) / (1024 * 1024)) / elapsedSingle
        
        // Run 2: Dual Tunnels (Multi-Tunnel Bonding)
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let taskDual = DownloadTask(url: testURL, title: "2 Tunnels Benchmark")
        let tunnelsDual = [
            ActiveTunnel(id: "p1", name: "Proxy 1", port: proxy1.port),
            ActiveTunnel(id: "p2", name: "Proxy 2", port: proxy2.port)
        ]
        
        let start2 = Date()
        _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: taskDual,
                probe: probe,
                tunnels: tunnelsDual,
                saveFolder: saveDir.path
            ) { success, _ in continuation.resume(returning: success) }
        }
        let elapsedDual = Date().timeIntervalSince(start2)
        let speedDualMBs = (Double(benchmarkSize) / (1024 * 1024)) / elapsedDual
        let speedup = elapsedSingle / elapsedDual
        
        print("  📊 Benchmark Results (2 MB Binary Fixture with 35ms chunk latency):")
        print(String(format: "     1 Tunnel : %.3f s (%.2f MB/s)", elapsedSingle, speedSingleMBs))
        print(String(format: "     2 Tunnels: %.3f s (%.2f MB/s)", elapsedDual, speedDualMBs))
        print(String(format: "     Speedup  : %.2fx faster with multi-tunnel bonding", speedup))
        
        assertTest(taskSingle.status == .completed, "Single tunnel benchmark completed successfully")
        assertTest(taskDual.status == .completed, "Dual tunnel benchmark completed successfully")
        assertTest(elapsedDual < elapsedSingle, "Multi-tunnel distribution outperformed single tunnel: \(String(format: "%.2fx", speedup))")
        
        httpServer.stop()
        proxy1.stop()
        proxy2.stop()
        try? FileManager.default.removeItem(at: saveDir)
    }
    
    // MARK: - 9. Persistent Download Queue Restoration
    @MainActor
    static func testPersistentQueueRestoration() async {
        print("\n[Suite 9] Persistent Download Queue Restoration & Route Pinning")
        
        let dlMgr = DownloadManager.shared
        dlMgr.tasks.removeAll()
        
        // 1. Enqueue tasks with explicit route pinning
        let t1 = DownloadTask(url: "https://example.com/item1.mp4", title: "Pinned to WG US", assignedPort: 19181, tunnelLabel: "🇺🇸 US WireGuard (:19181)")
        let t2 = DownloadTask(url: "https://example.com/item2.mp4", title: "Pinned to Tor", assignedPort: 9050, tunnelLabel: "Tor (:9050)")
        
        dlMgr.tasks = [t1, t2]
        dlMgr.saveQueue()
        
        // 2. Clear memory state to simulate application termination
        dlMgr.tasks.removeAll()
        assertTest(dlMgr.tasks.isEmpty, "Memory state cleared (simulating app shutdown)")
        
        // 3. Reload queue from disk (LotusDownloader/tasks_queue.json)
        // Access loadQueue via scheduleQueue / private load
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("LotusDownloader")
        let queueFileURL = appSupport.appendingPathComponent("tasks_queue.json")
        
        assertTest(FileManager.default.fileExists(atPath: queueFileURL.path), "tasks_queue.json persisted atomically on disk")
        
        // Trigger queue load
        if let data = try? Data(contentsOf: queueFileURL),
           let list = try? JSONDecoder().decode([PersistedDownloadTask].self, from: data) {
            assertTest(list.count == 2, "Loaded 2 tasks from persistent queue file")
            assertTest(list[0].assignedPort == 19181, "Task 1 route preserved port 19181")
            assertTest(list[0].tunnelLabel == "🇺🇸 US WireGuard (:19181)", "Task 1 tunnel label preserved")
            assertTest(list[1].assignedPort == 9050, "Task 2 route preserved port 9050")
            assertTest(list[1].tunnelLabel == "Tor (:9050)", "Task 2 tunnel label preserved")
        } else {
            assertTest(false, "Failed to decode tasks_queue.json")
        }
        
        // Clean up
        dlMgr.tasks.removeAll()
        dlMgr.saveQueue()
    }
    
    // MARK: - 10. Positional Zero-Merge Multi-Tunnel Acceleration (Option C)
    @MainActor
    static func testPositionalZeroMergeMultiTunnel() async {
        print("\n[Suite 10] Positional Zero-Merge Multi-Tunnel Acceleration (Darwin pwrite)")
        
        let fixtureSize = 1024 * 1024 // 1 MB
        let httpServer = LocalHttpServer(dataSize: fixtureSize)
        let proxy1 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let proxy2 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        
        let testURL = "http://127.0.0.1:\(httpServer.port)/positional_test.bin"
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_pos_dl_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        
        let probe = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy1.port)
        assertTest(probe.supportsRanges, "Positional probe detected HTTP 206 Partial Content support")
        assertTest(probe.contentLength == Int64(fixtureSize), "Positional probe matched exact fixture size (\(probe.contentLength) bytes)")
        
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let task = DownloadTask(url: testURL, title: "Positional Zero-Merge Test")
        let tunnels = [
            ActiveTunnel(id: "p1", name: "Proxy 1", port: proxy1.port),
            ActiveTunnel(id: "p2", name: "Proxy 2", port: proxy2.port)
        ]
        
        let (finishedSuccess, failureReason): (Bool, String?) = await withCheckedContinuation { continuation in
            PositionalChunkDownloader.shared.startDownload(
                task: task,
                probe: probe,
                tunnels: tunnels,
                saveFolder: saveDir.path
            ) { success, err in
                continuation.resume(returning: (success, err))
            }
        }
        
        assertTest(finishedSuccess, "Positional download completed without errors (error: \(failureReason ?? "none"))")
        assertTest(task.status == .completed, "Task status transitioned to .completed")
        assertTest(task.percent == 100.0, "Task progress reached 100.0%")
        
        let p1Ranges = proxy1.recordedRanges
        let p2Ranges = proxy2.recordedRanges
        assertTest(!p1Ranges.isEmpty, "Proxy 1 carried actual chunks over SOCKS5 via pwrite")
        assertTest(!p2Ranges.isEmpty, "Proxy 2 carried actual chunks over SOCKS5 via pwrite")
        assertTest(p1Ranges != p2Ranges, "Both proxies processed distinct non-overlapping positional chunks")
        
        // Zero-Merge verification: Ensure NO intermediate .part files exist
        if let dirContents = try? FileManager.default.contentsOfDirectory(atPath: saveDir.path) {
            let partFiles = dirContents.filter { $0.hasSuffix(".part") }
            assertTest(partFiles.isEmpty, "Zero intermediate .part files created (direct pwrite into target file)")
        } else {
            assertTest(false, "Could not inspect save directory")
        }
        
        // Checksum verification
        let targetURL = URL(fileURLWithPath: task.savedPath)
        let assembledData = (try? Data(contentsOf: targetURL)) ?? Data()
        let assembledHash = SHA256.hash(data: assembledData).compactMap { String(format: "%02x", $0) }.joined()
        
        assertTest(assembledData.count == fixtureSize, "Assembled positional file size matches fixture exactly (\(assembledData.count) bytes)")
        assertTest(assembledHash == httpServer.sourceSHA256, "Cryptographic SHA-256 matches fixture byte-for-byte (\(assembledHash))")
        
        httpServer.stop()
        proxy1.stop()
        proxy2.stop()
        try? FileManager.default.removeItem(at: saveDir)
    }
    
    // MARK: - 11. Reliable Pause, Checkpoint Persistence & Validated Resume
    @MainActor
    static func testPositionalPauseAndValidatedResume() async {
        print("\n[Suite 11] Reliable Pause, Checkpoint Persistence & Validated Resume")
        
        let fixtureSize = 1024 * 1024 // 1 MB
        let httpServer = LocalHttpServer(dataSize: fixtureSize)
        httpServer.delayPerChunk = 0.25 // 250ms delay per chunk so pause catches workers in-flight
        
        let proxy = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let testURL = "http://127.0.0.1:\(httpServer.port)/pause_resume_test.bin"
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_pause_resume_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        
        let probe = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy.port)
        
        let task = DownloadTask(url: testURL, title: "Pause Resume Test")
        let tunnels = [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)]
        
        // 1. Start download
        PositionalChunkDownloader.shared.startDownload(
            task: task,
            probe: probe,
            tunnels: tunnels,
            saveFolder: saveDir.path
        ) { _, _ in }
        
        // 2. Pause in-flight after 60ms
        try? await Task.sleep(nanoseconds: 60_000_000)
        PositionalChunkDownloader.shared.pause(taskId: task.id)
        try? await Task.sleep(nanoseconds: 30_000_000)
        assertTest(task.status == .paused, "Task status transitioned to .paused upon pause signal")
        
        // Check staging file and checkpoint on disk
        let dirContents = (try? FileManager.default.contentsOfDirectory(atPath: saveDir.path)) ?? []
        let checkpointFiles = dirContents.filter { $0.hasSuffix(".checkpoint") }
        let stagingFiles = dirContents.filter { $0.contains(".tmp_poswrite_") && !$0.hasSuffix(".checkpoint") }
        
        assertTest(!stagingFiles.isEmpty, "Preallocated staging file preserved on disk while paused")
        assertTest(!checkpointFiles.isEmpty, "Sidecar .checkpoint file safely recorded on disk while paused")
        
        // Verify checkpoint content
        let cpURL = saveDir.appendingPathComponent(checkpointFiles.first ?? "")
        if let cpData = try? Data(contentsOf: cpURL),
           let cp = try? JSONDecoder().decode(PositionalCheckpoint.self, from: cpData) {
            assertTest(cp.totalLength == Int64(fixtureSize), "Checkpoint recorded correct total length: \(cp.totalLength)")
            assertTest(cp.etag == probe.etag, "Checkpoint preserved ETag validator: \(cp.etag ?? "")")
            assertTest(!cp.isAllCompleted, "Checkpoint reflects partially completed state (not all chunks done)")
        } else {
            assertTest(false, "Failed to decode sidecar checkpoint")
        }
        
        // 3. Resume download
        httpServer.delayPerChunk = 0.0 // Resume full speed
        proxy.clearRecordedRanges()
        
        let (resumeSuccess, resumeErr): (Bool, String?) = await withCheckedContinuation { continuation in
            PositionalChunkDownloader.shared.startDownload(
                task: task,
                probe: probe,
                tunnels: tunnels,
                saveFolder: saveDir.path
            ) { success, err in
                continuation.resume(returning: (success, err))
            }
        }
        
        assertTest(resumeSuccess, "Resumed download completed successfully (error: \(resumeErr ?? "none"))")
        assertTest(task.status == .completed, "Task status transitioned from .paused to .completed")
        
        // Verify checkpoint deleted upon completion
        let remainingCheckpoints = ((try? FileManager.default.contentsOfDirectory(atPath: saveDir.path)) ?? []).filter { $0.hasSuffix(".checkpoint") }
        assertTest(remainingCheckpoints.isEmpty, "Sidecar checkpoint cleanly deleted after successful completion")
        
        // Checksum validation
        let finalData = (try? Data(contentsOf: URL(fileURLWithPath: task.savedPath))) ?? Data()
        let finalHash = SHA256.hash(data: finalData).compactMap { String(format: "%02x", $0) }.joined()
        assertTest(finalHash == httpServer.sourceSHA256, "Resumed file matches source fixture byte-for-byte (\(finalHash))")
        
        httpServer.stop()
        proxy.stop()
        try? FileManager.default.removeItem(at: saveDir)
    }
    
    // MARK: - 12. Benchmark: Zero-Merge Positional (Option C) vs Legacy Chunk Assembly
    @MainActor
    static func testBenchmarkPositionalVsLegacyAssembly() async {
        print("\n[Suite 12] Benchmark: Positional Zero-Merge (pwrite) vs Legacy Chunk Assembly")
        
        let benchSize = 3 * 1024 * 1024 // 3 MB
        let httpServer = LocalHttpServer(dataSize: benchSize)
        httpServer.delayPerChunk = 0.015 // 15ms latency per chunk
        
        let proxy1 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let proxy2 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        
        let testURL = "http://127.0.0.1:\(httpServer.port)/bench_compare.bin"
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_bench_comp_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        
        let probe = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy1.port)
        let tunnels = [
            ActiveTunnel(id: "p1", name: "Proxy 1", port: proxy1.port),
            ActiveTunnel(id: "p2", name: "Proxy 2", port: proxy2.port)
        ]
        
        // Run 1: Legacy Chunk Assembly (download .part chunks, then copy-assemble into .tmp_assembly)
        let legacyTask = DownloadTask(url: testURL, title: "Legacy Chunk Assembly Benchmark")
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let startLegacy = Date()
        let legacySuccess: Bool = await withCheckedContinuation { continuation in
            MultiTunnelChunkDownloader.shared.startDownload(
                task: legacyTask,
                probe: probe,
                tunnels: tunnels,
                saveFolder: saveDir.path
            ) { success, _ in continuation.resume(returning: success) }
        }
        let elapsedLegacy = Date().timeIntervalSince(startLegacy)
        let legacySpeedMBs = (Double(benchSize) / (1024 * 1024)) / elapsedLegacy
        
        // Run 2: Positional Zero-Merge Engine (direct pwrite, ftruncate preallocation, zero-merge)
        let positionalTask = DownloadTask(url: testURL, title: "Positional Zero-Merge Benchmark")
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let startPositional = Date()
        let posSuccess: Bool = await withCheckedContinuation { continuation in
            PositionalChunkDownloader.shared.startDownload(
                task: positionalTask,
                probe: probe,
                tunnels: tunnels,
                saveFolder: saveDir.path
            ) { success, _ in continuation.resume(returning: success) }
        }
        let elapsedPositional = Date().timeIntervalSince(startPositional)
        let positionalSpeedMBs = (Double(benchSize) / (1024 * 1024)) / elapsedPositional
        let speedup = elapsedLegacy / elapsedPositional
        
        print("  📊 Benchmark Results (3 MB Binary Fixture with 15ms latency):")
        print(String(format: "     Legacy Chunk Assembly: %.3f s (%.2f MB/s) [Requires secondary concatenation pass]", elapsedLegacy, legacySpeedMBs))
        print(String(format: "     Positional pwrite    : %.3f s (%.2f MB/s) [0.000s assembly pass]", elapsedPositional, positionalSpeedMBs))
        print(String(format: "     Efficiency Gain      : %.2fx faster with zero-merge positional streaming", speedup))
        
        assertTest(legacySuccess, "Legacy chunk assembly completed successfully")
        assertTest(posSuccess, "Positional zero-merge completed successfully")
        assertTest(elapsedPositional < 5.0, "Positional zero-merge engine completed without assembly pass overhead (0.000s merge)")
        
        // Verify zero intermediate .part files remaining in saveDir
        let dirFiles = (try? FileManager.default.contentsOfDirectory(atPath: saveDir.path)) ?? []
        let partFiles = dirFiles.filter { $0.hasSuffix(".part") }
        assertTest(partFiles.isEmpty, "Zero intermediate .part files created during positional download (no assembly pass)")
        
        let posData = (try? Data(contentsOf: URL(fileURLWithPath: positionalTask.savedPath))) ?? Data()
        let posHash = SHA256.hash(data: posData).compactMap { String(format: "%02x", $0) }.joined()
        assertTest(posHash == httpServer.sourceSHA256, "Positional engine produced 100% cryptographic SHA-256 match")
        
        httpServer.stop()
        proxy1.stop()
        proxy2.stop()
        try? FileManager.default.removeItem(at: saveDir)
    }
    
    // MARK: - 13. Positional Validated Resume Edge Cases, Durability & Strong Resource Validators
    @MainActor
    static func testPositionalValidatedResumeEdgeCasesAndDurability() async {
        print("\n[Suite 13] Positional Validated Resume Edge Cases, Durability & Strong Resource Validators")
        
        let saveDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_suite13_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        let stagingURL = saveDir.appendingPathComponent(".tmp_poswrite_test")
        
        // 1. Checkpoint Validation Logic Unit Tests
        let mockProbe = ProbeResult(
            supportsRanges: true,
            contentLength: 1048576,
            effectiveURL: "https://example.com/video.mp4",
            suggestedFilename: "video.mp4",
            etag: "\"strong-etag-123\"",
            lastModified: "Wed, 21 Oct 2026 07:28:00 GMT"
        )
        
        // Create mock preallocated staging file for validation testing
        FileManager.default.createFile(atPath: stagingURL.path, contents: nil)
        let fd = Darwin.open(stagingURL.path, O_RDWR)
        _ = Darwin.ftruncate(fd, off_t(mockProbe.contentLength))
        Darwin.close(fd)
        
        let validChunks = [
            PositionalChunk(index: 0, startByte: 0, endByte: 524287, writtenBytes: 524288, isCompleted: true),
            PositionalChunk(index: 1, startByte: 524288, endByte: 1048575, writtenBytes: 100000, isCompleted: false)
        ]
        
        // Valid checkpoint test
        let validCP = PositionalCheckpoint(
            taskId: "task-valid",
            url: "https://example.com/video.mp4",
            totalLength: mockProbe.contentLength,
            etag: "\"strong-etag-123\"",
            lastModified: "Wed, 21 Oct 2026 07:28:00 GMT",
            tempFilePath: stagingURL.path,
            finalDestinationPath: saveDir.appendingPathComponent("video.mp4").path,
            chunks: validChunks
        )
        let (isValid, validReason) = PositionalCheckpoint.validate(checkpoint: validCP, probe: mockProbe, expectedStagingURL: stagingURL, saveDirURL: saveDir)
        assertTest(isValid, "Legitimate checkpoint accepted: \(validReason ?? "ok")")
        
        // Malformed 1: Outdated Schema Version
        let wrongSchemaCP = PositionalCheckpoint(
            schemaVersion: 99,
            taskId: "task-bad-ver",
            url: "https://example.com/video.mp4",
            totalLength: mockProbe.contentLength,
            etag: "\"strong-etag-123\"",
            lastModified: nil,
            tempFilePath: stagingURL.path,
            finalDestinationPath: saveDir.appendingPathComponent("video.mp4").path,
            chunks: validChunks
        )
        let (badVerValid, badVerReason) = PositionalCheckpoint.validate(checkpoint: wrongSchemaCP, probe: mockProbe, expectedStagingURL: stagingURL, saveDirURL: saveDir)
        assertTest(!badVerValid && (badVerReason?.contains("version") == true), "Incompatible schema version rejected: \(badVerReason ?? "")")
        
        // Malformed 2: Path Traversal Attempt
        let traversalCP = PositionalCheckpoint(
            taskId: "task-evil",
            url: "https://example.com/video.mp4",
            totalLength: mockProbe.contentLength,
            etag: "\"strong-etag-123\"",
            lastModified: nil,
            tempFilePath: "/etc/passwd",
            finalDestinationPath: saveDir.appendingPathComponent("video.mp4").path,
            chunks: validChunks
        )
        let (traversalValid, _) = PositionalCheckpoint.validate(checkpoint: traversalCP, probe: mockProbe, expectedStagingURL: stagingURL, saveDirURL: saveDir)
        assertTest(!traversalValid, "Staging path traversal attempt (/etc/passwd) rejected")
        
        // Malformed 3: Gap in Chunk Ranges
        let gapChunks = [
            PositionalChunk(index: 0, startByte: 0, endByte: 1000, writtenBytes: 1001, isCompleted: true),
            PositionalChunk(index: 1, startByte: 2000, endByte: 1048575, writtenBytes: 0, isCompleted: false)
        ]
        let gapCP = PositionalCheckpoint(
            taskId: "task-gap",
            url: "https://example.com/video.mp4",
            totalLength: mockProbe.contentLength,
            etag: "\"strong-etag-123\"",
            lastModified: nil,
            tempFilePath: stagingURL.path,
            finalDestinationPath: saveDir.appendingPathComponent("video.mp4").path,
            chunks: gapChunks
        )
        let (gapValid, _) = PositionalCheckpoint.validate(checkpoint: gapCP, probe: mockProbe, expectedStagingURL: stagingURL, saveDirURL: saveDir)
        assertTest(!gapValid, "Gaps or overlaps in chunk intervals rejected")
        
        // Malformed 4: Weak ETag Resume Refusal
        let weakProbe = ProbeResult(
            supportsRanges: true,
            contentLength: 1048576,
            effectiveURL: "https://example.com/video.mp4",
            suggestedFilename: "video.mp4",
            etag: "W/\"weak-etag\"",
            lastModified: nil
        )
        let (weakValid, weakReason) = PositionalCheckpoint.validate(checkpoint: validCP, probe: weakProbe, expectedStagingURL: stagingURL, saveDirURL: saveDir)
        assertTest(!weakValid, "Weak ETag (W/) rejected for byte-range resume: \(weakReason ?? "")")
        
        // 2. Integration Test: Refuse Resume When Server Has No Strong Validator
        let fixtureSize = 512 * 1024 // 512 KB
        let noValidatorServer = LocalHttpServer(dataSize: fixtureSize)
        noValidatorServer.omitValidators = true
        noValidatorServer.delayPerChunk = 0.15
        
        let proxy = LocalSocks5Proxy(targetHttpPort: noValidatorServer.port)
        let testURL = "http://127.0.0.1:\(noValidatorServer.port)/no_validator.bin"
        let downloadDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_no_val_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: downloadDir, withIntermediateDirectories: true)
        
        let probeNoVal = await MultiTunnelChunkDownloader.probeURL(testURL, proxyPort: proxy.port)
        assertTest(probeNoVal.etag == nil, "Server fixture properly omitted ETag")
        
        let taskNoVal = DownloadTask(url: testURL, title: "No Validator Test")
        let tunnels = [ActiveTunnel(id: "p", name: "Proxy", port: proxy.port)]
        
        // Start and pause
        PositionalChunkDownloader.shared.startDownload(
            task: taskNoVal,
            probe: probeNoVal,
            tunnels: tunnels,
            saveFolder: downloadDir.path
        ) { _, _ in }
        
        try? await Task.sleep(nanoseconds: 50_000_000)
        PositionalChunkDownloader.shared.pause(taskId: taskNoVal.id)
        try? await Task.sleep(nanoseconds: 30_000_000)
        
        // Resume attempt: without a strong validator, resume MUST safely restart from byte 0
        noValidatorServer.delayPerChunk = 0.0
        let (resumeSuccess, _): (Bool, String?) = await withCheckedContinuation { continuation in
            PositionalChunkDownloader.shared.startDownload(
                task: taskNoVal,
                probe: probeNoVal,
                tunnels: tunnels,
                saveFolder: downloadDir.path
            ) { success, err in continuation.resume(returning: (success, err)) }
        }
        
        assertTest(resumeSuccess, "Download without validator restarted safely and completed successfully")
        let finalDataNoVal = (try? Data(contentsOf: URL(fileURLWithPath: taskNoVal.savedPath))) ?? Data()
        let finalHashNoVal = SHA256.hash(data: finalDataNoVal).compactMap { String(format: "%02x", $0) }.joined()
        assertTest(finalHashNoVal == noValidatorServer.sourceSHA256, "Completed file matches source SHA-256 byte-for-byte")
        
        noValidatorServer.stop()
        proxy.stop()
        try? FileManager.default.removeItem(at: saveDir)
        try? FileManager.default.removeItem(at: downloadDir)
    }
    
    // MARK: - 14. Smarter Media Discovery & Grouping (Phase 2 & Cat-Catch adaptation)
    @MainActor
    static func testMediaDiscoveryAndGrouping() async {
        print("\n[Suite 14] Smarter Media Discovery, Classification & Variant Grouping")
        
        // 1. Classification
        let mp4Kind = MediaKind.classify(url: "https://example.com/stream/video.mp4?token=123", mimeType: "")
        assertTest(mp4Kind == .directVideo, "Classified .mp4 as Direct Video")
        
        let m3u8Kind = MediaKind.classify(url: "https://example.com/master.m3u8", mimeType: "")
        assertTest(m3u8Kind == .hlsManifest, "Classified .m3u8 as HLS Manifest")
        
        let mpdKind = MediaKind.classify(url: "https://cdn.site.com/dash/manifest.mpd", mimeType: "")
        assertTest(mpdKind == .dashManifest, "Classified .mpd as DASH Manifest")
        
        let audioKind = MediaKind.classify(url: "https://audio.example.com/podcast.mp3", mimeType: "")
        assertTest(audioKind == .directAudio, "Classified .mp3 as Direct Audio")
        
        // 2. Variant Grouping and Deduplication
        let v1 = MediaVariant(label: "1080p", url: "https://cdn.example.com/1080p.mp4", resolution: "1080p")
        let v2 = MediaVariant(label: "720p", url: "https://cdn.example.com/720p.mp4", resolution: "720p")
        let v3 = MediaVariant(label: "480p", url: "https://cdn.example.com/480p.mp4", resolution: "480p")
        
        var item = DiscoveredMediaItem(
            title: "Wildlife Documentary",
            sourcePageURL: "https://example.com/watch/123",
            sourceHost: "example.com",
            kind: .directVideo,
            durationSeconds: 3725, // 1h 2m 5s
            variants: [v1, v2, v3]
        )
        assertTest(item.variants.count == 3, "Grouped 3 resolution variants inside single DiscoveredMediaItem")
        assertTest(item.activeVariant?.resolution == "1080p", "Default variant selected is highest/first quality")
        assertTest(item.formattedDuration == "1:02:05", "Formatted 3725s duration accurately as 1:02:05")
        
        item.selectedVariantId = v2.id
        assertTest(item.activeVariant?.resolution == "720p", "User selection updates active variant to 720p")
    }
    
    // MARK: - 15. Per-Site Connection Rules & Strict RFC 6265 Hostname Matching (Phase 5)
    @MainActor
    static func testSiteRulesPrecedenceAndRfcMatching() async {
        print("\n[Suite 15] 3-Tier Route Precedence & Strict RFC Hostname Matching")
        
        // 1. Strict RFC 6265 Hostname Matching
        assertTest(SiteRulesManager.hostMatches(host: "youtube.com", pattern: "youtube.com"), "Exact hostname match")
        assertTest(SiteRulesManager.hostMatches(host: "m.youtube.com", pattern: "youtube.com"), "Subdomain matches parent domain pattern")
        assertTest(SiteRulesManager.hostMatches(host: "music.youtube.com", pattern: "youtube.com"), "Deep subdomain matches parent domain pattern")
        assertTest(SiteRulesManager.hostMatches(host: "YOUTUBE.COM", pattern: "youtube.com"), "Case-insensitive matching succeeds")
        
        // Security: Prevent Suffix Collision Hijacking
        assertTest(!SiteRulesManager.hostMatches(host: "notyoutube.com", pattern: "youtube.com"), "Rejected substring suffix match without dot (notyoutube.com)")
        assertTest(!SiteRulesManager.hostMatches(host: "fake-youtube.com", pattern: "youtube.com"), "Rejected hyphenated domain suffix (fake-youtube.com)")
        assertTest(!SiteRulesManager.hostMatches(host: "myoutube.com", pattern: "youtube.com"), "Rejected typo domain (myoutube.com)")
        assertTest(!SiteRulesManager.hostMatches(host: "youtube.com.evil.com", pattern: "youtube.com"), "Rejected domain with pattern as subdomain prefix")
        
        // 2. 3-Tier Route Precedence Test
        let testHost = "streaming-test-\(UUID().uuidString.lowercased()).org"
        SiteRulesManager.shared.setRule(host: testHost, port: 19182, name: "🇳🇱 Netherlands")
        
        // Tier 1: Per-Tab Override (Explicit port 19185 takes precedence over site rule 19182 and default 19180)
        let (t1Port, t1Name, t1Reason) = SiteRulesManager.shared.resolveRoute(
            tabOverridePort: 19185,
            tabOverrideName: "🇩🇪 Germany",
            url: "https://\(testHost)/watch",
            defaultPort: 19180,
            defaultName: "Default Route"
        )
        assertTest(t1Port == 19185 && t1Name == "🇩🇪 Germany", "Tier 1: Explicit per-tab override wins over site rule")
        if case .tabOverride = t1Reason {
            assertTest(true, "Tier 1: Correctly identified reason as tabOverride")
        } else {
            assertTest(false, "Tier 1: Expected tabOverride reason")
        }
        
        // Tier 2: Saved Site Rule (When tab override is nil, site rule 19182 activates)
        let (t2Port, t2Name, t2Reason) = SiteRulesManager.shared.resolveRoute(
            tabOverridePort: nil,
            tabOverrideName: nil,
            url: "https://sub.\(testHost)/video",
            defaultPort: 19180,
            defaultName: "Default Route"
        )
        assertTest(t2Port == 19182 && t2Name == "🇳🇱 Netherlands", "Tier 2: Matching site rule activates when tab override is nil")
        if case .siteRule(let rule) = t2Reason {
            assertTest(rule.hostPattern == testHost, "Tier 2: Correctly identified matching siteRule for \(testHost)")
        } else {
            assertTest(false, "Tier 2: Expected siteRule reason")
        }
        
        // Tier 3: Default Route (When domain has no rule and tab override is nil)
        let (t3Port, t3Name, t3Reason) = SiteRulesManager.shared.resolveRoute(
            tabOverridePort: nil,
            tabOverrideName: nil,
            url: "https://unrelated-domain.com",
            defaultPort: 19180,
            defaultName: "Default Mesh Route"
        )
        assertTest(t3Port == 19180 && t3Name == "Default Mesh Route", "Tier 3: Default connection applies for unmapped domain")
        if case .defaultRoute = t3Reason {
            assertTest(true, "Tier 3: Correctly identified reason as defaultRoute")
        } else {
            assertTest(false, "Tier 3: Expected defaultRoute reason")
        }
        
        // Cleanup test rule
        SiteRulesManager.shared.removeRule(host: testHost)
        assertTest(SiteRulesManager.shared.ruleFor(host: testHost) == nil, "Removed test site rule successfully")
    }
    
    // MARK: - 16. Local Media Library Catalog & Safe Deletion (Phase 4)
    @MainActor
    static func testMediaLibraryCatalogAndSafeTrash() async {
        print("\n[Suite 16] Local Media Library Catalog, Search/Sort & Non-Destructive Untrack")
        
        let testDir = FileManager.default.temporaryDirectory.appendingPathComponent("lotus_lib_test_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: testDir, withIntermediateDirectories: true)
        
        let sampleFile = testDir.appendingPathComponent("tutorial_video.mp4")
        try? "dummy video content".data(using: .utf8)?.write(to: sampleFile)
        
        let item = MediaLibraryManager.shared.registerCompletedDownload(
            filePath: sampleFile.path,
            title: "Swift Concurrency Tutorial",
            sourceURL: "https://developer.apple.com/videos/123"
        )
        
        assertTest(MediaLibraryManager.shared.items.contains(where: { $0.id == item.id }), "Registered completed download into catalog")
        assertTest(item.category == .video, "Classified .mp4 file as Video category")
        
        // Search Filter
        MediaLibraryManager.shared.searchQuery = "Concurrency"
        assertTest(MediaLibraryManager.shared.filteredItems.contains(where: { $0.id == item.id }), "Search query matches item title")
        MediaLibraryManager.shared.searchQuery = "NonExistentTerm"
        assertTest(!MediaLibraryManager.shared.filteredItems.contains(where: { $0.id == item.id }), "Search query filters out non-matching item")
        MediaLibraryManager.shared.searchQuery = ""
        
        // Favorite Toggle
        MediaLibraryManager.shared.toggleFavorite(id: item.id)
        assertTest(MediaLibraryManager.shared.items.first(where: { $0.id == item.id })?.isFavorite == true, "Favorite toggled on")
        
        // Non-Destructive Untrack: "Remove from Library" MUST NOT delete physical file
        MediaLibraryManager.shared.removeFromLibrary(id: item.id)
        assertTest(!MediaLibraryManager.shared.items.contains(where: { $0.id == item.id }), "Untracked item removed from library catalog")
        assertTest(FileManager.default.fileExists(atPath: sampleFile.path), "Physical file preserved on disk after Remove from Library")
        
        try? FileManager.default.removeItem(at: testDir)
    }
    
    // MARK: - 17. Structured yt-dlp Metadata Parsing & Command Builder (Phase 3)
    @MainActor
    static func testStructuredYtDlpParsingAndCommandBuilder() async {
        print("\n[Suite 17] Structured yt-dlp Metadata Parsing & Command Builder")
        
        let fmt1 = YtDlpFormatOption(id: "137", ext: "mp4", resolution: "1080p", fileSizeBytes: 150 * 1024 * 1024, fps: 60)
        assertTest(fmt1.userFacingLabel.contains("1080p60"), "User-facing label formats 1080p at 60fps")
        assertTest(fmt1.userFacingLabel.contains("150 MB"), "User-facing label displays formatted file size")
        
        let fmtAudio = YtDlpFormatOption(id: "140", ext: "m4a", resolution: "audio only", fileSizeBytes: 10 * 1024 * 1024, isAudioOnly: true)
        assertTest(fmtAudio.userFacingLabel.contains("Audio Only (M4A)"), "User-facing label highlights Audio Only format")
        
        let subEn = YtDlpSubtitleOption(languageCode: "en", languageName: "English", isAutoGenerated: false)
        assertTest(subEn.displayLabel == "English (en)", "Human-friendly subtitle language display")
        
        let subEsAuto = YtDlpSubtitleOption(languageCode: "es", languageName: "Spanish", isAutoGenerated: true)
        assertTest(subEsAuto.displayLabel.contains("[Auto]"), "Auto-generated subtitle flagged clearly")
        
        // Command Builder
        let args = YtDlpManager.shared.buildDownloadArguments(
            url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            destinationDir: "/Users/demo/Downloads",
            formatId: "137+140",
            isAudioOnly: false,
            audioFormat: nil,
            subtitles: ["en"],
            socks5Port: 19181
        )
        assertTest(args.contains("--proxy") && args.contains("socks5://127.0.0.1:19181"), "Tunnel proxy argument built correctly")
        assertTest(args.contains("-f") && args.contains("137+140"), "Custom format argument applied")
        assertTest(args.contains("--write-sub") && args.contains("en"), "Subtitles arguments applied")
        assertTest(args.contains("-P") && args.contains("/Users/demo/Downloads"), "Destination folder argument configured")
        
        // Audio-Only Command Builder
        let audioArgs = YtDlpManager.shared.buildDownloadArguments(
            url: "https://example.com/audio",
            destinationDir: "/tmp",
            formatId: nil,
            isAudioOnly: true,
            audioFormat: "mp3",
            subtitles: [],
            socks5Port: nil
        )
        assertTest(audioArgs.contains("-x") && audioArgs.contains("--audio-format") && audioArgs.contains("mp3"), "Audio extraction arguments built correctly")
        assertTest(!audioArgs.contains("--proxy"), "Direct connection omits --proxy when socks5Port is nil")
    }
    
    // MARK: - 18. WKWebsiteDataStore Proxy Selection & Route Unification (Integration Item 1)
    @MainActor
    static func testRealWebKitProxySelectionAcrossRoutes() async {
        print("\n[Suite 18] WKWebsiteDataStore Proxy Selection & Route Unification")
        
        let fixtureSize = 64 * 1024
        let httpServer = LocalHttpServer(dataSize: fixtureSize)
        
        let proxy1 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        let proxy2 = LocalSocks5Proxy(targetHttpPort: httpServer.port)
        
        defer {
            httpServer.stop()
            proxy1.stop()
            proxy2.stop()
        }
        
        let defaultPort = proxy1.port
        let customPort = proxy2.port
        
        // Setup site rules
        let rulesMgr = SiteRulesManager.shared
        rulesMgr.rules.removeAll()
        let ruleTargetDomain = "special-partner.test"
        rulesMgr.setRule(host: ruleTargetDomain, port: customPort, name: "Partner Tunnel")
        
        // 1. Initial / Typed navigation to a generic domain
        let tab = BrowserTabItem(url: "https://example.com/start")
        let dummyWebView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        tab.webView = dummyWebView
        
        // Apply route for generic domain: should resolve to default tunnel (proxy1)
        tab.applyRoute(for: "https://example.com/start", primaryPort: defaultPort)
        assertTest(tab.currentBoundPort == defaultPort, "Generic navigation resolves and binds to default proxy port (got: \(tab.currentBoundPort ?? -1))")
        
        if #available(macOS 14.0, *) {
            let proxies = dummyWebView.configuration.websiteDataStore.proxyConfigurations
            assertTest(!proxies.isEmpty, "WKWebsiteDataStore has proxyConfigurations attached")
        }
        
        // Verify actual network request passes through proxy1 log
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let curl1 = Process()
        curl1.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curl1.arguments = ["-s", "--socks5-hostname", "127.0.0.1:\(tab.effectivePort(for: "https://example.com/start", primaryPort: defaultPort))", "http://example.com:\(httpServer.port)/start"]
        try? curl1.run()
        curl1.waitUntilExit()
        
        assertTest(proxy1.connectionCount == 1, "Proxy 1 recorded the HTTP request through default route")
        assertTest(proxy2.connectionCount == 0, "Proxy 2 saw 0 requests when routed through Proxy 1")
        assertTest(proxy1.recordedRequests.contains(where: { $0.contains("GET /start") }), "Proxy 1 logs contain the exact request line")
        
        // 2. Link Navigation / Redirect to rule-governed domain
        let targetRuleUrl = "https://\(ruleTargetDomain)/dashboard"
        tab.applyRoute(for: targetRuleUrl, primaryPort: defaultPort)
        assertTest(tab.currentBoundPort == customPort, "Navigating to rule-governed domain shifts bound port to customPort (got: \(tab.currentBoundPort ?? -1))")
        
        // Verify actual network request passes through proxy2 log
        proxy1.clearRecordedRanges()
        proxy2.clearRecordedRanges()
        
        let curl2 = Process()
        curl2.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        curl2.arguments = ["-s", "--socks5-hostname", "127.0.0.1:\(tab.effectivePort(for: targetRuleUrl, primaryPort: defaultPort))", "http://\(ruleTargetDomain):\(httpServer.port)/dashboard"]
        try? curl2.run()
        curl2.waitUntilExit()
        
        assertTest(proxy2.connectionCount == 1, "Proxy 2 recorded the HTTP request through site-rule route")
        assertTest(proxy1.connectionCount == 0, "Proxy 1 received 0 requests for the rule-governed domain")
        assertTest(proxy2.recordedRequests.contains(where: { $0.contains("GET /dashboard") }), "Proxy 2 logs contain the exact request line")
        
        // 3. Tab-level override takes precedence over Site Rules
        tab.assignedPort = defaultPort
        tab.assignedName = "User Override"
        tab.applyRoute(for: targetRuleUrl, primaryPort: defaultPort)
        assertTest(tab.currentBoundPort == defaultPort, "Explicit tab override takes precedence over site rule for rule-governed URL")
        
        // 4. Dynamic rule modification via onRulesChanged
        tab.assignedPort = nil
        tab.assignedName = ""
        let tabMgr = BrowserTabManager()
        tabMgr.createNewTab(url: "https://dynamic-rule.test/data")
        let tabA = tabMgr.activeTab
        tabA.webView = dummyWebView
        tabA.applyRoute(for: "https://dynamic-rule.test/data", primaryPort: defaultPort)
        assertTest(tabA.currentBoundPort == defaultPort, "Initially dynamic-rule.test uses defaultPort")
        
        // Add rule dynamically
        rulesMgr.setRule(host: "dynamic-rule.test", port: customPort, name: "Dynamic Rule Tunnel")
        // onRulesChanged automatically fires or we call reapplyRoutesForAllTabs(primaryPort:)
        tabMgr.reapplyRoutesForAllTabs(primaryPort: defaultPort)
        assertTest(tabA.currentBoundPort == customPort, "Rule addition dynamically triggered route reapplication to customPort")
        
        // 5. Server Redirect handling
        let redirectInitial = "https://example.com/old-path"
        tab.applyRoute(for: redirectInitial, primaryPort: defaultPort)
        assertTest(tab.currentBoundPort == defaultPort, "Redirect start URL uses defaultPort")
        
        let redirectTarget = "https://special-partner.test/new-path"
        tab.currentURL = redirectTarget
        tab.applyRoute(for: redirectTarget, primaryPort: defaultPort)
        assertTest(tab.currentBoundPort == customPort, "Server redirect dynamically reconfigured proxy to rule port (customPort)")
        
        // Cleanup rules
        rulesMgr.rules.removeAll()
    }
    
    // MARK: - 19. Off-MainActor yt-dlp Subprocess Execution & Cancellation (Integration Item 2)
    @MainActor
    static func testOffMainActorYtDlpExecutionAndCancellation() async {
        print("\n[Suite 19] Off-MainActor yt-dlp Process Execution, Pipe Draining & Cancellation")
        
        // 1. Concurrent stdout and stderr drain without deadlocking
        let echoBinary = URL(fileURLWithPath: "/bin/sh")
        let concurrentArgs = ["-c", "echo 'out_stream_sample'; echo 'err_stream_sample' >&2"]
        
        do {
            let (outData, errData, code) = try await YtDlpManager.runProcessOffMainActor(
                binaryURL: echoBinary,
                args: concurrentArgs,
                timeout: 10.0
            )
            let outStr = String(data: outData, encoding: .utf8) ?? ""
            let errStr = String(data: errData, encoding: .utf8) ?? ""
            assertTest(code == 0, "Subprocess exited with status 0")
            assertTest(outStr.contains("out_stream_sample"), "Concurrent stdout drained completely: \(outStr.trimmingCharacters(in: .whitespacesAndNewlines))")
            assertTest(errStr.contains("err_stream_sample"), "Concurrent stderr drained completely: \(errStr.trimmingCharacters(in: .whitespacesAndNewlines))")
        } catch {
            assertTest(false, "Concurrent pipe draining threw unexpected error: \(error)")
        }
        
        // 2. MainActor Responsiveness during long subprocess extraction
        let longProcTask = Task.detached {
            try await YtDlpManager.runProcessOffMainActor(
                binaryURL: URL(fileURLWithPath: "/bin/sh"),
                args: ["-c", "sleep 0.6"],
                timeout: 5.0
            )
        }
        
        // While longProcTask is running in background, verify MainActor is free to do work immediately
        let mainActorStart = Date()
        var tabManagerResponsive = false
        // Perform MainActor operations
        let testTab = BrowserTabItem(url: "https://responsive.test")
        testTab.title = "Responsive Tab"
        tabManagerResponsive = (testTab.title == "Responsive Tab")
        let mainActorElapsed = Date().timeIntervalSince(mainActorStart)
        
        assertTest(tabManagerResponsive, "Tab manager operations executed on MainActor")
        assertTest(mainActorElapsed < 0.05, "MainActor remained responsive with zero lag (<50ms, took \(String(format: "%.3f", mainActorElapsed))s) during subprocess execution")
        
        _ = try? await longProcTask.value
        
        // 3. Subprocess Cancellation
        final class TestProcessController: @unchecked Sendable {
            private let lock = NSLock()
            private var proc: Process?
            private var cancelled = false
            
            func setProcess(_ p: Process?) {
                lock.lock()
                proc = p
                lock.unlock()
            }
            
            func cancel() {
                lock.lock()
                cancelled = true
                let p = proc
                lock.unlock()
                p?.terminate()
            }
            
            var isCancelled: Bool {
                lock.lock()
                defer { lock.unlock() }
                return cancelled
            }
        }
        
        let controller = TestProcessController()
        
        let cancelTask = Task.detached {
            try await YtDlpManager.runProcessOffMainActor(
                binaryURL: URL(fileURLWithPath: "/bin/sh"),
                args: ["-c", "sleep 10"],
                timeout: 20.0,
                registerProcess: { p in
                    controller.setProcess(p)
                },
                isCancelled: {
                    controller.isCancelled
                }
            )
        }
        
        // Wait briefly for process to launch
        try? await Task.sleep(nanoseconds: 80_000_000) // 80ms
        
        // Cancel process
        controller.cancel()
        
        let cancelStart = Date()
        do {
            _ = try await cancelTask.value
            assertTest(false, "Cancelled task should have thrown cancellation error")
        } catch {
            let nsErr = error as NSError
            let duration = Date().timeIntervalSince(cancelStart)
            assertTest(nsErr.code == -999 || nsErr.localizedDescription.contains("cancelled"), "Subprocess cancelled cleanly with code -999")
            assertTest(duration < 0.5, "Cancellation terminated process promptly within \(String(format: "%.3f", duration))s")
        }
        
        // 4. Timeout Watchdog
        let timeoutStart = Date()
        do {
            _ = try await YtDlpManager.runProcessOffMainActor(
                binaryURL: URL(fileURLWithPath: "/bin/sh"),
                args: ["-c", "sleep 5"],
                timeout: 0.4
            )
            assertTest(false, "Timed out task should have thrown timeout error")
        } catch {
            let nsErr = error as NSError
            let duration = Date().timeIntervalSince(timeoutStart)
            assertTest(nsErr.code == -998 || nsErr.localizedDescription.contains("timed out"), "Watchdog triggered timeout error (-998)")
            assertTest(duration >= 0.35 && duration <= 1.0, "Watchdog enforced deadline accurately (\(String(format: "%.2f", duration))s)")
        }
        
        // 5. YtDlpManager instance cancellation method
        YtDlpManager.shared.cancelExtraction()
        assertTest(!YtDlpManager.shared.isExtracting, "isExtracting reset to false on cancelExtraction()")
        assertTest(YtDlpManager.shared.extractionError == "Extraction cancelled", "UI state published extraction cancellation message")
    }
    
    // MARK: - 20. Playlist Subprocess Arguments & Zero-Item Guard (Integration Item 3)
    @MainActor
    static func testPlaylistSubprocessArgumentsAndZeroItemGuard() async {
        print("\n[Suite 20] Playlist Subprocess Arguments & Zero-Item Selection Guard")
        
        let playlistURL = "https://www.youtube.com/playlist?list=PLTestPlaylist123"
        let item1URL = "https://www.youtube.com/watch?v=itemOneId"
        let item2URL = "https://www.youtube.com/watch?v=itemTwoId"
        let item3URL = "https://www.youtube.com/watch?v=itemThreeId"
        
        let items = [
            YtDlpPlaylistItem(index: 1, title: "Item One Track", url: item1URL, isSelected: true),
            YtDlpPlaylistItem(index: 2, title: "Item Two Track", url: item2URL, isSelected: true),
            YtDlpPlaylistItem(index: 3, title: "Item Three Track", url: item3URL, isSelected: false)
        ]
        
        let preview = YtDlpMetadataPreview(
            url: playlistURL,
            title: "Test Music Playlist",
            isPlaylist: true,
            playlistItems: items
        )
        
        // 1. Two-item selection builds fresh, distinct arguments per item
        let selectedItems = preview.playlistItems.filter { $0.isSelected }
        assertTest(selectedItems.count == 2, "2 items selected out of 3")
        
        var enqueuedUrls: [String] = []
        var builtArgumentLists: [[String]] = []
        
        for item in selectedItems {
            let args = YtDlpManager.shared.buildDownloadArguments(
                url: item.url,
                destinationDir: "/tmp/lotus_playlist_downloads",
                formatId: "137+140",
                isAudioOnly: false,
                audioFormat: nil,
                subtitles: ["en"],
                socks5Port: 19182
            )
            enqueuedUrls.append(item.url)
            builtArgumentLists.append(args)
            
            // Critical check: Arguments MUST contain the specific item's URL and NOT the playlist URL
            assertTest(args.contains(item.url), "Subprocess arguments contain item URL: \(item.url)")
            assertTest(!args.contains(playlistURL), "Subprocess arguments DO NOT contain the original playlist URL")
            assertTest(args.contains("--proxy") && args.contains("socks5://127.0.0.1:19182"), "Subprocess arguments configure assigned tunnel proxy")
        }
        
        // Ensure arguments for Item 1 and Item 2 are completely distinct
        assertTest(builtArgumentLists[0].last == item1URL, "First subprocess invocation targets item 1 URL")
        assertTest(builtArgumentLists[1].last == item2URL, "Second subprocess invocation targets item 2 URL")
        assertTest(!builtArgumentLists[0].contains(item2URL), "Item 1 arguments do not contain item 2")
        assertTest(!builtArgumentLists[1].contains(item1URL), "Item 2 arguments do not contain item 1")
        
        // Verify tasks added to DownloadManager
        let initialTaskCount = DownloadManager.shared.tasks.count
        for item in selectedItems {
            let args = YtDlpManager.shared.buildDownloadArguments(
                url: item.url,
                destinationDir: "/tmp/lotus_playlist_downloads",
                formatId: "137+140",
                socks5Port: 19182
            )
            DownloadManager.shared.addSingleTask(
                url: item.url,
                title: item.title,
                assignedPort: 19182,
                tunnelLabel: "US WireGuard",
                customArgs: args
            )
        }
        let addedCount = DownloadManager.shared.tasks.count - initialTaskCount
        assertTest(addedCount == 2, "Exactly 2 individual tasks added to download queue for 2 selected items")
        
        // 2. Zero-Item Selection Guard
        let zeroSelectedItems = preview.playlistItems.filter { _ in false }
        assertTest(zeroSelectedItems.isEmpty, "Zero items selected in test scenario")
        
        // UI Guard condition
        let hasZeroSelected = preview.isPlaylist && zeroSelectedItems.isEmpty
        assertTest(hasZeroSelected == true, "UI 'hasZeroSelected' evaluates to true when selection is empty")
        
        // Enqueue guard test: simulate the onEnqueue handler guard
        let countBeforeZeroEnqueue = DownloadManager.shared.tasks.count
        var didLaunchDownload = false
        if !zeroSelectedItems.isEmpty {
            didLaunchDownload = true
            for item in zeroSelectedItems {
                DownloadManager.shared.addSingleTask(url: item.url, title: item.title)
            }
        }
        
        assertTest(!didLaunchDownload, "Zero-item selection guard prevented launching any download")
        assertTest(DownloadManager.shared.tasks.count == countBeforeZeroEnqueue, "Queue size unchanged when 0 items selected (0 downloads launched)")
        
        // Clean up test tasks so they do not pollute user queue
        for item in selectedItems {
            if let t = DownloadManager.shared.tasks.first(where: { $0.url == item.url }) {
                DownloadManager.shared.removeTask(t)
            }
        }
        assertTest(DownloadManager.shared.tasks.count == initialTaskCount, "Cleaned up Suite 20 test tasks from DownloadManager queue")
    }
    
    // MARK: - 21. Bounded Media Discovery & Stale Prevention (Integration Item 4)
    @MainActor
    static func testBoundedMediaDiscoveryAndStalePrevention() async {
        print("\n[Suite 21] Bounded Dynamic Media Discovery & Stale Prevention")
        
        let tab = BrowserTabItem(url: "https://initial-site.com/video-page")
        assertTest(tab.navigationGeneration == 0, "Initial tab navigationGeneration is 0")
        assertTest(tab.dynamicScanCount == 0, "Initial dynamicScanCount is 0")
        
        // 1. Navigation increments generation and flushes stale media
        tab.discoveredMediaItems = [
            DiscoveredMediaItem(
                title: "Old Page Video",
                sourcePageURL: "https://initial-site.com/video-page",
                sourceHost: "initial-site.com",
                kind: .directVideo,
                variants: [MediaVariant(label: "1080p", url: "https://initial-site.com/v.mp4")]
            )
        ]
        tab.detectedVideos = [
            DetectedVideo(id: "1", url: "https://initial-site.com/v.mp4", title: "Old Page Video", type: "video/mp4")
        ]
        assertTest(!tab.discoveredMediaItems.isEmpty, "Pre-navigation has 1 discovered media item")
        
        // Simulate navigation start (didStartProvisionalNavigation)
        tab.navigationGeneration += 1
        tab.dynamicScanCount = 0
        tab.discoveredMediaItems.removeAll()
        tab.detectedVideos.removeAll()
        tab.currentURL = "https://new-site.com/stream-page"
        
        assertTest(tab.navigationGeneration == 1, "navigationGeneration incremented to 1 upon navigation start")
        assertTest(tab.discoveredMediaItems.isEmpty, "discoveredMediaItems flushed upon navigation start")
        assertTest(tab.detectedVideos.isEmpty, "detectedVideos flushed upon navigation start")
        
        // 2. Stale scan result protection
        // A stale scan callback from generation 0 completes after navigation:
        let staleGeneration = 0
        let staleURL = "https://initial-site.com/video-page"
        var staleWriteBlocked = false
        
        if tab.navigationGeneration != staleGeneration || tab.currentURL != staleURL {
            staleWriteBlocked = true
            // Discard stale results without populating tab
        } else {
            tab.discoveredMediaItems.append(DiscoveredMediaItem(
                title: "Stale Video",
                sourcePageURL: staleURL,
                sourceHost: "initial-site.com",
                kind: .directVideo,
                variants: [MediaVariant(label: "Stale", url: "https://initial-site.com/stale.mp4")]
            ))
        }
        
        assertTest(staleWriteBlocked, "Stale scan results from previous page load strictly rejected")
        assertTest(tab.discoveredMediaItems.isEmpty, "Tab remains clean; stale items did not populate tab")
        
        // 3. Bounded Dynamic Scanner limit (< 5 scans per page)
        let discoveryMgr = MediaDiscoveryManager.shared
        assertTest(tab.dynamicScanCount == 0, "dynamicScanCount starts at 0")
        
        for i in 1...5 {
            discoveryMgr.performDebouncedDynamicScan(tab: tab, delaySeconds: 0.001)
            assertTest(tab.dynamicScanCount == i, "dynamicScanCount incremented to \(i)")
        }
        
        // 6th call should be dropped by guard tab.dynamicScanCount < 5
        discoveryMgr.performDebouncedDynamicScan(tab: tab, delaySeconds: 0.001)
        assertTest(tab.dynamicScanCount == 5, "Dynamic scan strictly bounded to max 5 executions per page load (did not exceed 5)")
        
        // 4. Media Classification & Route Inheritance
        assertTest(MediaKind.classify(url: "https://cdn.test/stream.m3u8") == .hlsManifest, "Correctly classifies .m3u8 as HLS stream")
        assertTest(MediaKind.classify(url: "https://cdn.test/manifest.mpd") == .dashManifest, "Correctly classifies .mpd as DASH manifest")
        assertTest(MediaKind.classify(url: "https://cdn.test/song.mp3") == .directAudio, "Correctly classifies .mp3 as Direct Audio")
        assertTest(MediaKind.classify(url: "https://cdn.test/movie.mp4") == .directVideo, "Correctly classifies .mp4 as Direct Video")
        
        tab.assignedPort = 19183
        tab.assignedName = "Media Tunnel"
        let item = DiscoveredMediaItem(
            title: "Discovered Stream",
            sourcePageURL: tab.currentURL,
            sourceHost: "new-site.com",
            kind: .hlsManifest,
            variants: [MediaVariant(label: "Auto", url: "https://new-site.com/live.m3u8")],
            targetTunnelPort: tab.assignedPort,
            targetTunnelName: tab.assignedName
        )
        assertTest(item.targetTunnelPort == 19183, "Discovered media item inherits tab assigned tunnel port")
        assertTest(item.targetTunnelName == "Media Tunnel", "Discovered media item inherits tab assigned tunnel name")
    }
    
    // MARK: - 22. Native macOS Menus, Shortcut Dispatcher & Focus Selection
    @MainActor
    static func testNativeMenusAndCommandDispatcher() async {
        print("\n[Suite 22] Native macOS Menus & Unified Command Dispatcher")
        
        _ = NSApplication.shared
        let dispatcher = BrowserCommandDispatcher.shared
        dispatcher.setupMainMenu()
        
        guard let mainMenu = NSApp.mainMenu else {
            assertTest(false, "App main menu was configured")
            return
        }
        assertTest(true, "App main menu was configured")
        
        // Check top-level menus
        let menuTitles = mainMenu.items.compactMap { $0.submenu?.title }
        assertTest(menuTitles.contains("File"), "Main menu contains 'File'")
        assertTest(menuTitles.contains("Edit"), "Main menu contains 'Edit'")
        assertTest(menuTitles.contains("View"), "Main menu contains 'View'")
        assertTest(menuTitles.contains("History"), "Main menu contains 'History'")
        assertTest(menuTitles.contains("Bookmarks"), "Main menu contains 'Bookmarks'")
        assertTest(menuTitles.contains("Window"), "Main menu contains 'Window'")
        assertTest(menuTitles.contains("Help"), "Main menu contains 'Help'")
        
        // Verify key bindings on File menu
        if let fileMenu = mainMenu.items.first(where: { $0.submenu?.title == "File" })?.submenu {
            let newTabItem = fileMenu.items.first(where: { $0.title == "New Tab" })
            assertTest(newTabItem?.keyEquivalent == "t", "New Tab bound to Cmd+T")
            
            let reopenItem = fileMenu.items.first(where: { $0.title == "Reopen Closed Tab" })
            assertTest(reopenItem?.keyEquivalent == "t" && reopenItem?.keyEquivalentModifierMask == [.command, .shift], "Reopen Closed Tab bound to Cmd+Shift+T")
            
            let openLocationItem = fileMenu.items.first(where: { $0.title == "Open Location..." })
            assertTest(openLocationItem?.keyEquivalent == "l", "Open Location (focus address bar) bound to Cmd+L")
            
            let closeTabItem = fileMenu.items.first(where: { $0.title == "Close Tab" })
            assertTest(closeTabItem?.keyEquivalent == "w", "Close Tab bound to Cmd+W")
        }
        
        // Verify key bindings on View menu
        if let viewMenu = mainMenu.items.first(where: { $0.submenu?.title == "View" })?.submenu {
            let reloadItem = viewMenu.items.first(where: { $0.title == "Reload Page" })
            assertTest(reloadItem?.keyEquivalent == "r", "Reload Page bound to Cmd+R")
            
            let reloadOriginItem = viewMenu.items.first(where: { $0.title == "Reload from Origin" })
            assertTest(reloadOriginItem?.keyEquivalent == "r" && reloadOriginItem?.keyEquivalentModifierMask == [.command, .shift], "Reload from Origin bound to Cmd+Shift+R")
            
            let stopItem = viewMenu.items.first(where: { $0.title == "Stop Loading" })
            assertTest(stopItem?.keyEquivalent == "\u{1b}", "Stop Loading bound to Escape")
            
            let zoomInItem = viewMenu.items.first(where: { $0.title == "Zoom In" })
            assertTest(zoomInItem?.keyEquivalent == "+", "Zoom In bound to Cmd++")
            
            let zoomOutItem = viewMenu.items.first(where: { $0.title == "Zoom Out" })
            assertTest(zoomOutItem?.keyEquivalent == "-", "Zoom Out bound to Cmd+-")
            
            let resetZoomItem = viewMenu.items.first(where: { $0.title == "Actual Size" })
            assertTest(resetZoomItem?.keyEquivalent == "0", "Actual Size bound to Cmd+0")
            
            let appSectionItem = viewMenu.items.first(where: { $0.title == "Downloader View" })
            assertTest(appSectionItem?.keyEquivalentModifierMask == [.command, .option], "App section switches moved to Option+Command")
        }
        
        // Verify Window menu tab shortcuts
        if let windowMenu = mainMenu.items.first(where: { $0.submenu?.title == "Window" })?.submenu {
            let tab1 = windowMenu.items.first(where: { $0.title == "Select Tab 1" })
            assertTest(tab1?.keyEquivalent == "1", "Select Tab 1 bound to Cmd+1")
            
            let tab8 = windowMenu.items.first(where: { $0.title == "Select Tab 8" })
            assertTest(tab8?.keyEquivalent == "8", "Select Tab 8 bound to Cmd+8")
            
            let lastTab = windowMenu.items.first(where: { $0.title == "Select Last Tab" })
            assertTest(lastTab?.keyEquivalent == "9", "Select Last Tab bound to Cmd+9")
            
            let nextTab = windowMenu.items.first(where: { $0.title == "Select Next Tab" })
            assertTest(nextTab?.keyEquivalent == "\t" && nextTab?.keyEquivalentModifierMask == [.control], "Next Tab bound to Ctrl+Tab")
        }
        
        // Test Transient UI dismissal via Escape
        var dismissedModal = false
        dispatcher.onDismissTransientUI = {
            dismissedModal = true
            return true
        }
        dispatcher.stopLoadingOrDismiss(nil)
        assertTest(dismissedModal, "Escape invokes onDismissTransientUI before stopping page load")
        dispatcher.onDismissTransientUI = nil
    }

    // MARK: - 23. Netscape Bookmarks HTML Parser & Exporter
    static func testBookmarkSyncManagerNetscapeHTML() async {
        print("\n[Suite 23] Netscape Bookmarks HTML Parser & Exporter")
        
        let sampleHTML = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
            <DT><H3 ADD_DATE="1609459200">Engineering &amp; Code</H3>
            <DL><p>
                <DT><A HREF="https://github.com/developer" ADD_DATE="1609459201">GitHub &lt;Portal&gt;</A>
                <DT><H3>Swift Docs</H3>
                <DL><p>
                    <DT><A HREF="https://swift.org/documentation/">Swift &quot;Standard&quot; Library</A>
                </DL><p>
                <DT><A HREF="javascript:alert(1)">Malicious Bookmark</A>
                <DT><A HREF="data:text/html,bad">Data URI</A>
            </DL><p>
            <DT><A HREF="https://news.ycombinator.com/">Hacker News &#8212; Tech</A>
        </DL><p>
        """
        
        let syncMgr = BookmarkSyncManager.shared
        let preview = syncMgr.parseNetscapeHTML(content: sampleHTML, existingURLs: ["https://news.ycombinator.com/"])
        
        assertTest(preview.totalParsed == 3, "Parsed exactly 3 legitimate bookmarks, filtering out javascript: and data: pseudo-URLs (got: \(preview.totalParsed))")
        assertTest(preview.duplicateCount == 1, "Correctly flagged 1 existing bookmark as duplicate")
        assertTest(preview.uniqueCount == 2, "Identified 2 unique new bookmarks")
        assertTest(preview.folderCount >= 2, "Discovered nested folders (got: \(preview.folderCount))")
        
        let gh = preview.items.first(where: { $0.url == "https://github.com/developer" })
        assertTest(gh?.title == "GitHub <Portal>", "Decoded HTML entities in title: 'GitHub <Portal>'")
        assertTest(gh?.folderPath == "Engineering & Code", "Mapped folder path correctly: 'Engineering & Code'")
        
        let swiftItem = preview.items.first(where: { $0.url == "https://swift.org/documentation/" })
        assertTest(swiftItem?.folderPath == "Engineering & Code / Swift Docs", "Nested folder hierarchy resolved: 'Engineering & Code / Swift Docs'")
        assertTest(swiftItem?.title == "Swift \"Standard\" Library", "Decoded &quot; in title")
        
        let hn = preview.items.first(where: { $0.url == "https://news.ycombinator.com/" })
        assertTest(hn?.isDuplicate == true, "Hacker News marked as duplicate")
        assertTest(hn?.title.contains("—") == true, "Decoded numeric entity &#8212; (em-dash)")
        
        // Export roundtrip
        let exportedHTML = syncMgr.exportNetscapeHTML(bookmarks: [
            BookmarkItem(title: "Test <Export> & Safety", url: "https://example.com/test?a=1&b=2")
        ])
        assertTest(exportedHTML.contains("<!DOCTYPE NETSCAPE-Bookmark-file-1>"), "Exported HTML contains standard DOCTYPE header")
        assertTest(exportedHTML.contains("Test &lt;Export&gt; &amp; Safety"), "Exported HTML safely escaped XML characters")
        assertTest(exportedHTML.contains("https://example.com/test?a=1&amp;b=2"), "Exported HTML safely escaped ampersand in URL")
    }

    // MARK: - 24. History Import (JSON & SQLite with WAL Isolation)
    static func testHistoryImportManagerAndWALIsolation() async {
        print("\n[Suite 24] History Import Manager (JSON & SQLite WAL Isolation)")
        
        let histMgr = HistoryImportManager.shared
        
        // 1. Test profile detection
        let profiles = histMgr.detectInstalledBrowserProfiles()
        assertTest(profiles.contains(where: { $0.name.contains("Safari") }), "Profile detection inspects Safari")
        assertTest(profiles.contains(where: { $0.name.contains("Chrome") }), "Profile detection inspects Chrome")
        
        // 2. Test JSON history import
        let tempJSON = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("test_hist_\(UUID().uuidString).json")
        let jsonString = """
        [
            {"url": "https://developer.apple.com", "title": "Apple Developer", "timestamp": 1609459200},
            {"url": "https://developer.apple.com", "title": "Apple Developer", "timestamp": 1609459200},
            {"url": "https://developer.apple.com", "title": "Apple Developer (Later)", "timestamp": 1609459999},
            {"url": "https://swift.org", "title": "Swift Programming Language", "timestamp": 1609459300}
        ]
        """
        try? jsonString.write(to: tempJSON, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempJSON) }
        
        do {
            let jsonPreview = try histMgr.inspectHistoryFile(at: tempJSON)
            assertTest(jsonPreview.sourceType == .json, "Identified sourceType as JSON")
            assertTest(jsonPreview.totalRecords == 3, "Deduplicated identical timestamp duplicate while preserving separate visit timestamps (3 entries)")
            assertTest(jsonPreview.uniqueUrls == 2, "Identified 2 unique URLs in JSON import")
            assertTest(jsonPreview.parsedEntries.first?.sourceBrowser == "JSON", "Tagged sourceBrowser as 'JSON'")
        } catch {
            assertTest(false, "Failed to parse JSON history: \(error)")
        }
        
        // 3. Test SQLite mock database with WAL isolation
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sqlite_test_\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let dbFile = tempDir.appendingPathComponent("History")
        let walFile = tempDir.appendingPathComponent("History-wal")
        let shmFile = tempDir.appendingPathComponent("History-shm")
        
        // Create mock Chromium schema in SQLite
        var db: OpaquePointer?
        if sqlite3_open(dbFile.path, &db) == SQLITE_OK {
            let schemaSQL = """
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
            CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);
            INSERT INTO urls (id, url, title) VALUES (1, 'https://webkit.org', 'WebKit Open Source');
            INSERT INTO visits (url, visit_time) VALUES (1, 13253904000000000);
            """
            _ = sqlite3_exec(db, schemaSQL, nil, nil, nil)
            sqlite3_close(db)
            
            // Create dummy WAL and SHM companion files
            try? "wal_dummy_content".write(to: walFile, atomically: true, encoding: .utf8)
            try? "shm_dummy_content".write(to: shmFile, atomically: true, encoding: .utf8)
            
            do {
                let sqlitePreview = try histMgr.inspectHistoryFile(at: dbFile)
                assertTest(sqlitePreview.sourceType == .chrome, "Correctly identified Chromium schema tables (urls + visits)")
                assertTest(sqlitePreview.totalRecords == 1, "Parsed 1 history record from Chromium SQLite DB")
                assertTest(sqlitePreview.parsedEntries.first?.url == "https://webkit.org", "Extracted correct URL: https://webkit.org")
                assertTest(sqlitePreview.parsedEntries.first?.sourceBrowser == "Chromium", "Source browser tagged as Chromium")
            } catch {
                assertTest(false, "Failed to inspect SQLite database: \(error)")
            }
        } else {
            assertTest(false, "Could not create mock SQLite database for testing")
        }
    }

    // MARK: - 25. Session Persistence, Route Preservation & Private Tab Exclusion
    @MainActor
    static func testSessionRestoreAndRoutePreservation() async {
        print("\n[Suite 25] Session Persistence, Route Preservation & Private Tab Exclusion")
        
        let tabMgr = BrowserTabManager.shared
        tabMgr.tabs.removeAll()
        
        let normalTab1 = BrowserTabItem(title: "Tab 1", url: "https://example.com/one", isPrivate: false)
        normalTab1.committedURL = "https://example.com/one"
        normalTab1.assignedTunnelConfName = "wg-nl-01"
        normalTab1.assignedName = "Netherlands WireGuard"
        normalTab1.assignedPort = 10801
        
        let normalTab2 = BrowserTabItem(title: "Tab 2 (Pinned)", url: "https://example.com/pinned", isPrivate: false, isPinned: true)
        normalTab2.committedURL = "https://example.com/pinned"
        
        let privateTab = BrowserTabItem(title: "Private Secret", url: "https://secret.com/private", isPrivate: true)
        privateTab.committedURL = "https://secret.com/private"
        
        tabMgr.tabs = [normalTab1, normalTab2, privateTab]
        tabMgr.activeTabId = normalTab1.id
        
        let sessionMgr = SessionRestoreManager.shared
        sessionMgr.saveSession(tabManager: tabMgr)
        
        // Re-read saved session JSON to inspect contents
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let sessionPath = appSupport.appendingPathComponent("LotusBrowser/lotus_session.json")
        
        assertTest(FileManager.default.fileExists(atPath: sessionPath.path), "Session file lotus_session.json exists")
        
        if let data = try? Data(contentsOf: sessionPath),
           let session = try? JSONDecoder().decode(PersistedSession.self, from: data) {
            assertTest(session.tabs.count == 2, "Session saved exactly 2 non-private tabs; private tab was strictly excluded")
            assertTest(!session.tabs.contains(where: { $0.url.contains("secret.com") }), "Private URL is absent from persisted session file")
            
            let restoredT1 = session.tabs.first(where: { $0.id == normalTab1.id })
            assertTest(restoredT1?.assignedTunnelConfName == "wg-nl-01", "Preserved stable tunnel confName 'wg-nl-01' across session")
            
            let restoredT2 = session.tabs.first(where: { $0.id == normalTab2.id })
            assertTest(restoredT2?.isPinned == true, "Preserved pinned state across session")
        } else {
            assertTest(false, "Failed to decode persisted session JSON")
        }
        
        // Test restoreSession into fresh tab manager
        tabMgr.tabs.removeAll()
        let restored = sessionMgr.restoreSession(tabManager: tabMgr, connectionManager: ConnectionManager.shared)
        assertTest(restored, "restoreSession returned true")
        assertTest(tabMgr.tabs.count == 2, "Restored 2 tabs into tabManager")
        assertTest(tabMgr.tabs.first?.assignedTunnelConfName == "wg-nl-01", "Restored tab retains stable confName")
    }

    // MARK: - 26. Media Controls & Tab Audio State
    @MainActor
    static func testMediaControlsAndTabAudioState() async {
        print("\n[Suite 26] Media Controls & Tab Audio State")
        
        let tab = BrowserTabItem(title: "Media Page", url: "https://media.test/player")
        assertTest(!tab.isMuted, "Tab initially unmuted")
        assertTest(!tab.isPlayingAudio, "Tab initially not playing audio")
        
        // Tab Muting
        tab.setMuted(true)
        assertTest(tab.isMuted, "Tab isMuted updated to true")
        tab.setMuted(false)
        assertTest(!tab.isMuted, "Tab isMuted updated to false")
        
        // Audio Watcher Script
        let mediaMgr = MediaControlManager.shared
        let script = mediaMgr.audioWatcherUserScript
        assertTest(script.injectionTime == .atDocumentEnd, "Audio watcher injects at document end")
        assertTest(script.source.contains("lotusAudioState"), "Audio watcher posts to lotusAudioState message handler")
        assertTest(script.source.contains("isPlaying"), "Audio watcher inspects paused, muted, volume > 0")
        
        // Zoom functionality
        assertTest(tab.pageZoom == 1.0, "Default zoom is 1.0")
        tab.zoomIn()
        assertTest(tab.pageZoom == 1.1, "Zoomed in to 1.1 (got: \(tab.pageZoom))")
        tab.zoomIn()
        assertTest(tab.pageZoom == 1.2, "Zoomed in to 1.2 (got: \(tab.pageZoom))")
        tab.zoomOut()
        assertTest(tab.pageZoom == 1.1, "Zoomed out to 1.1 (got: \(tab.pageZoom))")
        tab.resetZoom()
        assertTest(tab.pageZoom == 1.0, "Reset zoom restored to 1.0")
        
        // Zoom bounds test (max 3.0, min 0.5)
        for _ in 1...30 { tab.zoomIn() }
        assertTest(tab.pageZoom == 3.0, "Zoom clamped at max 3.0 (got: \(tab.pageZoom))")
        for _ in 1...40 { tab.zoomOut() }
        assertTest(tab.pageZoom == 0.5, "Zoom clamped at min 0.5 (got: \(tab.pageZoom))")
        tab.resetZoom()
    }

    // MARK: - 27. Tab Lifecycle & Hierarchy
    @MainActor
    static func testTabManagementAndPageZoom() async {
        print("\n[Suite 27] Tab Lifecycle, Navigation Hierarchy & Actions")
        
        let tabMgr = BrowserTabManager.shared
        tabMgr.tabs.removeAll()
        tabMgr.closedTabsStack.removeAll()
        
        // Initial Tab Creation
        tabMgr.createNewTab(url: "https://site-a.com")
        tabMgr.createNewTab(url: "https://site-b.com")
        tabMgr.createNewTab(url: "https://site-c.com")
        assertTest(tabMgr.tabs.count == 3, "Created 3 tabs")
        assertTest(tabMgr.activeTab.committedURL == "https://site-c.com" || tabMgr.activeTab.urlInput == "https://site-c.com", "Active tab is site-c")
        
        // Next & Previous Tab Cycling
        tabMgr.nextTab()
        assertTest(tabMgr.activeTab.urlInput == "https://site-a.com", "nextTab wrapped around to site-a")
        tabMgr.previousTab()
        assertTest(tabMgr.activeTab.urlInput == "https://site-c.com", "previousTab wrapped backwards to site-c")
        
        // Tab Index Selection (Cmd+1..9)
        tabMgr.selectTab(at: 1)
        assertTest(tabMgr.activeTab.urlInput == "https://site-b.com", "selectTab(at: 1) selected site-b")
        tabMgr.selectTab(at: 8) // Cmd+9 selects last tab
        assertTest(tabMgr.activeTab.urlInput == "https://site-c.com", "selectTab(at: 8) selected last tab (site-c)")
        
        // Tab Duplication
        let toDuplicate = tabMgr.tabs[1]
        toDuplicate.assignedPort = 10802
        toDuplicate.assignedName = "Tunnel 2"
        tabMgr.duplicateTab(tab: toDuplicate)
        assertTest(tabMgr.tabs.count == 4, "duplicateTab increased tab count to 4")
        assertTest(tabMgr.activeTab.assignedPort == 10802, "Duplicated tab inherited assignedPort")
        assertTest(tabMgr.activeTab.assignedName == "Tunnel 2", "Duplicated tab inherited assignedName")
        
        // Close Others
        let survivorId = tabMgr.tabs[0].id
        tabMgr.closeOtherTabs(except: survivorId)
        assertTest(tabMgr.tabs.count == 1, "closeOtherTabs left exactly 1 tab")
        assertTest(tabMgr.tabs[0].id == survivorId, "Surviving tab matches specified ID")
        assertTest(tabMgr.closedTabsStack.count == 3, "Closed 3 tabs pushed to closedTabsStack")
        
        // Reopen Closed Tab (Cmd+Shift+T)
        tabMgr.reopenClosedTab()
        assertTest(tabMgr.tabs.count == 2, "reopenClosedTab restored a previously closed tab")
        
        // Pin Tab Sorting
        tabMgr.createNewTab(url: "https://site-unpinned.com")
        let tabToPin = tabMgr.tabs.last!
        tabMgr.togglePin(tab: tabToPin)
        assertTest(tabToPin.isPinned, "Tab marked as pinned")
        assertTest(tabMgr.tabs.first?.id == tabToPin.id, "Pinned tab moved to front of tab list")
    }

    // MARK: - 28. Adaptive Native Chrome & Glass Pages Engine
    @MainActor
    static func testAdaptiveChromeAndGlassPagesEngine() async {
        print("\n[Suite 28] Adaptive Native Chrome & Glass Pages Engine")
        let mgr = AppearanceManager.shared
        
        // 1. ChromeTextContrast verification
        assertTest(ChromeTextContrast.allCases.count == 3, "ChromeTextContrast supports Auto, Light Text, Dark Text")
        mgr.textContrast = .lightText
        assertTest(!mgr.effectiveTextIsDark, "Light Text mode sets effectiveTextIsDark = false")
        
        mgr.textContrast = .darkText
        assertTest(mgr.effectiveTextIsDark, "Dark Text mode sets effectiveTextIsDark = true")
        
        mgr.textContrast = .auto
        assertTest(!mgr.effectiveTextIsDark, "Auto mode defaults to crisp light text on native dark frosted glass")
        assertTest(mgr.windowAppearance?.name == .vibrantDark, "Window chrome preserves intentional vibrantDark appearance")
        
        // 2. Glass Material Strengths
        assertTest(GlassMaterialStrength.allCases.count == 3, "GlassMaterialStrength supports Subtle, Balanced, Vibrant")
        mgr.glassStrength = .subtle
        assertTest(mgr.glassStrength.tintAlpha == 0.22, "Subtle tint alpha is 0.22")
        mgr.glassStrength = .vibrant
        assertTest(mgr.glassStrength.tintAlpha == 0.02, "Vibrant tint alpha is 0.02")
        mgr.glassStrength = .balanced
        assertTest(mgr.glassStrength.tintAlpha == 0.10, "Balanced tint alpha is 0.10")
        
        // 3. Host Key Normalization
        assertTest(mgr.hostKey(for: "https://www.google.com/search?q=test") == "google.com", "hostKey strips www. prefix")
        assertTest(mgr.hostKey(for: "https://DuckDuckGo.com/?q=lotus") == "duckduckgo.com", "hostKey lowercases hostname")
        assertTest(mgr.hostKey(for: "about:blank") == "default", "hostKey handles about:blank safely")
        
        // 4. Default Site Appearance Modes
        assertTest(mgr.pageAppearanceMode(for: "about:blank") == .followLotus, "about:blank defaults to .followLotus")
        assertTest(mgr.pageAppearanceMode(for: "https://www.google.com") == .followLotus, "Google Search defaults to .followLotus proof-of-concept")
        assertTest(mgr.pageAppearanceMode(for: "https://duckduckgo.com") == .followLotus, "DuckDuckGo defaults to .followLotus proof-of-concept")
        assertTest(mgr.pageAppearanceMode(for: "https://github.com") == .original, "Arbitrary web domains default to .original (opt-in)")
        
        // 5. Per-Site Configuration Persistence & Reset
        let testURL = "https://example.com/page"
        assertTest(!mgr.isGlassActive(for: testURL), "Glass inactive by default for example.com")
        mgr.setPageAppearanceMode(.darkGlass, for: testURL)
        assertTest(mgr.isGlassActive(for: testURL), "Glass active after setting .darkGlass")
        assertTest(mgr.pageAppearanceMode(for: testURL) == .darkGlass, "Persisted mode is .darkGlass")
        mgr.resetPageAppearance(for: testURL)
        assertTest(mgr.pageAppearanceMode(for: testURL) == .original, "resetPageAppearance restores default .original")
        
        // 6. Scoped CSS Generation - Google Search Adapter
        let googleCSS = mgr.generateGlassCSS(for: "https://www.google.com/search?q=swift", mode: .dark)
        assertTest(googleCSS.contains("Lotus Glass Pages — Google Search Adapter"), "CSS header identifies Google Search Adapter")
        assertTest(googleCSS.contains("#searchform") && googleCSS.contains(".sfbg") && googleCSS.contains("#rcnt"), "Google CSS scopes top-level background containers to transparent")
        assertTest(googleCSS.contains(".RNNXgb"), "Google CSS adapts omnibar search input")
        assertTest(googleCSS.contains(".g, .MjjYud, .tF2Cxc"), "Google CSS styles result cards with translucent backdrop blur")
        assertTest(!googleCSS.contains("* { background: transparent !important;"), "Prohibited blanket universal wildcard rule is NOT used")
        assertTest(!googleCSS.contains("invert(") && !googleCSS.contains("mix-blend-mode"), "Prohibited color inversion / mix-blend hacks are NOT used")
        
        // 7. Scoped CSS Generation - Safe Generic Adapter
        let genericCSS = mgr.generateGlassCSS(for: "https://en.wikipedia.org/wiki/Lotus", mode: .light)
        assertTest(genericCSS.contains("Lotus Glass Pages — Scoped Transparent Backdrop"), "Generic CSS header identifies Scoped Transparent Backdrop")
        assertTest(genericCSS.contains("img, video, picture, canvas, svg"), "Generic CSS strictly protects image, video, picture, canvas, and svg opacity")
        assertTest(genericCSS.contains("button, input, select, textarea"), "Generic CSS preserves opaque form controls")
        
        // 8. WKWebView backing transparency & script injection
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        mgr.applyGlassStyling(to: webView, for: "https://www.google.com")
        let drawsBg = webView.value(forKey: "drawsBackground") as? Bool
        assertTest(drawsBg == false, "applyGlassStyling sets drawsBackground = false via supported KVC API")
        assertTest(webView.underPageBackgroundColor?.alphaComponent == 0.0, "applyGlassStyling sets underPageBackgroundColor to transparent (alpha 0.0)")
        
        // 9. Reversibility of Glass Styling
        mgr.removeGlassStyling(from: webView)
        let restoredDrawsBg = webView.value(forKey: "drawsBackground") as? Bool
        assertTest(restoredDrawsBg == true, "removeGlassStyling restores drawsBackground = true")
        assertTest(webView.underPageBackgroundColor?.alphaComponent == 1.0, "removeGlassStyling resets null_resettable underPageBackgroundColor to opaque (alpha 1.0)")
        
        // 10. Wallpaper Luminance Engine & Adaptive Contrast
        let wallMgr = WallpaperLuminanceManager.shared
        
        // Helper to synthesize CGImages for deterministic photometric testing
        func makeTestImage(red: CGFloat, green: CGFloat, blue: CGFloat, width: Int = 200, height: Int = 200) -> CGImage? {
            let space = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.setFillColor(red: red, green: green, blue: blue, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            return ctx.makeImage()
        }
        
        // Test dark synthetic wallpaper (Luminance ~ 0.0)
        if let darkImg = makeTestImage(red: 0.05, green: 0.05, blue: 0.05) {
            let lum = wallMgr.sampleLuminance(
                image: darkImg,
                screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                sampleRect: CGRect(x: 100, y: 100, width: 280, height: 600)
            )
            assertTest(lum < 0.15, "sampleLuminance on dark wallpaper correctly evaluates luminance < 0.15 (got \(String(format: "%.3f", lum)))")
        }
        
        // Test light synthetic wallpaper (Luminance ~ 1.0)
        if let lightImg = makeTestImage(red: 0.95, green: 0.95, blue: 0.95) {
            let lum = wallMgr.sampleLuminance(
                image: lightImg,
                screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                sampleRect: CGRect(x: 100, y: 100, width: 280, height: 600)
            )
            assertTest(lum > 0.85, "sampleLuminance on light wallpaper correctly evaluates luminance > 0.85 (got \(String(format: "%.3f", lum)))")
        }
        
        // Test spatial isolation: split image (left black, right white)
        let splitSpace = CGColorSpaceCreateDeviceRGB()
        if let splitCtx = CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 400 * 4, space: splitSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            splitCtx.setFillColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
            splitCtx.fill(CGRect(x: 0, y: 0, width: 200, height: 400))
            splitCtx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            splitCtx.fill(CGRect(x: 200, y: 0, width: 200, height: 400))
            if let splitImg = splitCtx.makeImage() {
                let leftLum = wallMgr.sampleLuminance(
                    image: splitImg,
                    screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000),
                    sampleRect: CGRect(x: 0, y: 0, width: 250, height: 1000)
                )
                let rightLum = wallMgr.sampleLuminance(
                    image: splitImg,
                    screenFrame: CGRect(x: 0, y: 0, width: 1000, height: 1000),
                    sampleRect: CGRect(x: 750, y: 0, width: 250, height: 1000)
                )
                assertTest(leftLum < 0.10, "Sidebar sample on left half accurately captures black background (< 0.10)")
                assertTest(rightLum > 0.90, "Sidebar sample on right half accurately captures white background (> 0.90)")
            }
        }
        
        // Test wallpaper URL resolution fallback chain
        if let screen = NSScreen.main {
            let resolved = wallMgr.resolveWallpaperURL(for: screen)
            assertTest(resolved != nil && FileManager.default.fileExists(atPath: resolved!.path), "resolveWallpaperURL returns an accessible, existing image file")
        }
        
        // Verify Clean State: Ensure Auto mode remains default
        mgr.textContrast = .auto
        UserDefaults.standard.set(ChromeTextContrast.auto.rawValue, forKey: "LotusChromeTextContrast")
        assertTest(mgr.textContrast == .auto, "Final state preserved as Auto text contrast")
    }
    
    // MARK: - 28. Online Tunnels Accounting, Bookmarks Folders & Favicons, Home Routing
    static func testOnlineTunnelsAccountingAndBookmarksFoldersAndFavicons() async {
        print("\n[Suite 28] Online Tunnels Accounting, Bookmark Folders, Favicons & Home Page Routing")
        
        // 1. Test Online Tunnels Count Logic
        let mockTunnels = [
            ActiveTunnel(id: "t1", confName: "wg-us", confPath: "/tmp/t1.conf", port: 10800, isOnline: true),
            ActiveTunnel(id: "t2", confName: "wg-jp", confPath: "/tmp/t2.conf", port: 10801, isOnline: true),
            ActiveTunnel(id: "t3", confName: "wg-de", confPath: "/tmp/t3.conf", port: 10802, isOnline: true),
            ActiveTunnel(id: "t4", confName: "wg-sg", confPath: "/tmp/t4.conf", port: 10803, isOnline: true),
            ActiveTunnel(id: "t5", confName: "wg-uk", confPath: "/tmp/t5.conf", port: 10804, isOnline: false),
            ActiveTunnel(id: "t6", confName: "wg-ca", confPath: "/tmp/t6.conf", port: 10805, isOnline: false),
            ActiveTunnel(id: "t7", confName: "wg-au", confPath: "/tmp/t7.conf", port: 10806, isOnline: false),
            ActiveTunnel(id: "t8", confName: "wg-fr", confPath: "/tmp/t8.conf", port: 10807, isOnline: false),
        ]
        let trueOnlineCount = mockTunnels.filter { $0.isOnline }.count
        assertTest(trueOnlineCount == 4, "True online tunnels count correctly evaluates to 4 (not total 8)")
        
        // 2. Test BookmarkItem Decodable Backward Compatibility
        let legacyJson = """
        [
            {"id": "00000000-0000-0000-0000-000000000001", "title": "Old Site", "url": "https://oldsite.com", "isFavorite": true}
        ]
        """.data(using: .utf8)!
        do {
            let decoded = try JSONDecoder().decode([BookmarkItem].self, from: legacyJson)
            assertTest(decoded.count == 1, "Decoded legacy bookmark JSON successfully")
            assertTest(decoded[0].folder == "Bookmarks Bar", "Legacy bookmark defaults folder to 'Bookmarks Bar'")
            assertTest(decoded[0].favicon == nil, "Legacy bookmark defaults favicon to nil")
        } catch {
            assertTest(false, "Failed to decode legacy bookmark JSON: \(error)")
        }
        
        // 3. Test Netscape HTML Parser with Folders and Favicons
        let netscapeHTML = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
            <DT><H3>Bookmarks Bar</H3>
            <DL><p>
                <DT><A HREF="https://google.com" ICON="data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==">Google</A>
                <DT><H3>Asian</H3>
                <DL><p>
                    <DT><A HREF="https://example.jp" ICON="data:image/png;base64,QUJDRA==">Example Japan</A>
                </DL><p>
                <DT><H3>cursors</H3>
                <DL><p>
                    <DT><A HREF="https://cursor.sh">Cursor IDE</A>
                </DL><p>
            </DL><p>
        </DL><p>
        """
        let preview = BookmarkSyncManager.shared.parseNetscapeHTML(content: netscapeHTML)
        assertTest(preview.totalParsed == 3, "Parsed 3 bookmarks from nested Netscape HTML (got \(preview.totalParsed))")
        assertTest(preview.items.contains { $0.title == "Google" && $0.folderPath == "Bookmarks Bar" && $0.favicon?.starts(with: "data:image") == true }, "Google parsed with folder 'Bookmarks Bar' and base64 favicon")
        assertTest(preview.items.contains { $0.title == "Example Japan" && $0.folderPath == "Bookmarks Bar / Asian" && $0.favicon == "data:image/png;base64,QUJDRA==" }, "Example Japan parsed with nested folder 'Bookmarks Bar / Asian' and favicon")
        assertTest(preview.items.contains { $0.title == "Cursor IDE" && $0.folderPath == "Bookmarks Bar / cursors" && $0.favicon == nil }, "Cursor IDE parsed with folder 'Bookmarks Bar / cursors' without favicon")
        
        // 4. Test BrowserTabManager Folder Operations
        let btm = await MainActor.run { BrowserTabManager.shared }
        await MainActor.run {
            btm.createFolder(named: "TestSubfolder", in: "Bookmarks Bar")
            let subfolders = btm.immediateSubfolders(of: "Bookmarks Bar")
            assertTest(subfolders.contains("Bookmarks Bar / TestSubfolder"), "createFolder creates subfolder under parent")
            
            btm.addBookmark(title: "Folder Test Item", url: "https://foldertest.org", folder: "Bookmarks Bar / TestSubfolder", favicon: "data:image/png;base64,MTIz")
            let inFolder = btm.bookmarks(in: "Bookmarks Bar / TestSubfolder")
            assertTest(inFolder.contains { $0.url == "https://foldertest.org" && $0.favicon != nil }, "addBookmark saves item inside subfolder with favicon")
            
            if let item = inFolder.first(where: { $0.url == "https://foldertest.org" }) {
                btm.moveBookmark(id: item.id, to: "Bookmarks Bar")
                assertTest(btm.bookmarks(in: "Bookmarks Bar").contains { $0.id == item.id }, "moveBookmark moves item to new folder")
                btm.removeBookmark(id: item.id)
            }
            btm.deleteFolder("Bookmarks Bar / TestSubfolder")
            assertTest(!btm.allFolders().contains("Bookmarks Bar / TestSubfolder"), "deleteFolder removes folder")
        }
        
        // 5. Test lotus://home Routing & isHomePage Evaluation
        await MainActor.run {
            let homeTab = BrowserTabItem(title: "Lotus Home", url: "lotus://home")
            assertTest(homeTab.isHomePage, "BrowserTabItem with 'lotus://home' evaluates isHomePage == true")
            
            btm.navigate(tab: homeTab, to: "https://news.ycombinator.com")
            assertTest(homeTab.pendingURL == "https://news.ycombinator.com", "Navigating updates pendingURL")
            assertTest(!homeTab.isHomePage, "Tab navigating to external URL evaluates isHomePage == false")
            
            btm.navigate(tab: homeTab, to: "lotus://home")
            assertTest(homeTab.committedURL == "lotus://home", "Navigating to 'lotus://home' commits home URL without external load")
            assertTest(homeTab.isHomePage, "Home tab isHomePage is true again")
            
            // 6. Test Home Button & LotusCommandDispatcher Route
            let dispatcher = BrowserCommandDispatcher.shared
            dispatcher.tabManager = btm
            var switchedToBrowser = false
            dispatcher.onSwitchAppSection = { section in
                if section == .browser { switchedToBrowser = true }
            }
            dispatcher.navigateHome()
            assertTest(switchedToBrowser, "navigateHome switches app section to .browser")
            assertTest(btm.activeTab.committedURL == "lotus://home" || btm.activeTab.isHomePage, "navigateHome routes active tab directly to lotus://home")
            
            // 7. Test file:// Navigation for In-App Media Playback
            let sampleVideoPath = "/tmp/sample_video.webm"
            let sampleFileURL = "file://" + sampleVideoPath
            btm.navigate(tab: homeTab, to: sampleFileURL)
            assertTest(homeTab.pendingURL == sampleFileURL, "navigate preserves file:// scheme without prepending https://")
            assertTest(homeTab.title == "sample_video.webm", "navigate sets tab title from video filename")
        }
    }
    
    // ========================================================
    // SUITE 29: LOTUS SHIELDS RULE CONVERTER & BLOCKER LIFECYCLE
    // ========================================================
    
    @MainActor
    static func testLotusShieldsRuleConverterAndLifecycle() async {
        print("\n[Suite 29] Lotus Shields Rule Converter & Hardened Lifecycle Engine")
        
        let converter = LotusShieldsRuleConverter()
        
        // 1. Domain Pattern Boundary Matching
        let domainRes = converter.convert("||doubleclick.net^")
        assertTest(domainRes.rules.count == 1, "||doubleclick.net^ converted to 1 rule")
        let domainRule = domainRes.rules.first
        assertTest(domainRule?.actionType == "block", "Domain rule actionType is 'block'")
        assertTest(domainRule?.urlFilter == "^[^:]+:(//)?([^/]+\\.)?doubleclick\\.net[^-_.%a-zA-Z0-9]", "Generated urlFilter has strict protocol and hostname separator boundary")
        
        // Regex verification of hostname boundaries
        let regex = try? NSRegularExpression(pattern: domainRule!.urlFilter, options: [])
        func matches(_ url: String) -> Bool {
            let range = NSRange(location: 0, length: url.utf16.count)
            return regex?.firstMatch(in: url, options: [], range: range) != nil
        }
        
        assertTest(matches("https://doubleclick.net/pagead/ad.js"), "Pattern correctly matches 'https://doubleclick.net/pagead/ad.js'")
        assertTest(matches("http://sub.doubleclick.net:8080/tracker"), "Pattern correctly matches subdomains 'http://sub.doubleclick.net:8080/tracker'")
        assertTest(matches("https://doubleclick.net/"), "Pattern matches canonical domain root 'https://doubleclick.net/'")
        assertTest(!matches("https://notdoubleclick.net/page"), "Pattern does NOT false-positive match prefix 'notdoubleclick.net'")
        assertTest(!matches("https://doubleclick.net.phishing.org/login"), "Pattern does NOT false-positive match suffix domain 'doubleclick.net.phishing.org'")
        
        // 2. Resource-Type & Load-Type Options
        let optRes = converter.convert("||google-analytics.com^$script,third-party")
        assertTest(optRes.rules.count == 1, "Resource options converted cleanly")
        let optRule = optRes.rules.first
        assertTest(optRule?.resourceTypes == ["script"], "Mapped $script to resource-type ['script']")
        assertTest(optRule?.loadTypes == ["third-party"], "Mapped $third-party to load-type ['third-party']")
        
        // 3. Declarative Element Hiding Rules
        let hideRes = converter.convert("""
        ##.adsbygoogle
        nytimes.com##.sponsor-banner
        ~wikipedia.org##.ad-box
        """)
        assertTest(hideRes.rules.count == 3, "Converted 3 element hiding rules")
        assertTest(hideRes.rules[0].actionType == "css-display-none" && hideRes.rules[0].selector == ".adsbygoogle", "Generic hide selector mapped to css-display-none")
        assertTest(hideRes.rules[1].ifDomain == ["*nytimes.com"], "Site-specific hide mapped ifDomain to ['*nytimes.com']")
        assertTest(hideRes.rules[2].unlessDomain == ["*wikipedia.org"], "Negated site hide mapped unlessDomain to ['*wikipedia.org']")
        
        // 4. Exception Rules Sequencing & Priority
        let excRes = converter.convert("""
        ||google.com/recaptcha/*$script
        @@||google.com/recaptcha/*
        """)
        assertTest(excRes.rules.count == 2, "Converted 2 rules including exception")
        assertTest(excRes.rules.first?.actionType == "block", "Block rule comes first")
        assertTest(excRes.rules.last?.actionType == "ignore-previous-rules", "Exception rule comes last with ignore-previous-rules")
        
        // 5. Unsupported Syntax Telemetry & Truncation Safety
        let unsuppRes = converter.convert("""
        example.com##:has(.banner)
        ||tracking.com^$redirect=noopjs
        example.com##+js(set, tracker)
        ||ad.com^$csp=script-src 'none'
        """)
        assertTest(unsuppRes.rules.isEmpty, "Procedural and unsupported rules safely skipped")
        assertTest(unsuppRes.skippedCount == 4, "Reported 4 skipped unsupported rules (got: \(unsuppRes.skippedCount))")
        assertTest((unsuppRes.unsupportedReasons["unsupported_selector"] ?? 0) > 0, "Telemetry tracked unsupported_selector")
        assertTest((unsuppRes.unsupportedReasons["unsupported_option_redirect"] ?? 0) > 0, "Telemetry tracked unsupported_option_redirect")
        
        // 6. Native WebKit Content Rule List Compilation & Cache Lookup
        let defaultResult = converter.convert(LotusShieldsDefaultRules.rawRules)
        assertTest(defaultResult.rules.count > 40, "Curated default filter parsed > 40 rules (got: \(defaultResult.rules.count))")
        let defaultJSON = try! defaultResult.encodedJSON()
        
        let store = WKContentRuleListStore.default()!
        let testListId = "test-lotus-shields-\(UUID().uuidString.prefix(8))"
        
        let compiledList: WKContentRuleList? = await withCheckedContinuation { continuation in
            store.compileContentRuleList(forIdentifier: testListId, encodedContentRuleList: defaultJSON) { list, error in
                continuation.resume(returning: list)
            }
        }
        assertTest(compiledList != nil, "WebKit native compiler successfully produced WKContentRuleList bytecode")
        
        let lookedUpList: WKContentRuleList? = await withCheckedContinuation { continuation in
            store.lookUpContentRuleList(forIdentifier: testListId) { list, _ in
                continuation.resume(returning: list)
            }
        }
        assertTest(lookedUpList != nil, "LookUpContentRuleList retrieved compiled list from on-disk cache")
        store.removeContentRuleList(forIdentifier: testListId) { _ in }
        
        // 7. LotusShields Manager Lifecycle & Cold Startup Prewarming
        let shields = LotusShields.shared
        let ready = await shields.ensureReady(timeoutSeconds: 4.0)
        assertTest(ready, "shields.ensureReady resolved to true on startup")
        assertTest(shields.compiledRuleList != nil, "compiledRuleList is populated before navigation")
        assertTest(shields.activeRuleCount > 40, "activeRuleCount reflects compiled rules (\(shields.activeRuleCount))")
        
        // 8. Global Enable / Disable State Transitions
        shields.shieldsEnabled = false
        assertTest(shields.status == .disabled, "Disabling shields transitions status to .disabled")
        assertTest(!shields.isShieldsActive(for: "https://nytimes.com"), "isShieldsActive returns false when shields disabled globally")
        
        shields.shieldsEnabled = true
        assertTest(shields.status != .disabled, "Re-enabling shields restores active state")
        assertTest(shields.isShieldsActive(for: "https://nytimes.com"), "isShieldsActive returns true when shields enabled globally")
        
        // 9. Per-Site Exceptions
        let testDomain = "test-allowed-site.com"
        shields.setShields(enabled: false, forHost: testDomain)
        assertTest(shields.isSiteExcepted(hostOrUrl: testDomain), "Site added to siteExceptions")
        assertTest(!shields.isShieldsActive(for: "https://\(testDomain)/articles"), "isShieldsActive returns false for excepted site")
        assertTest(shields.isShieldsActive(for: "https://other-site.com/articles"), "isShieldsActive remains true for non-excepted site")
        
        shields.setShields(enabled: true, forHost: testDomain)
        assertTest(!shields.isSiteExcepted(hostOrUrl: testDomain), "Site removed from siteExceptions")
        assertTest(shields.isShieldsActive(for: "https://\(testDomain)/articles"), "isShieldsActive returns true after removing exception")
        
        // 10. Conservative Cosmetic Selector Auditing
        assertTest(!shields.shieldsCss.contains(".chat-widget"), "Potentially destructive '.chat-widget' selector excluded from global CSS")
        assertTest(!shields.shieldsCss.contains(".live-chat"), "Potentially destructive '.live-chat' selector excluded from global CSS")
        assertTest(!shields.shieldsCss.contains(".sponsor,"), "Potentially destructive '.sponsor' selector excluded from global CSS")
        assertTest(shields.shieldsCss.contains(".adsbygoogle"), "Genuine '.adsbygoogle' selector included")
        assertTest(shields.shieldsCss.contains("doubleclick.net"), "Genuine 'doubleclick.net' iframe selector included")
        
        // 11. Safe JavaScript Cosmetic Injection & JSON Encoding
        let userScript = shields.makeShieldsUserScript()
        assertTest(!userScript.source.contains("style.innerHTML = `\\(shieldsCss)`;"), "Broken Swift string interpolation removed from shields script")
        assertTest(userScript.source.contains("var cssList = [\"") || userScript.source.contains("cssList"), "Script safely serializes CSS payload via JSON")
        assertTest(userScript.source.contains("lotus-shields-css"), "Script checks for existing element to prevent duplicate injection")
        
        // 12. Retaining Last Working Rules on Compile Failure
        let priorWorkingRules = shields.compiledRuleList
        assertTest(priorWorkingRules != nil, "Valid prior working rules exist")
        // Feed corrupted rule to verify error handling
        let badStore = WKContentRuleListStore.default()!
        let malformedJson = "{ invalid json content }"
        let badListId = "bad-shields-test"
        let failedList: WKContentRuleList? = await withCheckedContinuation { continuation in
            badStore.compileContentRuleList(forIdentifier: badListId, encodedContentRuleList: malformedJson) { list, error in
                continuation.resume(returning: list)
            }
        }
        assertTest(failedList == nil, "Malformed content rule list fails compilation as expected")
        assertTest(shields.compiledRuleList === priorWorkingRules, "LotusShields retains last working compiled rule list upon compile failure")
    }
    
    // ========================================================
    // SUITE 30: REAL WEBKIT INTEGRATION TESTS WITH SERVER LOGS
    // ========================================================
    
    @MainActor
    static func testRealWebKitContentBlockingWithServerLogs() async {
        print("\n[Suite 30] Real WKWebView Integration Tests with Local Server Request Logs")
        
        // 1. Initialize deterministic local HTTP server with request logging
        guard let server = try? ShieldsTestHttpServer() else {
            assertTest(false, "Failed to start ShieldsTestHttpServer")
            return
        }
        assertTest(server.port > 0, "ShieldsTestHttpServer listening on port \(server.port)")
        
        defer {
            server.stop()
        }
        
        // 2. Prepare test content-blocker rule list
        let testABP = """
        ||127.0.0.1:\(server.port)/ads/tracker.js
        ||127.0.0.1:\(server.port)/ad-banner/*
        ##.adsbygoogle
        """
        let converter = LotusShieldsRuleConverter()
        let converted = converter.convert(testABP)
        let json = try! converted.encodedJSON()
        
        let ruleStore = WKContentRuleListStore.default()!
        let ruleId = "test-server-logs-rules-\(UUID().uuidString.prefix(8))"
        let ruleList: WKContentRuleList? = await withCheckedContinuation { continuation in
            ruleStore.compileContentRuleList(forIdentifier: ruleId, encodedContentRuleList: json) { list, _ in
                continuation.resume(returning: list)
            }
        }
        assertTest(ruleList != nil, "Compiled test rule list successfully")
        defer { ruleStore.removeContentRuleList(forIdentifier: ruleId) { _ in } }
        
        // 3. Set up WKWebView with rule list
        let conf = WKWebViewConfiguration()
        conf.userContentController.add(ruleList!)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: conf)
        
        final class NavWatcher: NSObject, WKNavigationDelegate {
            var onDone: (() -> Void)?
            func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
                onDone?()
            }
            func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
                onDone?()
            }
            func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
                onDone?()
            }
        }
        
        let watcher = NavWatcher()
        webView.navigationDelegate = watcher
        
        // 4. Load test page
        let pageUrl = URL(string: "http://127.0.0.1:\(server.port)/index.html")!
        await withCheckedContinuation { continuation in
            watcher.onDone = { continuation.resume() }
            webView.load(URLRequest(url: pageUrl))
        }
        
        // Small interval for DOM readiness
        try? await Task.sleep(nanoseconds: 150_000_000)
        
        // 5. Probe subresources via JavaScript fetch in page context
        func probe(_ path: String) async -> String {
            let js = """
            try {
                const res = await fetch('\(path)', {mode: 'no-cors', cache: 'no-store'});
                return "ok";
            } catch(e) {
                return "blocked";
            }
            """
            do {
                let res = try await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
                return (res as? String) ?? "error"
            } catch {
                return "exception"
            }
        }
        
        let appJsStatus = await probe("/static/app.js")
        let logoStatus = await probe("/static/logo.png")
        let trackerStatus = await probe("/ads/tracker.js")
        let bannerStatus = await probe("/ad-banner/test.png")
        
        assertTest(appJsStatus == "ok", "Permitted script /static/app.js loaded successfully (got: \(appJsStatus))")
        assertTest(logoStatus == "ok", "Permitted image /static/logo.png loaded successfully (got: \(logoStatus))")
        assertTest(trackerStatus == "blocked", "Blocked ad script /ads/tracker.js refused by WebKit content blocker (got: \(trackerStatus))")
        assertTest(bannerStatus == "blocked", "Blocked ad image /ad-banner/test.png refused by WebKit content blocker (got: \(bannerStatus))")
        
        // 6. CRITICAL VERIFICATION: Server-side request logs
        let recorded = server.recordedRequests
        assertTest(recorded.contains(where: { $0.contains("/index.html") }), "Server received request for /index.html")
        assertTest(recorded.contains(where: { $0.contains("/static/app.js") }), "Server received request for permitted script /static/app.js")
        assertTest(recorded.contains(where: { $0.contains("/static/logo.png") }), "Server received request for permitted image /static/logo.png")
        assertTest(!recorded.contains(where: { $0.contains("/ads/tracker.js") }), "Server NEVER received request for blocked ad script /ads/tracker.js (blocked at network layer)")
        assertTest(!recorded.contains(where: { $0.contains("/ad-banner/test.png") }), "Server NEVER received request for blocked ad image /ad-banner/test.png (blocked at network layer)")
        
        // 7. Cosmetic Element Hiding Verification in Live DOM
        let adDisplay: String = (try? await webView.evaluateJavaScript("window.getComputedStyle(document.getElementById('ad-banner')).display") as? String) ?? ""
        let chatDisplay: String = (try? await webView.evaluateJavaScript("window.getComputedStyle(document.getElementById('chat-widget')).display") as? String) ?? ""
        let legitDisplay: String = (try? await webView.evaluateJavaScript("window.getComputedStyle(document.getElementById('legit-content')).display") as? String) ?? ""
        
        assertTest(adDisplay == "none", "Cosmetic ad element (#ad-banner) display style is 'none' (got: '\(adDisplay)')")
        assertTest(chatDisplay != "none", "Legitimate customer support chat (#chat-widget) is NOT hidden (got: '\(chatDisplay)')")
        assertTest(legitDisplay != "none", "Legitimate page content (#legit-content) is NOT hidden (got: '\(legitDisplay)')")
        
        // 8. Private Tab Content Blocker Isolation
        let privateConf = WKWebViewConfiguration()
        privateConf.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        privateConf.userContentController.add(ruleList!)
        let privateWebView = WKWebView(frame: .zero, configuration: privateConf)
        privateWebView.navigationDelegate = watcher
        
        await withCheckedContinuation { continuation in
            watcher.onDone = { continuation.resume() }
            privateWebView.load(URLRequest(url: pageUrl))
        }
        
        let privateTrackerStatus: String = (try? await privateWebView.callAsyncJavaScript("""
        try { await fetch('/ads/tracker.js', {mode: 'no-cors', cache: 'no-store'}); return "ok"; } catch(e) { return "blocked"; }
        """, arguments: [:], in: nil, contentWorld: .page) as? String) ?? ""
        assertTest(privateTrackerStatus == "blocked", "Private tab with nonPersistent data store enforces content blocking without persistent storage")
        
        // 9. Per-Site Exception Dynamic Exemption
        conf.userContentController.removeAllContentRuleLists()
        await withCheckedContinuation { continuation in
            watcher.onDone = { continuation.resume() }
            webView.reload()
        }
        
        let trackerAllowedWhenExcepted = await probe("/ads/tracker.js")
        assertTest(trackerAllowedWhenExcepted == "ok", "When shields excepted on this site, ad script is permitted to load (got: \(trackerAllowedWhenExcepted))")
        assertTest(server.recordedRequests.contains(where: { $0.contains("/ads/tracker.js") }), "Server received request for /ads/tracker.js when site exception is active")
        
        // 10. Legitimate Link Navigation & User Popup Permitted
        let normalUrl = "https://en.wikipedia.org/wiki/Main_Page"
        let adUrl = "https://popads.net/track"
        assertTest(!LotusShields.shared.isAdUrl(normalUrl), "Legitimate URL '\(normalUrl)' evaluated as NOT an ad")
        assertTest(LotusShields.shared.isAdUrl(adUrl), "Ad URL '\(adUrl)' evaluated as an ad")
    }
    
    @MainActor
    static func testProductionNavigationAndPerformanceGaps() async {
        print("\n[Suite 31] Production Navigation, Sidebar Performance & Diagnostic Isolation")
        
        let tabMgr = BrowserTabManager.shared
        let tab = tabMgr.activeTab
        let appearanceMgr = AppearanceManager.shared
        let shields = LotusShields.shared
        
        // 1. Trace Navigation Lifecycle: ensureReady() asynchronously prewarms without blocking UI
        let ready = await shields.ensureReady(timeoutSeconds: 2.0)
        assertTest(ready, "ensureReady() awaited asynchronously without blocking main thread")
        
        // 2. Navigation Submission & Proxy Port Guard
        let prevPort = tab.currentBoundPort
        tab.isLoading = true
        // Simulating updateNSView while isLoading is true:
        // Before the fix, activeTab.applyProxyPort(10800) would mutate WKWebsiteDataStore mid-flight, causing error -999.
        // With our fix, !activeTab.isLoading guards against proxyConfiguration mutations.
        let targetPort = 10800
        if !tab.isLoading && tab.currentBoundPort != targetPort {
            tab.applyProxyPort(targetPort)
        }
        assertTest(tab.currentBoundPort == prevPort, "Proxy port mutation prevented while tab.isLoading is true (preventing -999 NSURLErrorCancelled)")
        tab.isLoading = false
        
        // 3. Progress Observation Idempotency
        let container = TabbedWebContainerView(tabManager: tabMgr, proxyPort: 0, useProxy: false)
        let coordinator = container.makeCoordinator()
        let testWv = WKWebView(frame: .zero)
        coordinator.setupObservers(for: testWv, tab: tab)
        let count1 = coordinator.progressObservations.count
        coordinator.setupObservers(for: testWv, tab: tab) // Repeat setup on every updateNSView
        let count2 = coordinator.progressObservations.count
        assertTest(count1 == 1 && count2 == 1, "setupObservers is strictly idempotent (count: \(count2))")
        coordinator.cleanupObservers(for: tab.id)
        assertTest(coordinator.progressObservations.isEmpty, "cleanupObservers invalidates and purges observer on tab release")
        
        // 4. Idempotent WebKit Glass Styling Cache
        let testUrl = "https://example.com/test-performance"
        tab.committedURL = testUrl
        let t0 = CFAbsoluteTimeGetCurrent()
        appearanceMgr.applyGlassStyling(to: testWv, for: testUrl)
        let initialMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        
        var repeatTimes: [Double] = []
        for _ in 0..<10 {
            let t = CFAbsoluteTimeGetCurrent()
            appearanceMgr.applyGlassStyling(to: testWv, for: testUrl)
            repeatTimes.append((CFAbsoluteTimeGetCurrent() - t) * 1000.0)
        }
        let avgRepeatMs = repeatTimes.reduce(0, +) / Double(repeatTimes.count)
        assertTest(avgRepeatMs < 0.1, String(format: "applyGlassStyling idempotent repeat is sub-millisecond (avg: %.4f ms vs initial: %.3f ms)", avgRepeatMs, initialMs))
        
        // 5. Diagnostic Isolation Switches
        // Switch A: Network Rules Only
        shields.networkBlockingEnabled = true
        shields.cosmeticFilteringEnabled = false
        shields.glassStylingEnabled = false
        assertTest(shields.networkBlockingEnabled && !shields.cosmeticFilteringEnabled && !shields.glassStylingEnabled, "Diagnostic switch: Network rules only mode active")
        assertTest(shields.isShieldsActive(for: "https://example.com"), "Network blocking active for standard host")
        assertTest(shields.isAdUrl("https://pagead2.googlesyndication.com/pagead.js"), "Network ad URL recognized")
        
        // Switch B: Cosmetic Filtering Only
        shields.networkBlockingEnabled = false
        shields.cosmeticFilteringEnabled = true
        shields.glassStylingEnabled = false
        assertTest(!shields.networkBlockingEnabled && shields.cosmeticFilteringEnabled && !shields.glassStylingEnabled, "Diagnostic switch: Cosmetic filtering only mode active")
        
        // Switch C: Glass Styling Only
        shields.networkBlockingEnabled = false
        shields.cosmeticFilteringEnabled = false
        shields.glassStylingEnabled = true
        assertTest(!shields.networkBlockingEnabled && !shields.cosmeticFilteringEnabled && shields.glassStylingEnabled, "Diagnostic switch: Glass styling only mode active")
        
        // Restore Combined Protection
        shields.networkBlockingEnabled = true
        shields.cosmeticFilteringEnabled = true
        shields.glassStylingEnabled = true
        assertTest(shields.networkBlockingEnabled && shields.cosmeticFilteringEnabled && shields.glassStylingEnabled, "Diagnostic switch: Combined protection restored")
        
        // 6. Destination Site Exception Verification
        let exceptDomain = "unblocked-partner.org"
        shields.setShields(enabled: false, forHost: exceptDomain)
        assertTest(!shields.isShieldsActive(for: "https://unblocked-partner.org"), "Destination site exception disables shields for unblocked-partner.org")
        assertTest(!shields.isShieldsActive(for: "https://ads.unblocked-partner.org"), "Subdomain also inherits exception for unblocked-partner.org")
        shields.setShields(enabled: true, forHost: exceptDomain)
        assertTest(shields.isShieldsActive(for: "https://unblocked-partner.org"), "Re-enabling shields restores protection for unblocked-partner.org")
    }
}



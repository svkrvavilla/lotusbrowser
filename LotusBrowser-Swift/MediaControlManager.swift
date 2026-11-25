import AppKit
import WebKit

@MainActor
public final class MediaControlManager: NSObject, WKScriptMessageHandler {
    public static let shared = MediaControlManager()
    
    public var onShowToast: ((String) -> Void)?
    
    private override init() {
        super.init()
    }
    
    // MARK: - Picture-in-Picture
    
    public func togglePictureInPicture(for tab: BrowserTabItem) {
        guard let wv = tab.webView else {
            onShowToast?("⚠️ No active web view for Picture-in-Picture")
            return
        }
        
        let pipScript = """
        (function() {
            if (!document.pictureInPictureEnabled) {
                return { success: false, reason: "Picture-in-Picture is disabled or unsupported in this browser context." };
            }
            if (document.pictureInPictureElement) {
                return document.exitPictureInPicture()
                    .then(() => ({ success: true, action: "exited" }))
                    .catch(err => ({ success: false, reason: err.message }));
            }
            var vids = Array.from(document.querySelectorAll('video'));
            if (vids.length === 0) {
                return { success: false, reason: "No HTML5 video element detected on this page." };
            }
            // Target the currently playing video, or fallback to the first video
            var target = vids.find(v => !v.paused && v.currentTime > 0) || vids[0];
            if (!target.requestPictureInPicture) {
                return { success: false, reason: "The video element does not support Picture-in-Picture." };
            }
            return target.requestPictureInPicture()
                .then(() => ({ success: true, action: "entered" }))
                .catch(err => ({ success: false, reason: err.message }));
        })();
        """
        
        wv.evaluateJavaScript(pipScript) { [weak self] result, error in
            Task { @MainActor in
                if let err = error {
                    self?.onShowToast?("⚠️ PiP Error: \(err.localizedDescription)")
                    return
                }
                if let dict = result as? [String: Any] {
                    let success = dict["success"] as? Bool ?? false
                    let action = dict["action"] as? String ?? ""
                    let reason = dict["reason"] as? String ?? "Unknown error"
                    if success {
                        if action == "entered" {
                            self?.onShowToast?("📺 Entered Picture-in-Picture")
                        } else {
                            self?.onShowToast?("📺 Exited Picture-in-Picture")
                        }
                    } else {
                        self?.onShowToast?("⚠️ PiP Unavailable: \(reason)")
                    }
                }
            }
        }
    }
    
    // MARK: - Audio State Watcher Script
    
    public var audioWatcherUserScript: WKUserScript {
        let source = """
        (function() {
            if (window.__lotusAudioWatcherInstalled) return;
            window.__lotusAudioWatcherInstalled = true;
            
            function reportAudioState() {
                try {
                    var media = Array.from(document.querySelectorAll('video, audio'));
                    var isPlaying = media.some(function(el) {
                        return !el.paused && !el.muted && el.volume > 0 && el.currentTime > 0;
                    });
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.lotusAudioState) {
                        window.webkit.messageHandlers.lotusAudioState.postMessage({ isPlaying: isPlaying });
                    }
                } catch(e) {}
            }
            
            ['play', 'pause', 'volumechange', 'ended', 'timeupdate'].forEach(function(evt) {
                document.addEventListener(evt, reportAudioState, true);
            });
            
            // Periodically check in case of custom player events
            setInterval(reportAudioState, 2000);
            reportAudioState();
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
    }
    
    // MARK: - WKScriptMessageHandler
    
    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "lotusAudioState", let dict = message.body as? [String: Any], let isPlaying = dict["isPlaying"] as? Bool {
            Task { @MainActor in
                guard let webView = message.webView,
                      let tab = BrowserTabManager.shared.tab(for: webView) else { return }
                tab.isPlayingAudio = isPlaying
            }
        }
    }
}

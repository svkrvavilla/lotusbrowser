# Third-Party Notices & Upstream Architectural References

Lotus Browser incorporates architectural concepts and design patterns inspired by the following open-source projects:

---

### 1. Zen Browser
- **Reference:** [Zen Browser](https://github.com/zen-browser/desktop)
- **Concepts Adopted:**
  - **Tab Strip Architecture:** Tab pinning (`isPinned`), tab audio muting (`isMuted`), searchable tab filtering (`tabSearchQuery`), and closed tab restoration stack (`reopenClosedTab` / `Cmd+Shift+T`).
  - **Command Palette:** Quick-action overlay (`Cmd+K`) for rapid navigation across open tabs, bookmarks, and network connection modes.
  - **Keyboard Ergonomics:** Fast keyboard shortcuts for seamless browsing workflows.

---

### 2. Helium Browser
- **Reference:** [Helium Browser](https://github.com/JadenGeller/Helium)
- **Concepts Adopted:**
  - **Translucent Glass Chrome:** Native macOS visual effect backing materials (`NSVisualEffectView` with `.behindWindow` blending and `.underWindowBackground` material).
  - **Media-Focused Workflow:** Seamless stream detection with dedicated inspector panel for single-click video capture.
  - **Minimalist Interface:** Unobtrusive controls prioritizing webpage content while maintaining accessible connection indicators.

---

### 3. Multi-Proxy Downloader
- **Reference:** [patryk-ku/multi-proxy-downloader](https://github.com/patryk-ku/multi-proxy-downloader)
- **Concepts Adopted:**
  - **Multi-Tunnel Fragment Distribution:** Splitting large media files into discrete HTTP byte-range chunks distributed in parallel across multiple independent SOCKS5 WireGuard and Tor proxies.
  - **Fault-Tolerant Chunk Pool:** Dynamic tunnel rotation on chunk failure, bounded exponential backoff retries, and atomic temporary file assembly.
  - **Transparent Throughput Acceleration:** Measured multi-tunnel bonding achieving 1.8x–2.0x real-world throughput over single-tunnel connections without kernel-level bonding.

---

### 4. Ghost Downloader 3
- **Reference:** [XiaoYouChR/Ghost-Downloader-3](https://github.com/XiaoYouChR/Ghost-Downloader-3)
- **Pinned Commit:** `5a23e148fdd84cb7f5e94566beaa05a4951e7d2f`
- **Upstream License:** GNU General Public License v3.0 (GPLv3)
- **Concepts Evaluated & Clean-Room References:**
  - **Zero-Merge Positional File Writes:** Allocating destination file size upfront (`ftruncate`) and writing chunk streams directly into offset positions via POSIX `pwrite`, eliminating secondary assembly passes and 2x disk space overhead.
  - **Dynamic Work-Stealing:** Halving the remaining unread byte distance of the slowest running chunk worker to adapt to asymmetric connection bandwidth.
  - **License Notice:** Ghost Downloader 3 is under GPLv3. In accordance with clean-room engineering, no Ghost Downloader source code is copied or linked; evaluated concepts are implemented independently in native Swift using standard Darwin POSIX APIs.

---

### 5. Cat-Catch
- **Reference:** [xifangczy/cat-catch](https://github.com/xifangczy/cat-catch)
- **Upstream License:** GPLv3
- **Concepts Evaluated & Clean-Room References:**
  - **Dynamic Media Discovery & Sniffing:** Sniffing DOM video elements, network responses, and streaming media variants with deduplication and quality grouping.
  - **Stream Variant Aggregation:** Grouping multi-bitrate streams (e.g. 1080p, 720p, 480p) into a unified item with pre-download variant selection and route assignment.
  - **Clean-Room Implementation:** Implemented natively in Swift using WebKit JavaScript injection and WKNavigationResponse sniffing without Chrome extension APIs.

---

### 6. IINA
- **Reference:** [iina/iina](https://github.com/iina/iina)
- **Upstream License:** GPLv3
- **Concepts Evaluated & Clean-Room References:**
  - **Native Local Media Catalog:** High-performance macOS media collection management with AVAsset/QuickLook thumbnail generation, duration formatting, and metadata indexing.
  - **External Player Integration:** Deep integration with system default media players and IINA CLI / application URL schemes.
  - **Non-Destructive File Management:** Strict separation between untracking a library item and moving files safely to macOS Trash via `FileManager.trashItem`.

---

### 7. Supporting Utilities
- **yt-dlp:** [https://github.com/yt-dlp/yt-dlp](https://github.com/yt-dlp/yt-dlp) (Unlicense) — Video extraction, format parsing, and stream analysis.
- **ffmpeg:** [https://ffmpeg.org](https://ffmpeg.org) (LGPL / GPL) — Multimedia conversion and format multiplexing.
- **wireproxy:** [https://github.com/puzpuzpuz/wireproxy](https://github.com/puzpuzpuz/wireproxy) (ISC License) — Userland WireGuard client creating local SOCKS5 proxy endpoints.

---

### 8. Kylmora
- **Reference:** [kylmora/kylmora](https://github.com/kylmora/kylmora)
- **Upstream License:** Apache 2.0 / MIT
- **Concepts Adopted & Reused:**
  - **Adblock Plus to WebKit Conversion:** Parsing standard ABP network and cosmetic rules into native `WKContentRuleList` JSON specifications.
  - **Resource and Load-Type Mapping:** Mapping `$script`, `$image`, `$stylesheet`, `$third-party`, and domain constraints into WebKit trigger properties.
  - **Exception Rule Ordering:** Sequencing `ignore-previous-rules` actions after block and hide rules so WebKit's declarative evaluation honors exceptions properly.
  - **Unsupported Syntax Telemetry:** Safely skipping and counting procedural pseudoclasses (`:has()`, `+js()`, `$redirect`) without failing the compilation pipeline.

---

### 9. Kestrel Browser
- **Reference:** [bishosilwal/kestrel-browser](https://github.com/bishosilwal/kestrel-browser)
- **Upstream License:** MIT
- **Concepts Adopted & Reused:**
  - **Hostname Boundary Matching:** Regex URL filter constructions enforcing protocol prefixes and hostname separators to prevent substring over-matching on similarly named legitimate domains.
  - **Offscreen Verification Patterns:** Real WebKit content blocker verification patterns using asynchronous subresource probes.




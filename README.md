# Lotus Browser

A native macOS Liquid Glass web browser and media downloader built with **Swift** (`AppKit` / `SwiftUI` / `WebKit`), featuring content blocking, WireGuard multi-tunnel chunk acceleration, and a local media suite.

---

## Project Layout

* **`LotusBrowser-Swift/`**: Native macOS browser, tab manager, `WKContentRuleList` ad/tracker shields, multi-tunnel downloader, and regression test suite (`RegressionTests.swift`).
* **`LotusDownloader-Swift/`**: Native Swift positional multi-chunk downloader CLI.
* **`video-downloader/`**: Companion batch downloader UI.
* **`NOTICES.md`**: Third-party architectural references and license notices.

---

## Building & Running

```bash
cd LotusBrowser-Swift
./build.sh
```

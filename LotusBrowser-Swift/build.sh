#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)/Lotus Browser.app"

echo "==> Compiling LotusBrowser..."
xcrun swiftc -O -parse-as-library -o "${SCRIPT_DIR}/LotusBrowser" \
    "${SCRIPT_DIR}/main.swift" \
    "${SCRIPT_DIR}/MediaViews.swift" \
    "${SCRIPT_DIR}/BrowserTabManager.swift" \
    "${SCRIPT_DIR}/ConnectionManager.swift" \
    "${SCRIPT_DIR}/DependencyManager.swift" \
    "${SCRIPT_DIR}/DownloadManager.swift" \
    "${SCRIPT_DIR}/KeychainStore.swift" \
    "${SCRIPT_DIR}/LocalNetworkFixtures.swift" \
    "${SCRIPT_DIR}/MediaDiscoveryManager.swift" \
    "${SCRIPT_DIR}/MediaLibraryManager.swift" \
    "${SCRIPT_DIR}/MultiTunnelChunkDownloader.swift" \
    "${SCRIPT_DIR}/PersistenceStore.swift" \
    "${SCRIPT_DIR}/PositionalChunkDownloader.swift" \
    "${SCRIPT_DIR}/LotusCommandDispatcher.swift" \
    "${SCRIPT_DIR}/MediaControlManager.swift" \
    "${SCRIPT_DIR}/BookmarkSyncManager.swift" \
    "${SCRIPT_DIR}/AppearanceManager.swift" \
    "${SCRIPT_DIR}/HistoryImportManager.swift" \
    "${SCRIPT_DIR}/SessionRestoreManager.swift" \
    "${SCRIPT_DIR}/SiteRulesManager.swift" \
    "${SCRIPT_DIR}/TunnelProcessManager.swift" \
    "${SCRIPT_DIR}/LotusShieldsRuleConverter.swift" \
    "${SCRIPT_DIR}/LotusShieldsDefaultRules.swift" \
    "${SCRIPT_DIR}/LotusShieldsManager.swift" \
    "${SCRIPT_DIR}/WebViewCoordinator.swift" \
    "${SCRIPT_DIR}/YtDlpManager.swift"

echo "==> Deploying binary to ${APP_DIR}..."
cp -f "${SCRIPT_DIR}/LotusBrowser" "${APP_DIR}/Contents/MacOS/LotusBrowser"

echo "==> Clearing quarantine attributes..."
xattr -cr "${APP_DIR}"

echo "==> Ad-hoc code signing app bundle..."
codesign --force --deep --sign - "${APP_DIR}"

echo "==> Verifying signature..."
codesign -v "${APP_DIR}"

echo "✅ Build & codesign successful: ${APP_DIR}"

import AppKit
import WebKit
import Combine
import SwiftUI

public extension Notification.Name {
    static let lotusFocusAddressBar = Notification.Name("LotusFocusAddressBarNotification")
    static let lotusToggleFindInPage = Notification.Name("LotusToggleFindInPageNotification")
    static let lotusFindNext = Notification.Name("LotusFindNextNotification")
    static let lotusFindPrevious = Notification.Name("LotusFindPreviousNotification")
    static let lotusTogglePictureInPicture = Notification.Name("LotusTogglePictureInPictureNotification")
    static let lotusToggleMute = Notification.Name("LotusToggleMuteNotification")
    static let lotusImportBookmarks = Notification.Name("LotusImportBookmarksNotification")
    static let lotusExportBookmarks = Notification.Name("LotusExportBookmarksNotification")
    static let lotusImportHistory = Notification.Name("LotusImportHistoryNotification")
}

@MainActor
public final class BrowserCommandDispatcher: NSObject, NSMenuItemValidation {
    public static let shared = BrowserCommandDispatcher()
    
    public weak var tabManager: BrowserTabManager? = BrowserTabManager.shared
    public var onSwitchAppSection: ((AppTab) -> Void)?
    public var onDismissTransientUI: (() -> Bool)?
    
    private override init() {
        super.init()
    }
    
    // MARK: - Actions
    
    @objc public func focusAddressBarAndSelectText(_ sender: Any? = nil) {
        onSwitchAppSection?(.browser)
        NotificationCenter.default.post(name: .lotusFocusAddressBar, object: nil)
    }
    
    @objc public func newTab(_ sender: Any? = nil) {
        onSwitchAppSection?(.browser)
        tabManager?.createNewTab()
        NotificationCenter.default.post(name: .lotusFocusAddressBar, object: nil)
    }
    
    @objc public func newPrivateTab(_ sender: Any? = nil) {
        onSwitchAppSection?(.browser)
        tabManager?.createNewTab(isPrivate: true)
        NotificationCenter.default.post(name: .lotusFocusAddressBar, object: nil)
    }
    
    @objc public func closeCurrentTab(_ sender: Any? = nil) {
        guard let tm = tabManager else { return }
        tm.closeTab(id: tm.activeTabId)
    }
    
    @objc public func reopenClosedTab(_ sender: Any? = nil) {
        onSwitchAppSection?(.browser)
        tabManager?.reopenClosedTab()
    }
    
    @objc public func nextTab(_ sender: Any? = nil) {
        tabManager?.nextTab()
    }
    
    @objc public func previousTab(_ sender: Any? = nil) {
        tabManager?.previousTab()
    }
    
    @objc public func selectTab1(_ sender: Any? = nil) { tabManager?.selectTab(at: 0) }
    @objc public func selectTab2(_ sender: Any? = nil) { tabManager?.selectTab(at: 1) }
    @objc public func selectTab3(_ sender: Any? = nil) { tabManager?.selectTab(at: 2) }
    @objc public func selectTab4(_ sender: Any? = nil) { tabManager?.selectTab(at: 3) }
    @objc public func selectTab5(_ sender: Any? = nil) { tabManager?.selectTab(at: 4) }
    @objc public func selectTab6(_ sender: Any? = nil) { tabManager?.selectTab(at: 5) }
    @objc public func selectTab7(_ sender: Any? = nil) { tabManager?.selectTab(at: 6) }
    @objc public func selectTab8(_ sender: Any? = nil) { tabManager?.selectTab(at: 7) }
    @objc public func selectLastTab(_ sender: Any? = nil) { tabManager?.selectTab(at: 8) }
    
    @objc public func reloadPage(_ sender: Any? = nil) {
        tabManager?.activeTab.webView?.reload()
    }
    
    @objc public func reloadFromOrigin(_ sender: Any? = nil) {
        tabManager?.activeTab.webView?.reloadFromOrigin()
    }
    
    @objc public func stopLoadingOrDismiss(_ sender: Any? = nil) {
        // 1. If any transient sheet or modal is open, dismiss it
        if let handled = onDismissTransientUI?(), handled {
            return
        }
        // 2. If Find in Page is visible on active tab, close it
        if let tab = tabManager?.activeTab, tab.isFindInPageVisible {
            tab.closeFindInPage()
            return
        }
        // 3. Otherwise stop loading
        tabManager?.activeTab.webView?.stopLoading()
    }
    
    @objc public func goBack(_ sender: Any? = nil) {
        if let tab = tabManager?.activeTab, tab.canGoBack {
            tab.webView?.goBack()
        }
    }
    
    @objc public func goForward(_ sender: Any? = nil) {
        if let tab = tabManager?.activeTab, tab.canGoForward {
            tab.webView?.goForward()
        }
    }
    
    @objc public func navigateHome(_ sender: Any? = nil) {
        guard let tm = tabManager else { return }
        onSwitchAppSection?(.browser)
        tm.navigate(tab: tm.activeTab, to: "lotus://home")
    }
    
    @objc public func toggleFindInPage(_ sender: Any? = nil) {
        guard let tab = tabManager?.activeTab else { return }
        onSwitchAppSection?(.browser)
        tab.isFindInPageVisible.toggle()
        if tab.isFindInPageVisible {
            NotificationCenter.default.post(name: .lotusToggleFindInPage, object: nil)
        } else {
            tab.closeFindInPage()
        }
    }
    
    @objc public func findNext(_ sender: Any? = nil) {
        NotificationCenter.default.post(name: .lotusFindNext, object: nil)
    }
    
    @objc public func findPrevious(_ sender: Any? = nil) {
        NotificationCenter.default.post(name: .lotusFindPrevious, object: nil)
    }
    
    @objc public func bookmarkCurrentPage(_ sender: Any? = nil) {
        guard let tab = tabManager?.activeTab else { return }
        tabManager?.toggleBookmark(title: tab.title, url: tab.currentURL)
    }
    
    @objc public func zoomIn(_ sender: Any? = nil) {
        tabManager?.activeTab.zoomIn()
    }
    
    @objc public func zoomOut(_ sender: Any? = nil) {
        tabManager?.activeTab.zoomOut()
    }
    
    @objc public func resetZoom(_ sender: Any? = nil) {
        tabManager?.activeTab.resetZoom()
    }
    
    @objc public func togglePictureInPicture(_ sender: Any? = nil) {
        guard let tab = tabManager?.activeTab else { return }
        MediaControlManager.shared.togglePictureInPicture(for: tab)
    }
    
    @objc public func toggleMuteTab(_ sender: Any? = nil) {
        guard let tab = tabManager?.activeTab else { return }
        tab.setMuted(!tab.isMuted)
    }
    
    @objc public func importBookmarksAction(_ sender: Any? = nil) {
        NotificationCenter.default.post(name: .lotusImportBookmarks, object: nil)
    }
    
    @objc public func exportBookmarksAction(_ sender: Any? = nil) {
        NotificationCenter.default.post(name: .lotusExportBookmarks, object: nil)
    }
    
    @objc public func importHistoryAction(_ sender: Any? = nil) {
        NotificationCenter.default.post(name: .lotusImportHistory, object: nil)
    }
    
    @objc public func showBookmarksSection(_ sender: Any? = nil) {
        onSwitchAppSection?(.bookmarks)
    }
    
    @objc public func showHistorySection(_ sender: Any? = nil) {
        onSwitchAppSection?(.history)
    }
    
    @objc public func showDownloaderSection(_ sender: Any? = nil) {
        onSwitchAppSection?(.downloader)
    }
    
    @objc public func showMediaLibrarySection(_ sender: Any? = nil) {
        onSwitchAppSection?(.library)
    }
    
    // MARK: - Appearance & Glass Pages Actions
    
    @objc public func setTextContrastAuto(_ sender: Any? = nil) {
        AppearanceManager.shared.textContrast = .auto
    }
    
    @objc public func setTextContrastLight(_ sender: Any? = nil) {
        AppearanceManager.shared.textContrast = .lightText
    }
    
    @objc public func setTextContrastDark(_ sender: Any? = nil) {
        AppearanceManager.shared.textContrast = .darkText
    }
    
    @objc public func setThemeSystem(_ sender: Any? = nil) {
        AppearanceManager.shared.chromeTheme = .system
    }
    
    @objc public func setThemeLightGlass(_ sender: Any? = nil) {
        AppearanceManager.shared.chromeTheme = .lightGlass
    }
    
    @objc public func setThemeDarkGlass(_ sender: Any? = nil) {
        AppearanceManager.shared.chromeTheme = .darkGlass
    }
    
    @objc public func toggleGlassPagesForCurrentSite(_ sender: Any? = nil) {
        guard let tab = tabManager?.activeTab else { return }
        let current = AppearanceManager.shared.pageAppearanceMode(for: tab.committedURL)
        let next: SitePageAppearanceMode = (current == .original) ? .followLotus : .original
        AppearanceManager.shared.setPageAppearanceMode(next, for: tab.committedURL)
        if let wv = tab.webView {
            AppearanceManager.shared.applyGlassStyling(to: wv, for: tab.committedURL)
        }
    }
    
    @objc public func resetAppearanceForCurrentSite(_ sender: Any? = nil) {
        guard let tab = tabManager?.activeTab else { return }
        AppearanceManager.shared.resetPageAppearance(for: tab.committedURL)
        if let wv = tab.webView {
            AppearanceManager.shared.applyGlassStyling(to: wv, for: tab.committedURL)
        }
    }
    
    // MARK: - NSMenuItemValidation
    
    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let action = menuItem.action else { return true }
        switch action {
        case #selector(goBack):
            return tabManager?.activeTab.canGoBack ?? false
        case #selector(goForward):
            return tabManager?.activeTab.canGoForward ?? false
        case #selector(reopenClosedTab):
            return !(tabManager?.closedTabsStack.isEmpty ?? true)
        case #selector(closeCurrentTab):
            return (tabManager?.tabs.count ?? 0) > 0
        case #selector(reloadPage), #selector(reloadFromOrigin), #selector(stopLoadingOrDismiss):
            return (tabManager?.tabs.count ?? 0) > 0
        case #selector(findNext), #selector(findPrevious):
            return tabManager?.activeTab.isFindInPageVisible ?? false
        case #selector(toggleMuteTab):
            if let tab = tabManager?.activeTab {
                menuItem.title = tab.isMuted ? "Unmute Tab" : "Mute Tab"
                return true
            }
            return false
        case #selector(setTextContrastAuto):
            menuItem.state = (AppearanceManager.shared.textContrast == .auto) ? .on : .off
            return true
        case #selector(setTextContrastLight):
            menuItem.state = (AppearanceManager.shared.textContrast == .lightText) ? .on : .off
            return true
        case #selector(setTextContrastDark):
            menuItem.state = (AppearanceManager.shared.textContrast == .darkText) ? .on : .off
            return true
        case #selector(setThemeSystem):
            menuItem.state = (AppearanceManager.shared.chromeTheme == .system) ? .on : .off
            return true
        case #selector(setThemeLightGlass):
            menuItem.state = (AppearanceManager.shared.chromeTheme == .lightGlass) ? .on : .off
            return true
        case #selector(setThemeDarkGlass):
            menuItem.state = (AppearanceManager.shared.chromeTheme == .darkGlass) ? .on : .off
            return true
        case #selector(toggleGlassPagesForCurrentSite):
            if let tab = tabManager?.activeTab {
                menuItem.state = AppearanceManager.shared.isGlassActive(for: tab.committedURL) ? .on : .off
                return true
            }
            return false
        case #selector(resetAppearanceForCurrentSite):
            return tabManager?.activeTab != nil
        default:
            return true
        }
    }
    
    // MARK: - Native macOS Menu Bar Construction
    
    public func setupMainMenu() {
        let mainMenu = NSMenu()
        
        // 1. Lotus Browser App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Lotus Browser")
        appMenu.addItem(withTitle: "About Lotus Browser", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(showBookmarksSection(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(NSMenuItem.separator())
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(servicesItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide Lotus Browser", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Lotus Browser", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)
        
        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        
        addItem(to: fileMenu, title: "New Tab", action: #selector(newTab), key: "t")
        addItem(to: fileMenu, title: "New Private Tab", action: #selector(newPrivateTab), key: "n", modifiers: [.command, .shift])
        addItem(to: fileMenu, title: "Reopen Closed Tab", action: #selector(reopenClosedTab), key: "t", modifiers: [.command, .shift])
        addItem(to: fileMenu, title: "Open Location...", action: #selector(focusAddressBarAndSelectText), key: "l")
        addItem(to: fileMenu, title: "Close Tab", action: #selector(closeCurrentTab), key: "w")
        addItem(to: fileMenu, title: "Close Window", action: #selector(NSWindow.performClose(_:)), key: "w", modifiers: [.command, .shift], target: nil)
        
        fileMenu.addItem(NSMenuItem.separator())
        addItem(to: fileMenu, title: "Import Bookmarks (HTML)...", action: #selector(importBookmarksAction), key: "")
        addItem(to: fileMenu, title: "Export Bookmarks (HTML)...", action: #selector(exportBookmarksAction), key: "")
        addItem(to: fileMenu, title: "Import Browsing History...", action: #selector(importHistoryAction), key: "")
        
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)
        
        // 3. Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: #selector(UndoManager.undo), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: #selector(UndoManager.redo), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(NSMenuItem.separator())
        
        let findSubmenuItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let findSubmenu = NSMenu(title: "Find")
        addItem(to: findSubmenu, title: "Find in Page...", action: #selector(toggleFindInPage), key: "f")
        addItem(to: findSubmenu, title: "Find Next", action: #selector(findNext), key: "g")
        addItem(to: findSubmenu, title: "Find Previous", action: #selector(findPrevious), key: "g", modifiers: [.command, .shift])
        findSubmenuItem.submenu = findSubmenu
        editMenu.addItem(findSubmenuItem)
        
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
        
        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        addItem(to: viewMenu, title: "Reload Page", action: #selector(reloadPage), key: "r")
        addItem(to: viewMenu, title: "Reload from Origin", action: #selector(reloadFromOrigin), key: "r", modifiers: [.command, .shift])
        addItem(to: viewMenu, title: "Stop Loading", action: #selector(stopLoadingOrDismiss), key: "\u{1b}", modifiers: []) // Escape
        viewMenu.addItem(NSMenuItem.separator())
        addItem(to: viewMenu, title: "Actual Size", action: #selector(resetZoom), key: "0")
        addItem(to: viewMenu, title: "Zoom In", action: #selector(zoomIn), key: "+")
        addItem(to: viewMenu, title: "Zoom Out", action: #selector(zoomOut), key: "-")
        viewMenu.addItem(NSMenuItem.separator())
        addItem(to: viewMenu, title: "Toggle Picture-in-Picture", action: #selector(togglePictureInPicture), key: "p", modifiers: [.command, .option])
        addItem(to: viewMenu, title: "Mute Tab", action: #selector(toggleMuteTab), key: "m", modifiers: [.command, .option])
        viewMenu.addItem(NSMenuItem.separator())
        
        // Appearance & Glass Pages
        let appearanceSubmenuItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let appearanceSubmenu = NSMenu(title: "Appearance")
        addItem(to: appearanceSubmenu, title: "Auto Text Contrast", action: #selector(setTextContrastAuto), key: "")
        addItem(to: appearanceSubmenu, title: "Light Text Mode", action: #selector(setTextContrastLight), key: "")
        addItem(to: appearanceSubmenu, title: "Dark Text Mode", action: #selector(setTextContrastDark), key: "")
        appearanceSubmenu.addItem(NSMenuItem.separator())
        addItem(to: appearanceSubmenu, title: "Toggle Glass Pages for Site", action: #selector(toggleGlassPagesForCurrentSite), key: "")
        addItem(to: appearanceSubmenu, title: "Reset Appearance for Site", action: #selector(resetAppearanceForCurrentSite), key: "")
        appearanceSubmenuItem.submenu = appearanceSubmenu
        viewMenu.addItem(appearanceSubmenuItem)
        viewMenu.addItem(NSMenuItem.separator())
        
        // App Sections (⌥⌘1..4)
        addItem(to: viewMenu, title: "Browser View", action: #selector(focusAddressBarAndSelectText), key: "1", modifiers: [.command, .option])
        addItem(to: viewMenu, title: "Downloader View", action: #selector(showDownloaderSection), key: "2", modifiers: [.command, .option])
        addItem(to: viewMenu, title: "Media Library", action: #selector(showMediaLibrarySection), key: "3", modifiers: [.command, .option])
        addItem(to: viewMenu, title: "Bookmarks Manager", action: #selector(showBookmarksSection), key: "4", modifiers: [.command, .option])
        addItem(to: viewMenu, title: "History Manager", action: #selector(showHistorySection), key: "5", modifiers: [.command, .option])
        
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)
        
        // 5. History Menu
        let historyMenuItem = NSMenuItem()
        let historyMenu = NSMenu(title: "History")
        addItem(to: historyMenu, title: "Back", action: #selector(goBack), key: "[")
        addItem(to: historyMenu, title: "Forward", action: #selector(goForward), key: "]")
        addItem(to: historyMenu, title: "Home", action: #selector(navigateHome), key: "h", modifiers: [.command, .shift])
        historyMenu.addItem(NSMenuItem.separator())
        addItem(to: historyMenu, title: "Show All History", action: #selector(showHistorySection), key: "y", modifiers: [.command, .option])
        addItem(to: historyMenu, title: "Import Browsing History...", action: #selector(importHistoryAction), key: "")
        historyMenuItem.submenu = historyMenu
        mainMenu.addItem(historyMenuItem)
        
        // 6. Bookmarks Menu
        let bookmarksMenuItem = NSMenuItem()
        let bookmarksMenu = NSMenu(title: "Bookmarks")
        addItem(to: bookmarksMenu, title: "Bookmark This Page...", action: #selector(bookmarkCurrentPage), key: "d")
        addItem(to: bookmarksMenu, title: "Show All Bookmarks", action: #selector(showBookmarksSection), key: "b", modifiers: [.command, .option])
        bookmarksMenu.addItem(NSMenuItem.separator())
        addItem(to: bookmarksMenu, title: "Import Bookmarks (HTML)...", action: #selector(importBookmarksAction), key: "")
        addItem(to: bookmarksMenu, title: "Export Bookmarks (HTML)...", action: #selector(exportBookmarksAction), key: "")
        bookmarksMenuItem.submenu = bookmarksMenu
        mainMenu.addItem(bookmarksMenuItem)
        
        // 7. Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(NSMenuItem.separator())
        
        addItem(to: windowMenu, title: "Select Next Tab", action: #selector(nextTab), key: "\t", modifiers: [.control])
        addItem(to: windowMenu, title: "Select Previous Tab", action: #selector(previousTab), key: "\t", modifiers: [.control, .shift])
        windowMenu.addItem(NSMenuItem.separator())
        
        addItem(to: windowMenu, title: "Select Tab 1", action: #selector(selectTab1), key: "1")
        addItem(to: windowMenu, title: "Select Tab 2", action: #selector(selectTab2), key: "2")
        addItem(to: windowMenu, title: "Select Tab 3", action: #selector(selectTab3), key: "3")
        addItem(to: windowMenu, title: "Select Tab 4", action: #selector(selectTab4), key: "4")
        addItem(to: windowMenu, title: "Select Tab 5", action: #selector(selectTab5), key: "5")
        addItem(to: windowMenu, title: "Select Tab 6", action: #selector(selectTab6), key: "6")
        addItem(to: windowMenu, title: "Select Tab 7", action: #selector(selectTab7), key: "7")
        addItem(to: windowMenu, title: "Select Tab 8", action: #selector(selectTab8), key: "8")
        addItem(to: windowMenu, title: "Select Last Tab", action: #selector(selectLastTab), key: "9")
        
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        
        // 8. Help Menu
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(withTitle: "Lotus Browser Help", action: #selector(NSApplication.showHelp(_:)), keyEquivalent: "?")
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        
        NSApp.mainMenu = mainMenu
    }
    
    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector?, key: String, modifiers: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target ?? self
        menu.addItem(item)
        return item
    }
}

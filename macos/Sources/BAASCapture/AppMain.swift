import AppKit
import Foundation
import BAASCaptureCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: CaptureViewModel!
    private var hudController: FloatingHUDController!
    private var hotKeyManager: GlobalHotKeyManager!

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        viewModel = CaptureViewModel()
        hudController = FloatingHUDController(viewModel: viewModel)
        hotKeyManager = GlobalHotKeyManager { [weak self] action in
            self?.viewModel.handleHotKey(action)
        }
        registerHotKeys(viewModel.shortcuts, clearPreviousConflict: false)
        viewModel.onShortcutsChanged = { [weak self] map in
            self?.registerHotKeys(map, clearPreviousConflict: true)
        }

        hudController.showHUD()
        Task {
            await viewModel.start()
        }
    }

    private func registerHotKeys(_ map: ShortcutMap, clearPreviousConflict: Bool) {
        let failed = hotKeyManager.register(map: map)
        if let message = map.conflictBannerMessage(for: failed) {
            viewModel.showBanner(message, isError: true)
        } else if clearPreviousConflict,
                  let current = viewModel.statusBanner,
                  current.hasPrefix("部分热键被占用") {
            viewModel.statusBanner = nil
            viewModel.statusBannerIsError = false
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager?.teardown()
        viewModel?.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        hudController?.showHUD()
        return true
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "显示悬浮窗", action: #selector(showWindowMenu), keyEquivalent: "1")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 \(AppBrand.displayName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // Standard Edit menu so Cmd+C / Cmd+V work in text fields
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApplication.shared.mainMenu = mainMenu
    }

    @objc private func showWindowMenu() {
        hudController?.showHUD()
    }
}

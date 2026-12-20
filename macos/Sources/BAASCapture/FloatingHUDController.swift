import AppKit
import SwiftUI
import BAASCaptureCore

/// Non-activating floating NSPanel: clicks & hotkeys never steal focus from the emulator window.
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class LoupePanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performClose(_ sender: Any?) {
        onEscape?()
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Native macOS frosted glass backing that adapts cleanly to light/dark appearance.
struct VisualEffectSurface: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

@MainActor
final class FloatingHUDController {
    let viewModel: CaptureViewModel
    let panel: NonActivatingPanel
    private var loupePanel: LoupePanel?
    private var statusItem: NSStatusItem?
    private var savedExpandedHeight: CGFloat = 780

    init(viewModel: CaptureViewModel) {
        self.viewModel = viewModel

        let width: CGFloat = 376
        let height: CGFloat = 780
        let initialRect = Self.rightDockedFrame(width: width, height: height)
        self.savedExpandedHeight = initialRect.height

        let hud = NonActivatingPanel(
            contentRect: initialRect,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        hud.title = AppBrand.displayName
        hud.titleVisibility = .hidden
        hud.titlebarAppearsTransparent = true
        hud.isMovableByWindowBackground = true
        hud.isFloatingPanel = true
        hud.level = .floating
        hud.hidesOnDeactivate = false
        hud.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hud.isOpaque = false
        hud.backgroundColor = .clear
        hud.minSize = NSSize(width: 348, height: 180)
        hud.maxSize = NSSize(width: 480, height: 1200)
        hud.standardWindowButton(.miniaturizeButton)?.isHidden = true
        hud.standardWindowButton(.zoomButton)?.isHidden = true

        let hosting = NSHostingView(rootView: HUDRootView(vm: viewModel))
        hosting.sizingOptions = []
        hud.contentView = hosting
        hud.setFrame(initialRect, display: true)
        self.panel = hud

        applyAppearance(mode: viewModel.appearanceMode, material: viewModel.surfaceMaterial)

        viewModel.onToggleLoupeWindow = { [weak self] show in
            self?.setLoupeVisible(show)
        }
        viewModel.onToggleHUDVisibility = { [weak self] in
            self?.toggleHUD()
        }
        viewModel.onAppearanceChanged = { [weak self] mode, material in
            self?.applyAppearance(mode: mode, material: material)
        }
        viewModel.onAlphaChanged = { [weak self] alpha in
            guard let self else { return }
            guard self.panel.alphaValue != alpha else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self.panel.alphaValue = alpha
                return
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                self.panel.animator().alphaValue = alpha
            }
        }
        viewModel.onMiniModeChanged = { [weak self] mini in
            self?.applyMiniMode(mini)
        }

        setupStatusItem()
    }

    private static func rightDockedFrame(width: CGFloat, height: CGFloat) -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(x: 900, y: 80, width: width, height: height)
        }
        let visible = screen.visibleFrame
        let clampedH = min(height, visible.height - 24)
        let x = visible.maxX - width - 14
        let y = visible.maxY - clampedH - 12
        return NSRect(x: x, y: y, width: width, height: clampedH)
    }

    private func nsAppearance(for mode: AppearanceMode) -> NSAppearance? {
        switch mode {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    func applyAppearance(mode: AppearanceMode, material: SurfaceMaterial) {
        let app = nsAppearance(for: mode)
        panel.appearance = app
        loupePanel?.appearance = app
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.invalidateShadow()
    }

    private func applyMiniMode(_ mini: Bool) {
        var frame = panel.frame
        let topY = frame.maxY
        if mini {
            if frame.height > 260 {
                savedExpandedHeight = frame.height
            }
            let miniHeight: CGFloat = 184
            frame.size.height = miniHeight
            frame.origin.y = topY - miniHeight
        } else {
            let targetH = max(560, savedExpandedHeight)
            frame.size.height = targetH
            frame.origin.y = max((panel.screen?.visibleFrame.minY ?? 20) + 8, topY - targetH)
        }
        panel.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    func showHUD() {
        panel.orderFront(nil)
    }

    func toggleHUD() {
        if panel.isVisible {
            panel.orderOut(nil)
            viewModel.closeLoupe()
        } else {
            panel.orderFront(nil)
        }
    }

    func setLoupeVisible(_ visible: Bool) {
        if !visible {
            loupePanel?.orderOut(nil)
            loupePanel?.contentView = nil
            return
        }
        if loupePanel == nil {
            let loupeW: CGFloat = 676
            let loupeH: CGFloat = 468
            let hudFrame = panel.frame
            let screenFrame = (panel.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let x = max(screenFrame.minX + 16, hudFrame.minX - loupeW - 14)
            let y = min(screenFrame.maxY - loupeH - 16, max(screenFrame.minY + 16, hudFrame.midY - loupeH / 2))

            let lp = LoupePanel(
                contentRect: NSRect(x: x, y: y, width: loupeW, height: loupeH),
                styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            lp.title = "大图检视"
            lp.titleVisibility = .hidden
            lp.titlebarAppearsTransparent = true
            lp.isMovableByWindowBackground = true
            lp.isFloatingPanel = true
            lp.level = .floating
            lp.hidesOnDeactivate = false
            lp.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            lp.appearance = nsAppearance(for: viewModel.appearanceMode)
            lp.standardWindowButton(.miniaturizeButton)?.isHidden = true
            lp.standardWindowButton(.zoomButton)?.isHidden = true
            lp.onEscape = { [weak self] in
                self?.viewModel.closeLoupe()
            }
            self.loupePanel = lp
        }
        if !(loupePanel?.contentView is NSHostingView<LoupeInspectorView>) {
            loupePanel?.contentView = NSHostingView(rootView: LoupeInspectorView(vm: viewModel))
        }
        loupePanel?.appearance = nsAppearance(for: viewModel.appearanceMode)
        loupePanel?.orderFront(nil)
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "camera.aperture", accessibilityDescription: AppBrand.displayName)
            button.action = #selector(statusItemClicked)
            button.target = self
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "显示 / 隐藏悬浮窗", action: #selector(menuToggleHUD), keyEquivalent: "")
        menu.addItem(withTitle: "拍摄当前项", action: #selector(menuCapture), keyEquivalent: "")
        menu.addItem(withTitle: "切换迷你折叠态", action: #selector(menuToggleMini), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "退出 \(AppBrand.displayName)", action: #selector(menuQuit), keyEquivalent: "q")
        for m in menu.items {
            m.target = self
        }
        item.menu = menu
        self.statusItem = item
    }

    @objc private func statusItemClicked() {
        toggleHUD()
    }

    @objc private func menuToggleHUD() {
        toggleHUD()
    }

    @objc private func menuCapture() {
        Task { await viewModel.captureCurrent() }
    }

    @objc private func menuToggleMini() {
        viewModel.toggleMiniMode()
    }

    @objc private func menuQuit() {
        NSApplication.shared.terminate(nil)
    }
}

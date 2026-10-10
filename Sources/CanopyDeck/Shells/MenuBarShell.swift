import AppKit
import CanopyDeckKit
import SwiftUI

/// 菜单栏外壳。状态一行画在图标旁边，命令放进菜单。关掉之后只留重新启用和退出。
@MainActor
final class MenuBarShell: NSObject, CanopyPlugin, NSMenuDelegate, NSWindowDelegate, @unchecked Sendable {
    let id = ShellID.menuBar
    let displayName = "菜单栏"

    private var statusItem: NSStatusItem?
    private var refreshTimer: Timer?
    /// 菜单正在跟踪时不能拆菜单项，也不能关岛窗口。
    private var menuOpen = false
    private var settingsWindow: NSWindow?
    private var contentPanel: NSPanel?

    func activate(_ kernel: Kernel) {
        kernel.addResultHandler(id: id) { [weak self] _, _, _ in
            self?.rebuild()
        }
        ensureItem()
        startRefresh()
    }

    func deactivate() {
        Kernel.shared.removeResultHandler(id: id)
        ensureItem()
    }

    func ensureItem() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = item.button {
                button.image = StatusItemIcon.statusImage
                button.image?.accessibilityDescription = "CanopyDeck"
            }
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
        }
        rebuild(force: true)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // 菜单已经打开后再拆掉条目，这次点击会丢，表现为开关要点两次。
        guard !menuOpen else { return }
        rebuild(force: true)
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
    }

    /// 菜单跟踪使用单独的 RunLoop 模式。默认模式要等这次点击结束才执行。
    private func performAfterMenuTracking(_ work: @escaping @MainActor () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated(work)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    private func startRefresh() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.menuOpen else { return }
                self.rebuild()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func rebuild(force: Bool = false) {
        guard force || !menuOpen else { return }
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()
        let kernel = Kernel.shared
        let enabled = kernel.isEnabled(id)
        if enabled {
            let leading = kernel.assignedStatuses().leading
            let indicator = leading?.indicator ?? ""
            statusItem?.button?.title = indicator.isEmpty ? "" : " \(indicator)"
            if kernel.statuses.isEmpty {
                menu.addItem(disabledItem("没有正在登记的状态"))
            } else {
                for status in kernel.statuses {
                    menu.addItem(disabledItem(statusMenuTitle(status)))
                }
            }
            menu.addItem(.separator())
            if kernel.commands.isEmpty {
                menu.addItem(disabledItem("没有命令"))
            } else {
                for command in kernel.commands {
                    let item = NSMenuItem(title: command.title, action: #selector(runCommand(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = command.id
                    menu.addItem(item)
                }
            }
            if !kernel.lastResultMessage.isEmpty {
                menu.addItem(.separator())
                menu.addItem(disabledItem(kernel.lastResultMessage))
            }
            if !kernel.panels.isEmpty {
                menu.addItem(.separator())
                menu.addItem(disabledItem("面板"))
                for panel in kernel.panels {
                    let item = NSMenuItem(title: panel.title, action: #selector(openPanel(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = panel.id
                    menu.addItem(item)
                }
            }
        } else {
            statusItem?.button?.title = ""
            let resume = NSMenuItem(title: "启用菜单栏", action: #selector(enableSelf), keyEquivalent: "")
            resume.target = self
            menu.addItem(resume)
        }
        menu.addItem(.separator())
        let notchOn = kernel.isEnabled(ShellID.notch)
        let notch = NSMenuItem(
            title: notchOn ? "关闭刘海" : "打开刘海",
            action: #selector(toggleNotch),
            keyEquivalent: ""
        )
        notch.target = self
        menu.addItem(notch)
        let settings = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        let version = NSMenuItem(title: AppVersion.menuTitle, action: nil, keyEquivalent: "")
        menu.addItem(version)
        let quit = NSMenuItem(title: "退出 CanopyDeck", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    /// 菜单列表可以同时放下标题和指标。图标旁边只放指标。
    private func statusMenuTitle(_ status: StatusContribution) -> String {
        if status.indicator.isEmpty || status.indicator == status.text {
            return status.text
        }
        if status.text.isEmpty {
            return status.indicator
        }
        return "\(status.text) \(status.indicator)"
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    @objc private func runCommand(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Task { await Kernel.shared.performCommand(id) }
    }

    @objc private func enableSelf() {
        Kernel.shared.setEnabled(true, id: id)
    }

    @objc private func toggleNotch() {
        let enable = !Kernel.shared.isEnabled(ShellID.notch)
        performAfterMenuTracking {
            Kernel.shared.setEnabled(enable, id: ShellID.notch)
            self.rebuild()
        }
    }

    @objc private func openSettings() {
        performAfterMenuTracking {
            self.presentSettings()
        }
    }

    @objc private func openPanel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        performAfterMenuTracking {
            self.presentPanel(id: id)
        }
    }

    func presentSettings() {
        if settingsWindow == nil {
            settingsWindow = makeSettingsWindow()
        }
        AppActivation.setSettingsWindowVisible(true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        AppActivation.setSettingsWindowVisible(false)
    }

    private func makeSettingsWindow() -> NSWindow {
        let host = NSHostingView(rootView: SettingsWindowView())
        host.frame = NSRect(
            x: 0,
            y: 0,
            width: SettingsWindowMetrics.WIDTH,
            height: SettingsWindowMetrics.HEIGHT
        )
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentMinSize = NSSize(
            width: SettingsWindowMetrics.MIN_WIDTH,
            height: SettingsWindowMetrics.MIN_HEIGHT
        )
        window.contentView = host
        window.setContentSize(host.frame.size)
        window.center()
        return window
    }

    private func presentPanel(id: String) {
        guard Kernel.shared.panels.contains(where: { $0.id == id }) else { return }
        let title = Kernel.shared.panels.first { $0.id == id }?.title ?? ""
        let host = NSHostingView(
            rootView: PanelContentView(panelID: id, fillsContainer: true)
                .frame(
                    width: FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH,
                    height: FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT
                )
                .background(Color.black)
        )
        let panel = contentPanel ?? makeFloatingPanel(title: title, content: host)
        panel.contentView = host
        panel.title = title
        contentPanel = panel
        orderFront(panel)
    }

    private func makeFloatingPanel(title: String, content: NSView) -> NSPanel {
        let panel = NSPanel(
            contentRect: content.frame,
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.backgroundColor = .black
        panel.level = .floating
        panel.contentView = content
        return panel
    }

    private func orderFront(_ panel: NSPanel) {
        if !panel.isVisible {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

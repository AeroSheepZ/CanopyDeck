import AppKit
import CanopyDeckKit

/// 按偏好决定 Dock 与顶部菜单。隐藏时平时是状态项；设置或项目列表窗口打开期间改为普通应用。
@MainActor
enum AppActivation {
    private static var settingsWindowVisible = false
    private static var projectsWindowVisible = false

    static func setSettingsWindowVisible(_ visible: Bool) {
        settingsWindowVisible = visible
        apply()
    }

    static func setProjectsWindowVisible(_ visible: Bool) {
        projectsWindowVisible = visible
        apply()
    }

    /// 读取当前偏好。仍有 L3 独立窗口打开时，即使选择隐藏，也保持普通应用。
    static func apply() {
        let hide = SettingsStore.shared.settings.hideDockIcon
        let hasWindow = settingsWindowVisible || projectsWindowVisible
        let policy: NSApplication.ActivationPolicy = (hide && !hasWindow) ? .accessory : .regular
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }
}

/// 编辑菜单的动作名。目标留空，由当前焦点沿着响应链处理。
@objc private protocol EditMenuActions {
    func undo(_ sender: Any?)
    func redo(_ sender: Any?)
    func cut(_ sender: Any?)
    func copy(_ sender: Any?)
    func paste(_ sender: Any?)
    func delete(_ sender: Any?)
    func selectAll(_ sender: Any?)
}

/// 屏幕顶部左侧菜单。状态项策略下系统不显示它，切到普通应用后才会出现。
@MainActor
enum AppMainMenu {
    static func install(target: AppDelegate) {
        let main = NSMenu()
        main.addItem(applicationItem(target: target))
        main.addItem(editItem())
        main.addItem(windowItem())
        NSApp.mainMenu = main
    }

    private static func applicationItem(target: AppDelegate) -> NSMenuItem {
        let menu = NSMenu(title: "CanopyDeck")
        menu.addItem(item(String(localized: "关于 CanopyDeck", bundle: .module), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "设置…", bundle: .module), action: #selector(AppDelegate.showSettings(_:)), key: ",", target: target))
        menu.addItem(.separator())
        let services = NSMenuItem(title: String(localized: "服务", bundle: .module), action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu()
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "隐藏 CanopyDeck", bundle: .module), action: #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        menu.addItem(item(
            String(localized: "隐藏其他", bundle: .module),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            key: "h",
            modifiers: [.command, .option],
            target: NSApp
        ))
        menu.addItem(item(String(localized: "显示全部", bundle: .module), action: #selector(NSApplication.unhideAllApplications(_:)), target: NSApp))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "退出 CanopyDeck", bundle: .module), action: #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))

        let top = NSMenuItem()
        top.submenu = menu
        return top
    }

    private static func editItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "编辑", bundle: .module))
        menu.addItem(item(String(localized: "撤销", bundle: .module), action: #selector(EditMenuActions.undo(_:)), key: "z"))
        menu.addItem(item(String(localized: "重做", bundle: .module), action: #selector(EditMenuActions.redo(_:)), key: "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "剪切", bundle: .module), action: #selector(EditMenuActions.cut(_:)), key: "x"))
        menu.addItem(item(String(localized: "复制", bundle: .module), action: #selector(EditMenuActions.copy(_:)), key: "c"))
        menu.addItem(item(String(localized: "粘贴", bundle: .module), action: #selector(EditMenuActions.paste(_:)), key: "v"))
        menu.addItem(item(String(localized: "删除", bundle: .module), action: #selector(EditMenuActions.delete(_:))))
        menu.addItem(item(String(localized: "全选", bundle: .module), action: #selector(EditMenuActions.selectAll(_:)), key: "a"))
        let top = NSMenuItem()
        top.submenu = menu
        return top
    }

    private static func windowItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "窗口", bundle: .module))
        menu.addItem(item(String(localized: "最小化", bundle: .module), action: #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item(String(localized: "缩放", bundle: .module), action: #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "关闭", bundle: .module), action: #selector(NSWindow.performClose(_:)), key: "w"))
        let top = NSMenuItem()
        top.submenu = menu
        NSApp.windowsMenu = menu
        return top
    }

    private static func item(
        _ title: String,
        action: Selector,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        item.target = target
        return item
    }
}

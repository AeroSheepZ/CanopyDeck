import AppKit
import CanopyDeckKit

/// 按偏好决定 Dock 与顶部菜单。隐藏时平时是状态项；设置窗口打开期间改为普通应用。
@MainActor
enum AppActivation {
    private static var settingsWindowVisible = false

    static func setSettingsWindowVisible(_ visible: Bool) {
        settingsWindowVisible = visible
        apply()
    }

    /// 读取当前偏好。设置窗口仍然开着时，即使选择隐藏，也保持普通应用。
    static func apply() {
        let hide = SettingsStore.shared.settings.hideDockIcon
        let policy: NSApplication.ActivationPolicy = (hide && !settingsWindowVisible) ? .accessory : .regular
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
        menu.addItem(item("关于 CanopyDeck", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), target: NSApp))
        menu.addItem(.separator())
        menu.addItem(item("设置…", action: #selector(AppDelegate.showSettings(_:)), key: ",", target: target))
        menu.addItem(.separator())
        let services = NSMenuItem(title: "服务", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu()
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())
        menu.addItem(item("隐藏 CanopyDeck", action: #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        menu.addItem(item(
            "隐藏其他",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            key: "h",
            modifiers: [.command, .option],
            target: NSApp
        ))
        menu.addItem(item("显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), target: NSApp))
        menu.addItem(.separator())
        menu.addItem(item("退出 CanopyDeck", action: #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))

        let top = NSMenuItem()
        top.submenu = menu
        return top
    }

    private static func editItem() -> NSMenuItem {
        let menu = NSMenu(title: "编辑")
        menu.addItem(item("撤销", action: #selector(EditMenuActions.undo(_:)), key: "z"))
        menu.addItem(item("重做", action: #selector(EditMenuActions.redo(_:)), key: "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("剪切", action: #selector(EditMenuActions.cut(_:)), key: "x"))
        menu.addItem(item("复制", action: #selector(EditMenuActions.copy(_:)), key: "c"))
        menu.addItem(item("粘贴", action: #selector(EditMenuActions.paste(_:)), key: "v"))
        menu.addItem(item("删除", action: #selector(EditMenuActions.delete(_:))))
        menu.addItem(item("全选", action: #selector(EditMenuActions.selectAll(_:)), key: "a"))
        let top = NSMenuItem()
        top.submenu = menu
        return top
    }

    private static func windowItem() -> NSMenuItem {
        let menu = NSMenu(title: "窗口")
        menu.addItem(item("最小化", action: #selector(NSWindow.performMiniaturize(_:)), key: "m"))
        menu.addItem(item("缩放", action: #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("关闭", action: #selector(NSWindow.performClose(_:)), key: "w"))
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

import Foundation

extension Kernel {
    /// 构造内置工具插件定义（纯数据与对象构造，不激活也不注册系统热键，便于单测验证声明契约）。
    public static func makeBuiltInToolPlugins() -> [ExternalToolPlugin] {
        [
            ExternalToolPlugin(
                id: "com.canopydeck.plugin.openinterminal",
                displayName: String(localized: "在终端打开", bundle: .module),
                executableName: "CanopyOpenInTerminal",
                serviceDependencies: ["com.canopydeck.service.finder"],
                defaultOpenShortcut: "ctrl+opt+o"
            ),
            // 剪贴板只提醒，不预留指标位。
            ExternalToolPlugin(
                id: "com.canopydeck.plugin.clipboard",
                displayName: String(localized: "剪贴板", bundle: .module),
                executableName: "CanopyClipboard",
                defaultOpenShortcut: "ctrl+opt+v"
            ),
            ExternalToolPlugin(
                id: "com.canopydeck.plugin.airdrop",
                displayName: String(localized: "暂存架", bundle: .module),
                executableName: "CanopyAirDrop",
                defaultOpenShortcut: "ctrl+opt+d"
            ),
            ExternalToolPlugin(
                id: "com.canopydeck.plugin.ports",
                displayName: String(localized: "端口", bundle: .module),
                executableName: "CanopyPorts",
                defaultOpenShortcut: "ctrl+opt+p"
            ),
            ExternalToolPlugin(
                id: "com.canopydeck.plugin.services",
                displayName: String(localized: "开发服务", bundle: .module),
                executableName: "CanopyServices",
                publishesStatus: true,
                receivesScanDirectories: true,
                defaultOpenShortcut: "ctrl+opt+s"
            )
        ]
    }

    /// 装上与窗口无关的服务和工具进程。外壳由应用入口安装。
    public func installBuiltInTools() {
        PortServiceAssociation.install(on: self)
        install(HotKeyServicePlugin())
        install(FinderServicePlugin())
        for tool in Self.makeBuiltInToolPlugins() {
            install(tool)
        }
    }
}
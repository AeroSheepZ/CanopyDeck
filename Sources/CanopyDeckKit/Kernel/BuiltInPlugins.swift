import Foundation

extension Kernel {
    /// 装上与窗口无关的服务和工具进程。外壳由应用入口安装。
    public func installBuiltInTools() {
        install(HotKeyServicePlugin())
        install(FinderServicePlugin())
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.syspulse",
            displayName: String(localized: "系统监控", bundle: .module),
            executableName: "CanopySysPulse",
            publishesStatus: true
        ))
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.openinterminal",
            displayName: String(localized: "在终端打开", bundle: .module),
            executableName: "CanopyOpenInTerminal",
            serviceDependencies: ["com.canopydeck.service.finder"]
        ))
        // 剪贴板只提醒，不预留指标位。
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.clipboard",
            displayName: String(localized: "剪贴板", bundle: .module),
            executableName: "CanopyClipboard"
        ))
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.airdrop",
            displayName: String(localized: "暂存架", bundle: .module),
            executableName: "CanopyAirDrop"
        ))
    }
}
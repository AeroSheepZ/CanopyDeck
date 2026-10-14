import Foundation

extension Kernel {
    /// 装上与窗口无关的服务和工具进程。外壳由应用入口安装。
    public func installBuiltInTools() {
        install(HotKeyServicePlugin())
        install(FinderServicePlugin())
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.syspulse",
            displayName: "系统监控",
            executableName: "CanopySysPulse",
            publishesStatus: true
        ))
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.openinterminal",
            displayName: "在终端打开",
            executableName: "CanopyOpenInTerminal",
            serviceDependencies: ["com.canopydeck.service.finder"]
        ))
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.clipboard",
            displayName: "剪贴板",
            executableName: "CanopyClipboard",
            publishesStatus: true
        ))
        install(ExternalToolPlugin(
            id: "com.canopydeck.plugin.airdrop",
            displayName: "AirDrop",
            executableName: "CanopyAirDrop"
        ))
        install(ScriptFolderPlugin())
    }
}
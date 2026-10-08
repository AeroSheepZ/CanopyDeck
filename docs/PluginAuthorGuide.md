# CanopyDeck 插件开发者手册（Plugin Author Guide）

本文档是面向 **CanopyDeck** 第三方扩展开发者的官方权威指南，详细阐述基于 `CanopyPluginSPI` 的插件架构、契约协议、声明式 UI 树构建、状态快照推送、偏好配置、生命周期管理、打包规范与签名策略。

---

## 目录

1. [核心架构与设计哲学](#1-核心架构与设计哲学)
2. [快速上手：最小插件项目](#2-快速上手最小插件项目)
3. [SPI 契约与服务实现](#3-spi-契约与服务实现)
4. [声明式 UI 描述树 (PluginContent)](#4-声明式-ui-描述树-plugincontent)
5. [两翼指示器与实况仲裁 (Indicator & Snapshot)](#5-两翼指示器与实况仲裁-indicator--snapshot)
6. [命令层与全局快捷键 (Commands & HotKeys)](#6-命令层与全局快捷键-commands--hotkeys)
7. [配置 Schema 与偏好体系 (Preferences)](#7-配置-schema-与偏好体系-preferences)
8. [多屏生命周期与闲置退出 (Lifecycle & Power)](#8-多屏生命周期与闲置退出-lifecycle--power)
9. [打包、签名与调试部署 (Packaging & Signing)](#9-打包签名与调试部署-packaging--signing)

---

## 1. 核心架构与设计哲学

CanopyDeck 坚守**逻辑进程隔离**与**主进程流体渲染**的纯净双进程拓扑：

```
CanopyDeck 宿主进程 (Main Process)              插件子进程 (XPC Process)
┌────────────────────────────────────┐          ┌─────────────────────────────┐
│ 120Hz 流体弹簧形变 / SwiftUI 渲染树 │          │ CanopyPluginService         │
│ 像素级 Hit-Test / 手势直通底层      │          │  · 业务逻辑 / 网络请求 / 计时器│
├────────────────────────────────────┤  NSXPC   │  · 状态快照与指示器计算     │
│ PluginRegistry (生命周期/仲裁/扫描) │ ═══════► ├─────────────────────────────┤
│ PluginLiveSurface (声明式 UI 映射)  │  Codable │  · onExpand/onCollapse      │
│ SettingsStore (偏好持久化/Keychain) │ ◄═══════ │    (展开计数见 AGENTS.md 2.8) │
└────────────────────────────────────┘  数据包   │  · shutdownRequest (闲置退出)│
                                                └─────────────────────────────┘
```

### 核心铁律

1. **渲染不跨进程（绝对红线）**：
   - 插件进程仅运行纯业务逻辑与数据计算，绝不接触任何 SwiftUI 视图树或 AppKit 控件；
   - 跨进程（NSXPC）传输的永远是 **Codable 数据包**（`PluginSnapshot`, `PluginContent`, `PluginCommandResult`）；
   - 宿主主进程以 120Hz 实时同步直读并映射渲染，确保绝无跨进程卡顿或帧撕裂。
2. **零面孔铁律（岛随内容醒来）**：
   - 耳翼是否画出以 `IslandSurface.compactWingVisibility(settings:)` 为准（`AGENTS.md` 3.1）；
   - 插件推送指示内容后，耳翼按该判定长出。
3. **收起与退出**（何时收到通知以 `AGENTS.md` 2.8 为准，此处不另定条件）：
   - 收到 `onCollapse` 后挂起为展开页准备的高频计时器；耳翼指示还在时只保留慢更新；
   - 收到 `shutdownRequest()` 后主动退出进程。

---

## 2. 快速上手：最小插件项目

### 2.1 Package.swift 声明

插件工程为标准 Swift Executable，依赖 `CanopyPluginSPI`：

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MyDemoPlugin",
    platforms: [.macOS(.v14)],
    dependencies: [
        // 引用 CanopyDeck 仓库中的 CanopyPluginSPI 库 target
        .package(path: "../CanopyDeck")
    ],
    targets: [
        .executableTarget(
            name: "MyDemoPlugin",
            dependencies: [
                .product(name: "CanopyPluginSPI", package: "CanopyDeck")
            ]
        )
    ]
)
```

### 2.2 启动主入口 (main.swift)

插件启动后通过 `NSXPCListener` 建立匿名 Endpoint 并与宿主建立双向通信：

```swift
import Foundation
import CanopyPluginSPI

@main
struct PluginApp {
    static func main() {
        let service = MyDemoPluginService()
        let listener = NSXPCListener.anonymous()
        let delegate = PluginListenerDelegate(service: service)
        listener.delegate = delegate
        listener.resume()
        
        // 向宿主握手并进入 RunLoop
        RunLoop.main.run()
    }
}

final class PluginListenerDelegate: NSObject, NSXPCListenerDelegate {
    let service: CanopyPluginService
    init(service: CanopyPluginService) { self.service = service }
    
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let bridge = CanopyPluginServiceXPCBridge(target: service)
        connection.exportedInterface = NSXPCInterface(with: CanopyPluginServiceXPCProtocol.self)
        connection.exportedObject = bridge
        connection.remoteObjectInterface = NSXPCInterface(with: CanopyPluginHostXPCProtocol.self)
        connection.resume()
        return true
    }
}
```

---

## 3. SPI 契约与服务实现

每个插件必须实现 `CanopyPluginService` 协议：

```swift
import Foundation
import CanopyPluginSPI

final class MyDemoPluginService: CanopyPluginService, @unchecked Sendable {
    private var host: PluginHost?
    private var isExpanded: Bool = false
    
    func setHost(_ host: PluginHost) {
        self.host = host
    }
    
    // MARK: - 1. 握手与静态描述
    
    func descriptor(apiVersion: Int) async throws -> PluginDescriptor {
        guard apiVersion == CanopyPluginXPCConstants.currentAPIVersion else {
            throw CanopyPluginXPCError.versionMismatch
        }
        
        return PluginDescriptor(
            manifest: PluginManifest(
                id: "com.example.mydemoplugin",
                name: "示例微甲板",
                description: "提供极速系统概览与快捷动作",
                version: "1.0.0",
                author: "Developer",
                iconSystemName: "sparkles",
                priority: .contextualMedia // 优先级决定冲突仲裁
            ),
            preferenceSchema: PreferenceSchema(fields: [
                .toggle(id: "autoRefresh", label: "自动刷新", defaultValue: true)
            ]),
            commands: [
                PluginCommand(
                    id: "quickClean",
                    name: "一键清理",
                    iconSystemName: "trash",
                    shortcut: "cmd+shift+c"
                )
            ],
            indicator: PluginIndicatorSpec(
                hasLeading: true,
                hasTrailing: false,
                defaultIconSystemName: "sparkles"
            ),
            preferredExpandedSize: PluginSize(width: 480, height: 160),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
    }
    
    // MARK: - 2. 命令执行通道
    
    func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        if commandID == "quickClean" {
            // 执行业务操作并返回结果
            return PluginCommandResult(
                message: "系统缓存已成功清理！"
            )
        }
        return PluginCommandResult(message: "未知命令")
    }
    
    // MARK: - 3. UI 交互动作响应
    
    func perform(action: PluginAction) async throws -> PluginCommandResult {
        if action.actionID == "refresh_data" {
            // 用户点击了刷新按钮，重新计算并返回新界面
            let newContent = PluginContent.card(title: "状态已更新", subtitle: "刚刚", children: [
                .text("一切运行正常", style: PluginTextStyle(color: "#00FF00", bold: true))
            ])
            return PluginCommandResult(snapshot: PluginSnapshot(mainContent: newContent))
        }
        return PluginCommandResult()
    }
    
    // MARK: - 4. 生命周期通道 (docs 4.2)
    
    func onExpand(displayID: UInt32) {
        self.isExpanded = true
        // 唤醒高频定时器或刷新状态
    }
    
    func onCollapse(displayID: UInt32) {
        self.isExpanded = false
        // 挂起为展开页准备的高频计时器；耳翼指示还在时只保留慢更新（AGENTS.md 2.8）
    }
    
    func shutdownRequest() {
        // 释放全部系统资源并优雅退出
        exit(0)
    }
    
    // MARK: - 5. 偏好下发
    
    func applyPreferences(values: PluginPreferenceValues) {
        if case .bool(let enabled) = values["autoRefresh"] {
            // 应用用户配置
        }
    }
}
```

---

## 4. 声明式 UI 描述树 (PluginContent)

宿主根据插件推送的 `PluginContent` 递归渲染为原生 SwiftUI 组件，统一遵循 `FluidTheme` 视觉度量规范：

### 常用内容节点

```swift
// 1. 纯文本与样式
let text = PluginContent.text("CPU 使用率: 12%", style: PluginTextStyle(
    fontSize: 13,
    color: "#FFFFFF",
    opacity: 0.9,
    bold: true
))

// 2. 指标数据行 (Key-Value)
let row = PluginContent.row(
    label: "上传速度",
    value: "1.2 MB/s",
    iconSystemName: "arrow.up.circle.fill"
)

// 3. 卡片容器 (带圆角与半透明毛玻璃底座)
let card = PluginContent.card(
    title: "网络监视器",
    subtitle: "Wi-Fi 5GHz",
    children: [row]
)

// 4. 交互按钮 (点击后触发 perform(action:))
let button = PluginContent.button(
    id: "refresh_data",
    label: "立即刷新",
    iconSystemName: "arrow.clockwise",
    isDestructive: false
)

// 5. 水平 / 垂直排布
let layout = PluginContent.hstack(spacing: 8, children: [
    card,
    button
])
```

---

## 5. 两翼指示器与实况仲裁 (Indicator & Snapshot)

### 5.1 推送状态快照

插件在初始化完成或数据变化时，经 `host.publish(snapshot:)` 推送最新数据：

```swift
let snapshot = PluginSnapshot(
    indicatorContent: PluginIndicatorContent(
        text: "85%",
        iconSystemName: "bolt.fill",
        tintColor: "#FFCC00"
    ),
    mainContent: layout
)
host?.publish(snapshot: snapshot)
```

### 5.2 激活仲裁与 isEngaged

- 当插件正在执行活跃任务（如播放中、计时中、下载中）时，调用 `host.update(engaged: true)`；
- 仲裁规则：
  - 持有实况（`isEngaged == true`）的插件中优先级最高者胜出占据灵动岛展开画幅；
  - 优先级顺序：`physicalInteraction` > `contextualMedia` > `passiveStatus`；
  - 全部无实况时，灵动岛遵循**零面孔铁律**（展开态呈现空态引导卡片，不伪造兜底面孔）。

---

## 6. 命令层与全局快捷键 (Commands & HotKeys)

插件可声明多个离散命令，宿主自动将其注入右耳翼面板切换区并注册全局热键：

```swift
PluginCommand(
    id: "searchSnippet",
    name: "搜索代码片段",
    iconSystemName: "magnifyingglass",
    shortcut: "cmd+shift+f" // 规范快捷键字符串
)
```

- **快捷键规范**：由修饰键（`cmd`, `shift`, `option`, `ctrl`）与字符键用 `+` 拼接，字母统一小写；
- **冲突处理**：若快捷键已被其他插件优先占用，宿主遵循 Fail-Fast 阻断并在设置面板显式警示用户裁决；
- **吞键与返回**：热键由宿主在系统级注册，命中后前台应用收不到该键（`docs/PluginSystemDesign.md` 5.3）。命令或动作带回的新主槽内容由宿主压入返回栈，返回按钮由宿主画在右耳翼，插件不提供关闭控件。

---

## 7. 配置 Schema 与偏好体系 (Preferences)

无需手写 UI 设置页面，声明 `PreferenceSchema` 即可自动在灵动岛设置面板生成表单：

```swift
let schema = PreferenceSchema(fields: [
    .toggle(id: "enableNotifications", label: "通知提醒", defaultValue: true),
    .stepper(id: "refreshInterval", label: "刷新间隔", min: 1, max: 60, step: 1, defaultValue: 5),
    .text(id: "serverURL", label: "服务器地址", placeholder: "https://api.example.com", defaultValue: ""),
    .secure(id: "apiToken", label: "API 密钥 (Keychain 隔离)", placeholder: "输入 Token"),
    .picker(id: "themeMode", label: "色彩模式", options: [
        PreferenceOption(value: "dark", label: "深色"),
        PreferenceOption(value: "auto", label: "跟随系统")
    ], defaultValue: "dark")
])
```

- **敏感凭据隔离**：声明为 `.secure` 的字段，宿主一律将其存入 macOS 系统级 Keychain，绝不以明文落盘至配置文件。

---

## 8. 多屏生命周期与闲置退出 (Lifecycle & Power)

### 8.1 多屏引用计数

计数规则、`displayID` 只标识推动边界的那块屏、以及何时派发 `shutdownRequest`，一律以 `AGENTS.md` 2.8 为准。拔出处于展开态的显示器时，宿主补发收起，避免计数泄漏。

### 8.2 闲置资源回收 (shutdownRequest)

宿主在 `AGENTS.md` 2.8 规定的时机，以及用户停用该插件时，下发 `shutdownRequest()`。插件收到后主动退出进程。已经收到该消息之后的退出是正常退出。

---

## 9. 打包、签名与调试部署 (Packaging & Signing)

### 9.1 Bundle 产物目录结构

插件最终打包为 `.canopyplugin` bundle：

```
MyPlugin.canopyplugin/
└── Contents/
    ├── Info.plist
    └── MacOS/
        └── MyPlugin (可执行二进制)
```

#### Info.plist 声明规范

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.example.myplugin</string>
    <key>CFBundleExecutable</key>
    <string>MyPlugin</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
    <key>PluginAPIVersion</key>
    <integer>1</integer>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
```

### 9.2 自动化打包脚本

可以使用仓库提供的打包辅助工具完成编译与组装：

```bash
# 编译并组装为 .canopyplugin Bundle
bash scripts/build_plugin.sh --path /path/to/PluginProject --name MyPlugin
```

### 9.3 签名与安装部署

- **本地开发调试**：
  - 放置于开发插件目录：`~/Library/Application Support/CanopyDeck/Plugins-Dev`；
  - 宿主接受 Ad-hoc 签名（`codesign -s -`），首次信任后宿主对该 bundle 进行 **cdhash 钉扎**，保护代码防篡改。
- **正式发布部署**：
  - 放置于用户插件目录：`~/Library/Application Support/CanopyDeck/Plugins`；
  - 宿主强制校验有效身份签名（Developer ID 或 本地持有证书），签名主体必须与 `CFBundleIdentifier` 匹配。

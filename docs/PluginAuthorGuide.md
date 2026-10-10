# CanopyDeck 插件开发者手册（Plugin Author Guide）

本文档是面向 **CanopyDeck** 第三方扩展开发者的官方权威指南，详细阐述基于 `CanopyPluginSPI` 的插件架构、契约协议、声明式 UI 树构建、状态快照推送、偏好配置、生命周期管理、打包规范与签名策略。

---

## 目录

1. [核心架构与设计哲学](#1-核心架构与设计哲学)
2. [快速上手：最小插件项目](#2-快速上手最小插件项目)
3. [SPI 契约与服务实现](#3-spi-契约与服务实现)
4. [声明式 UI 描述树 (PluginContent)](#4-声明式-ui-描述树-plugincontent)
5. [主槽与快照 (Main Slot & Snapshot)](#5-主槽与快照-main-slot--snapshot)
6. [命令层与全局快捷键 (Commands & HotKeys)](#6-命令层与全局快捷键-commands--hotkeys)
7. [配置 Schema 与偏好体系 (Preferences)](#7-配置-schema-与偏好体系-preferences)
8. [多屏生命周期与闲置退出 (Lifecycle & Power)](#8-多屏生命周期与闲置退出-lifecycle--power)
9. [打包、签名与调试部署 (Packaging & Signing)](#9-打包签名与调试部署-packaging--signing)

---

## 1. 核心架构与设计哲学

CanopyDeck 坚守**逻辑进程隔离**与**主进程流体渲染**的纯净双进程拓扑：

```
CanopyDeck 宿主进程 (Main Process)              插件子进程
┌────────────────────────────────────┐          ┌─────────────────────────────┐
│ 120Hz 流体弹簧形变 / SwiftUI 渲染树 │          │ CanopyPluginService         │
│ 像素级 Hit-Test / 手势直通底层      │          │  · 业务逻辑 / 网络请求 / 计时器│
├────────────────────────────────────┤  分帧管道 │  · 状态快照与指示器计算     │
│ PluginRegistry (生命周期/仲裁/扫描) │ ═══════► ├─────────────────────────────┤
│ PluginLiveSurface (声明式 UI 映射)  │  Codable │  · onExpand/onCollapse      │
│ SettingsStore (偏好持久化/Keychain) │ ◄═══════ │    (展开计数见 AGENTS.md 2.8) │
└────────────────────────────────────┘  数据包   │  · shutdownRequest (闲置退出)│
                                                └─────────────────────────────┘
```

通道形态以 `docs/PluginSystemDesign.md` 3.2 为准。本手册不另定一套。

### 核心铁律

1. **渲染不跨进程**：以 `AGENTS.md` 2.8 为准，此处不复述。
2. **展开第一页是启动器**：
   - 紧凑态指示器的排布见 `AGENTS.md` 3.1；
   - 插件只设计主槽。耳翼由宿主绘制，不要在快照里提交耳翼内容。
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

插件启动后把服务接到分帧通道上。宿主拉起进程并占用标准输入输出，插件不要往这两条流上另写日志。

```swift
import Foundation
import CanopyPluginSPI

@main
struct PluginApp {
    static func main() {
        let service = MyDemoPluginService()
        let transport = PluginPipeServiceTransport(service: service)
        service.setHost(transport.hostClient)
        transport.run()
    }
}
```

---

## 3. SPI 契约与服务实现

每个插件必须实现 `CanopyPluginService` 协议。下面的 `expandedWidth` / `expandedHeight` 是插件自己的具名常量。宿主把 `preferredExpandedSize` 送进 `IslandLayoutEngine` 并钳制到引擎已有上下限（`docs/PluginSystemDesign.md` 里该字段的说明）。

```swift
import Foundation
import CanopyPluginSPI

final class MyDemoPluginService: CanopyPluginService, @unchecked Sendable {
    private var host: (any PluginHost)?
    private var isExpanded: Bool = false

    func setHost(_ host: (any PluginHost)?) {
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
                description: "提供系统概览与快捷动作",
                iconSystemName: "sparkles",
                priority: .contextualMedia
            ),
            preferenceSchema: PreferenceSchema(fields: [
                .toggle(id: "autoRefresh", label: "自动刷新", defaultValue: true)
            ]),
            commands: [
                PluginCommand(
                    id: "quickClean",
                    name: "一键清理",
                    iconSystemName: "trash",
                    description: "清理示例缓存",
                    shortcut: "cmd+shift+c"
                )
            ],
            indicator: PluginIndicatorSpec(defaultIconSystemName: "sparkles"),
            preferredExpandedSize: PluginSize(width: expandedWidth, height: expandedHeight),
            apiVersion: CanopyPluginXPCConstants.currentAPIVersion
        )
    }
    
    // MARK: - 2. 命令执行通道
    
    func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult {
        guard commandID == "quickClean" else {
            throw CanopyPluginXPCError.invalidResponse
        }
        // 只有说明、没有快照：宿主压入一页。见设计文档 5.3。
        return PluginCommandResult(message: "系统缓存已清理")
    }

    func perform(action: PluginAction) async throws -> PluginCommandResult {
        guard action.actionID == "refresh" else {
            throw CanopyPluginXPCError.invalidResponse
        }
        let page = PluginContent.text("已刷新", style: PluginTextStyle())
        // 带快照：写回当前页，不新压一层。
        return PluginCommandResult(snapshot: PluginSnapshot(mainContent: page))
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

宿主根据插件推送的 `PluginContent` 递归渲染为原生 SwiftUI 组件。间距与字号只声明档位，像素由宿主映射 `FluidTheme`。插件不要内联字号、颜色或间距数值。

节点是 `stack`、`text`、`badge`、`divider`、`spacer`、`grid`、`form`、`list`、`action`、`wave`。没有 `row`、`card`、`button`、`hstack` 这几种写法。

```swift
let value = PluginContent.text(
    "42%",
    style: PluginTextStyle(fontScale: .readout, isBold: true)
)

let wave = PluginContent.wave(PluginWave(
    samples: [0.2, 0.45, 0.3],
    capacity: sampleCapacity,
    tone: .neutral
))

let refresh = PluginContent.action(PluginActionButton(
    actionID: "refresh",
    title: "立即刷新",
    iconSystemName: "arrow.clockwise"
))

let page = PluginContent.stack([
    PluginContent.grid([[value, wave]]),
    refresh
], spacing: .regular)
```

`sampleCapacity` 由插件自己的具名常量提供。波形采样归一到 0 到 1，宿主按 `capacity` 右对齐。语气只有 `neutral` 与 `warning`。

---

## 5. 主槽与快照 (Main Slot & Snapshot)

### 5.1 推送状态快照

插件在初始化完成或数据变化时，经 `host.publish(snapshot:)` 推送最新数据：

```swift
let snapshot = PluginSnapshot(
    indicatorContent: PluginIndicatorContent(
        text: "85%",
        iconSystemName: "bolt.fill"
    ),
    mainContent: page
)
host?.publish(snapshot: snapshot)
```

### 5.2 主槽与 isEngaged

- 用户从启动器打开本插件后，宿主才把 `mainContent` 画进主槽。没有 `mainContent` 时，宿主按命令清单画一页。
- 需要出现在启动器搜索框下方时，把 `PluginDescriptor.showsLauncherCard` 设为 true，并在快照里带上 `launcherContent`。这是摘要，不是把 `mainContent` 再贴一遍。谁真正常驻、名额和开关见 `AGENTS.md` 2.8。
- `indicatorContent` 会画进紧凑态耳翼。排布见 `AGENTS.md` 3.1，是否留住进程见 `AGENTS.md` 2.8。
- 当插件正在执行活跃任务（如播放中、计时中、下载中）时，调用 `host.update(engaged: true)`。`isEngaged` 不决定用户看见哪一页。
- 优先级顺序：`physicalInteraction` > `contextualMedia` > `passiveStatus`。这个顺序决定紧凑态指示器的位置，也决定搜索结果和列表的稳定排序，不抢展开页。

---

## 6. 命令层与全局快捷键 (Commands & HotKeys)

插件可声明多个离散命令。用户在启动器里搜索这些命令。打开本插件后，右耳翼只放本插件的命令。宿主注册全局热键。命令不是面板。插件不设计耳翼。

```swift
PluginCommand(
    id: "searchSnippet",
    name: "搜索代码片段",
    iconSystemName: "magnifyingglass",
    shortcut: "cmd+shift+f",
    presentation: .page,
    contexts: []
)
```

- **呈现**：`presentation` 取 `.page`、`.toast` 或 `.silent`。缺字段按 `.page`。三种的差别、定时驻留和返回栈见 `docs/PluginSystemDesign.md` 5.3，这里不复述。
- **上下文**：`contexts` 列出执行前要宿主代取的数据。`finderTargets` 的路径语义只写在设计文档 5.3。插件不得自己向访达发 Apple Event。宿主在启动器或本插件页面需要这份路径时，会调用 `applyLauncherContext`。插件只渲染宿主交来的路径或失败句。
- **快捷键规范**：由修饰键（`cmd`, `shift`, `option`, `ctrl`）与字符键用 `+` 拼接，字母统一小写，空格写 `space`。声明值是默认快捷键。用户可以在插件设置里改，清空后回到声明。启动器自己的默认快捷键是 `UserSettings.DEFAULT_LAUNCHER_SHORTCUT`。
- **冲突处理**：若快捷键已被其他插件优先占用，宿主阻断并在设置面板标出，供用户裁决。
- **吞键**：热键由宿主在系统级注册，命中后前台应用收不到该键。返回按钮由宿主画在右耳翼，插件不提供关闭控件。

---

## 7. 配置 Schema 与偏好体系 (Preferences)

无需手写 UI 设置页面。声明 `PreferenceSchema` 后，宿主在插件详情的「偏好」段画出这些字段。列表页只显示插件索引，不展开整张表单。快捷键不来自这份 schema，来自命令声明，由平台画成键帽。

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
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
```

`PluginAPIVersion` 由 `scripts/build_plugin.sh` 写入。未传 `--api-version` 时，脚本读取 `CanopyPluginXPCConstants.currentAPIVersion`。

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
- **仓库内插件**：`Plugins/` 下的插件由 `scripts/build_app.sh` 打进宿主的 `Resources/Plugins`，随应用一起签名。同一插件 ID 的取舍见 `AGENTS.md` 2.8。

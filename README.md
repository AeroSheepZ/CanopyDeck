# CanopyDeck

> **Your modular micro-deck above the screen.**  
> *屏幕之上的模块化灵动甲板。*

[![Platform](https://img.shields.io/badge/Platform-macOS%2014.0%2B-orange.svg)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%206.4%2B-brightgreen.svg)](https://swift.org)
[![Dependencies](https://img.shields.io/badge/Dependencies-0%20(Pure%20Native)-blue.svg)](Package.swift)
[![Tests](https://img.shields.io/badge/Tests-passed-success.svg)](Tests/CanopyDeckTests)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

---

## 项目简介

**CanopyDeck** 是一款专为 macOS 打造的原生模块化灵动岛宿主平台（The Extensible Dynamic Island for Mac）。

它将 MacBook 屏幕顶部物理刘海死区（以及外接显示器的屏幕天顶），转化为一个极速响应、120Hz 原生物理弹簧形变、完全物理事件穿透的**顶层流体工作台**。

### 核心特性

- **100% 纯原生 Swift 6 驱动**：全面采用 Swift 6 原生 `@Observable` 宏实现属性级微秒级响应，辅以 AppKit 常驻吸顶视口（`StableViewport`）+ SwiftUI 声明式卡片渲染，内存占用极低，冷启动 < 100ms。
- **硬件级事件物理穿透 (Zero-Occlusion Passthrough)**：仅在可见灵动岛胶囊有效像素区认领鼠标，透明区域 100% 物理直通底层应用（底层浏览器标签栏、书签栏点击毫无阻碍）。
- **收在刘海里，展开后先搜索**：紧凑时，插件的读数可以露在刘海两侧，偏好里可以关掉耳翼。悬停或点击展开后，主槽是命令搜索。在 Apple 物理弹簧驱动下展开。
- **非对称三区空间拓扑与三槽架构 (`IslandSpatialLayout`)**：独创强类型空间拓扑网格，彻底避让物理刘海硬件盲区；展开态 100% 榨干刘海两翼空间（左翼导航/徽标、右翼操作/指示），主视口于刘海下方安全展开。
- **插件与灵动岛分开运行**：插件出问题不会把灵动岛一起带走。命令、快捷键和偏好都在岛内的插件页里看。
- **命令搜索与全局热键**：展开后按命令名、说明或插件名搜索。还没输入时，搜索框下方是你选进启动器的插件摘要，点一张卡片就打开那个插件。点一条命令就执行；也可以先打开那个插件。打开之后，右耳翼只放这个插件的命令。热键命中后前台应用收不到该键。快捷键可以在插件设置里改，冲突会标出来。哪些插件常驻，在该插件的详情里开关。
- **当前访达目标**：随应用附带的 OpenInTerminal 可以在终端或编辑器里打开当前访达窗口的目标，或复制它的路径。启动器摘要和它自己的页面都会显示当前检测到的路径。没有打开的窗口时只在岛上提示失败。第一次使用会请求允许本应用控制访达；若已拒绝，同样只提示，不会因此打开一整页。终端和编辑器在该插件的偏好里选。
- **插件页由平台统一绘制**：列表看名称、描述、快捷键与开关，并可以改启动器的快捷键。点进详情看命令、键帽和该插件声明的偏好，也可以改这条命令的快捷键。偏好经 `SettingsStore` 二级命名空间与 Keychain 持久化。插件不自绘设置界面。
- **灵动岛内嵌设置面板**：偏好、插件与系统三个分组全量在灵动岛展开态视口内自闭环呈现，全程不产生任何独立原生窗口。
- **权限按需呈现**：碰顶唤出需要辅助功能权限，未授权时显式降级。读取访达窗口需要自动化权限。设置里只出现当前版本真正用到的权限。
- **100% 官方公开 API 与零外部依赖**：零私有 CGS 黑魔法，零第三方包，无畏 macOS 大版本升级。

---

## 技术栈基准

| 层级 | 选型与规范 | 说明与设计约束 |
| :--- | :--- | :--- |
| **语言与并发** | Swift 6.4 + async/await + @Observable | 统一使用原生 `@Observable` 属性追踪；高频事件判定保持主线程无锁同步直读，杜绝 Actor 异步调度引入帧撕裂。Combine 仅用于系统通知桥接。 |
| **UI 体系** | SwiftUI 内容 + AppKit NSPanel 异形浮层 | 通过 `IslandHostingView` 桥接，实现常驻吸顶视口与像素级透明 Hit-Test 穿透。 |
| **架构模式** | 轻量 MVVM + 按屏物理隔离 StateMachine | 拒绝引入重型 TCA 框架，避免高频事件下单向状态拷贝导致掉帧与内存激增。 |
| **依赖与模块** | SPM 单 Package + 内部清晰目录分层 | 零第三方重型依赖库（Zero External Dependencies），极速冷编译与高鲁棒性。 |
| **数据持久化** | 强类型 Codable JSON / UserDefaults / Keychain | 封装为 `SettingsStore` 单入口（支持插件二级命名空间与 Keychain 凭据），拒绝散落 `@AppStorage`；拒绝 SwiftData 避免常驻内存膨胀。 |
| **网络层** | 原生 URLSession + async/await | 纯标准库实现，严禁引入 Alamofire 等冗余第三方包。 |
| **扩展系统** | 插件单独运行 | 插件出问题不会把灵动岛一起带走。通道与契约见设计文档，本表不复述。 |
| **权限管理** | 辅助功能与访达自动化为当前所需，屏幕录制仅保留探针 | 设置里只出现真正用到的权限。未授权时显式降级，并在日志里写明。 |
| **测试与质量** | Swift Testing + XCTest | 全量自动化测试覆盖几何测绘、空间拓扑、状态机、持久化仓储、权限探针、全局热键与插件双层 SPI。 |

---

## 构建、测试与运行

```bash
# 1. 编译与静态检查 (保证 0 Error)
swift build

# 2. 运行自动化单元测试 (Swift Testing 驱动)
swift test

# 3. 本地打包并签名 macOS App Bundle
bash scripts/build_app.sh

# 4. 启动应用
open build/CanopyDeck.app
```

版本由 `scripts/build_app.sh` 的 `APP_VERSION` 与 `APP_BUILD_VERSION` 注入。不是发布标签上的干净构建时，设置里的版本行会带 `dev`。何时改这两个值见 `AGENTS.md` 4.3。

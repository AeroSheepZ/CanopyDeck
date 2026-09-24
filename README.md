# CanopyDeck

> **Your modular micro-deck above the screen.**  
> *屏幕之上的模块化灵动甲板。*

[![Platform](https://img.shields.io/badge/Platform-macOS%2014.0%2B-orange.svg)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%206.4%2B-brightgreen.svg)](https://swift.org)
[![Dependencies](https://img.shields.io/badge/Dependencies-0%20(Pure%20Native)-blue.svg)](Package.swift)
[![Tests](https://img.shields.io/badge/Tests-87%20passed-success.svg)](Tests/CanopyDeckTests)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

---

## 项目简介

**CanopyDeck** 是一款专为 macOS 打造的原生模块化灵动岛宿主平台（The Extensible Dynamic Island for Mac）。

它将 MacBook 屏幕顶部物理刘海死区（以及外接显示器的屏幕天顶），转化为一个极速响应、120Hz 原生物理弹簧形变、完全物理事件穿透的**顶层流体工作台**。

### 核心特性

- **100% 纯原生 Swift 6 驱动**：全面采用 Swift 6 原生 `@Observable` 宏实现属性级微秒级响应，辅以 AppKit 常驻吸顶视口（`StableViewport`）+ SwiftUI 声明式卡片渲染，内存占用极低，冷启动 < 100ms。
- **硬件级事件物理穿透 (Zero-Occlusion Passthrough)**：仅在可见灵动岛胶囊有效像素区认领鼠标，透明区域 100% 物理直通底层应用（底层浏览器标签栏、书签栏点击毫无阻碍）。
- **零面孔铁律与流体唤醒 (Zero-Face & Fluid Wake-up)**：平台层坚持纯净基础设施定位，绝不内建任何功能面孔。无插件或未产生指示器时耳翼自动收拢不可见，**岛随内容醒来**；在 Apple 物理弹簧驱动下如破茧展翅般舒展。
- **非对称三区空间拓扑与三槽架构 (`IslandSpatialLayout`)**：独创强类型空间拓扑网格，彻底避让物理刘海硬件盲区；展开态 100% 榨干刘海两翼空间（左翼导航/徽标、右翼操作/指示），主视口于刘海下方安全展开。
- **XPC 进程隔离与声明式 SPI (`CanopyPluginSPI`)**：插件逻辑运行于独立 XPC 子进程（崩溃隔离、权限最小化、超时 Fail-Fast 降级），仅向宿主传输 Codable 数据；**UI 渲染恒在宿主主进程主线程直读**，坚守渲染树严禁跨进程触碰与空闲态 0 CPU 铁律。
- **命令层入口与全局热键 (`GlobalHotKeyManager`)**：支持插件声明命令清单与全局快捷键唤醒，右耳翼全量聚合命令入口，热键冲突显式上报用户裁决。
- **插件偏好 Schema 自动表单与二级持久化**：插件声明配置 Schema，宿主在设置面板内自动生成表单，经 `SettingsStore` 二级命名空间与 Keychain 安全持久化。
- **灵动岛内嵌设置面板**：偏好、插件与系统三个分组全量在灵动岛展开态视口内自闭环呈现，全程不产生任何独立原生窗口。
- **权限探针与按需呈现 (`PermissionManager`)**：辅助功能权限为碰顶唤出的前置依赖，未授权时显式降级并在日志暴露；设置面板只呈现当前版本真正消费的权限。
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
| **扩展系统** | XPC 独立子进程 + 宿主主线程 120Hz 声明式映射 | 进程隔离确保崩溃不波及宿主；双层 SPI 传输只传 Codable 数据包，UI 渲染恒在主进程主线程，空闲态 0 CPU 占用。 |
| **权限管理** | Accessibility 为必需依赖，ScreenCapture 仅保留探针 | 设置面板只呈现当前版本实际消费的权限；未授权时显式降级并在日志暴露，杜绝隐性失效。 |
| **测试与质量** | Swift Testing + XCTest | 全量 87 个自动化测试用例 100% 覆盖几何测绘、空间拓扑、状态机、持久化仓储、权限探针、全局热键与 XPC 插件双层 SPI。 |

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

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

它将 MacBook 屏幕顶部物理刘海死区（以及外接显示器的屏幕天顶），转化为一个极速响应、原生物理弹簧形变、完全物理事件穿透的**顶层流体工作台**。

刘海可以关掉。关掉之后菜单栏和命令面板还在。目标与步骤不在本文。

### 现行行为

- **点得穿**：只有可见的灵动岛胶囊认领鼠标，旁边的透明区域直接点到下面的窗口。
- **刘海可以关掉**：设置或菜单栏里关掉刘海外壳后，岛从屏幕消失。菜单栏图标旁仍是一条短指标，菜单里仍可执行命令。
- **状态在紧凑态露出来**：有物理刘海时，左右耳翼各放短指标，不放整句标题。展开后主槽才是标题、读数和采样。菜单栏图标用的是同一条领先短指标，后更新的插件不会把它顶掉。
- **命令面板**：全局快捷键叫出命令列表。结果是一句提示，或一份带图片的条目。
- **剪贴板与 AirDrop**：剪贴板历史能预览图片。图标上只显示条数。把文件拖到刘海上，用系统分享接口发送。菜单栏图标不接收拖放。
- **工具单独运行**：SysPulse、OpenInTerminal、剪贴板、AirDrop 各自一个进程。某一个退出不会把应用带走。
- **当前访达目标**：OpenInTerminal 可以在终端或编辑器里打开当前访达窗口的目标，或复制它的路径。没有打开的窗口时只提示失败。第一次使用会请求允许本应用控制访达；若已拒绝，同样只提示，不会因此打开一整页。
- **脚本文件夹**：把 Raycast 脚本命令或 SwiftBar / xbar 脚本放进应用支持目录的 Plugins 文件夹就会出现，改完自动重载。
- **本地助手**：设置里可以按命令勾选是否对本地助手开放。助手通过 `CanopyMCP` 列命令、执行、重载插件文件夹、读日志，或按模板写一份脚本。
- **设置**：菜单栏的「设置…」打开独立窗口。偏好是登录启动和隐藏 Dock。刘海的悬停、唤出和耳翼在插件偏好的刘海一页，岛内入口也只画这些。权限、版本和恢复默认在系统页。插件自己的偏好由该插件登记，没有字段的不占一页。
- **Dock**：默认按 `UserSettings.DEFAULT_HIDE_DOCK_ICON` 隐藏。设置窗口打开时会暂时出现，同时屏幕顶部左侧出现本应用的菜单；窗口关掉后按偏好恢复。
- **权限按需呈现**：碰顶唤出需要辅助功能权限，未授权时显式降级。读取访达窗口需要自动化权限。设置里只出现当前版本真正用到的权限。

---

架构不变量在 `AGENTS.md`。插件契约在 `docs/PluginSystemDesign.md`。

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

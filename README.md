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

它把 MacBook 屏幕顶部的物理刘海变成一块吸顶的流体工作台。没有物理刘海的屏幕不显示刘海，实况在甲板里。

刘海可以关掉。关掉之后甲板还在。目标与步骤不在本文。

### 现行行为

- **点得穿**：只有可见的灵动岛胶囊认领鼠标，旁边的透明区域直接点到下面的窗口。
- **刘海可以关掉**：在设置的视图页关掉刘海后，屏幕上不再显示刘海。菜单栏图标旁仍是一条短指标，左键打开甲板。
- **指标和甲板可以关掉**：不拿走菜单栏图标。关掉后，图标旁不再显示指标，左键不再打开甲板。右键可以重新启用。
- **状态在紧凑态露出来**：有物理刘海时，左耳翼和菜单栏图标是选中的那条短指标。右耳翼只在出现提示、告警或严重时伸出。展开后主槽才是标题、读数、命令和面板。甲板画同一块内容。
- **召唤快捷键**：刘海开着时只展开刘海，否则只打开甲板。不切换当前插件。两面不会一起展开。
- **插件快捷键**：每个工具可以设一条打开快捷键，只把该插件展开到刘海或甲板。要看页面的指令快捷键同样只展开。直接执行的指令快捷键只跑动作，不打开刘海或甲板。都在插件页里该工具下面改。
- **剪贴板与暂存架**：剪贴板历史能预览图片。图标上只显示条数。把文件拖近屏幕顶部正中，刘海开着时岛展开成暂存架，刘海关着时打开甲板里的同一页。文件留在架上，左侧贴满高度的窄条可以用隔空投送或其他系统分享发出去。菜单栏图标不接收拖放。
- **工具单独运行**：系统监控、在终端打开、剪贴板、暂存架各自一个进程。某一个退出不会把应用带走。
- **外部工具**：设置的插件页顶部可以填写 `owner/repo` 或 GitHub 仓库链接来安装，也可以刷新带 topic `canopydeck-plugin` 的公开仓库。点安装才会下载。每一条都标成外部插件。已安装的在同一处更新，提交没变时不重新下载；登记没成功时原来的版本还在。也可以卸载，卸掉后才能再装。更新进行时不能卸载。装好后单独一个进程，下次启动会再拉起。仓库根上要有 `canopy.json`，并且这个提交的 Release 里要有清单写的可执行文件，否则装不上。
- **当前访达目标**：OpenInTerminal 可以在终端或编辑器里打开当前访达窗口的目标，或复制它的路径。没有打开的窗口时只提示失败。第一次使用会请求允许本应用控制访达；若已拒绝，同样只提示，不会因此打开一整页。
- **MCP**：设置的助手页按插件列出命令开关，决定本机助手能不能通过 MCP 列出并执行它。关掉不影响刘海、甲板和快捷键。助手还可以读取已登记的指标、读日志。
- **设置**：状态项的「设置…」打开独立窗口。偏好是登录启动和隐藏 Dock。视图页是刘海、菜单栏、召唤、悬停、收起和耳翼。菜单栏图标和左耳翼上的那条状态在左耳翼下面选。插件页只列工具，启用开关、字段、打开快捷键和命令快捷键都在该工具下面，外部工具的安装、更新和卸载在这一页顶部。助手页是 MCP。权限、热键、访达、版本和恢复默认在系统页。窗口和甲板同一套深色卡片。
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

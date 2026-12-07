# CanopyDeck

> macOS 工具台。

授权协议是 [GPL-3.0](LICENSE)。

[![Platform](https://img.shields.io/badge/Platform-macOS%2014.0%2B-orange.svg)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%206.4%2B-brightgreen.svg)](https://swift.org)
[![Dependencies](https://img.shields.io/badge/Dependencies-0%20(Pure%20Native)-blue.svg)](Package.swift)
[![Tests](https://img.shields.io/badge/Tests-passed-success.svg)](Tests/CanopyDeckTests)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

---

## 简介

**CanopyDeck** 是 macOS 工具台。刘海、菜单栏甲板和设置窗口是三面。实况只画在刘海展开后的主槽和甲板上。工具各自一个进程。没有物理刘海，或刘海被关掉，甲板还在。两面都关掉时，已登记的命令仍可由本机 MCP 调用。

### 三面

- 菜单栏图标旁是一条短指标。左键打开甲板。右键是设置和退出；有更新时多一项更新。指标和甲板关掉后，图标还在，旁边不再显示指标，左键不再打开甲板，右键多一项「启用指标和甲板」。
- 刘海只出现在有物理刘海的屏幕上。在设置的视图页可以关掉。悬停或点击展开，点空白收起。只有可见的胶囊认领鼠标，旁边的透明区域直接点到下面的窗口。
- 召唤快捷键在刘海开着、并且当前有物理刘海屏时只展开刘海，否则只打开甲板。不切换当前工具。两面不会一起展开。

### 实况页

刘海展开后的主槽和菜单栏甲板是同一页。

- 上面是一排固定宽度的工具芯片。放不下时可以按住横向拖，滚轮和触控板也可以。
- 中间是当前工具的状态、命令和面板。面板可以是列表、图片或网页。刘海上悬停展开不拿键盘，点中可编辑文本或网页才拿住。左键打开的甲板在打开时就成为键窗。
- 底栏是设置和退出。有更新时多一项。
- 有物理刘海时，左耳翼和菜单栏图标是选中的那条短指标。右耳翼只在出现提示、告警或严重时伸出。
- 内容有变化时：刘海开着并且当前有物理刘海屏、甲板没开、岛还是紧凑态，现有胶囊的右耳翼收成一行再缩回。岛已经展开，或甲板开着，不再另画。刘海没有在画、菜单栏外壳还开着、甲板也没开时，在屏幕底部正中放一行。两面都关掉时不画，命令结果仍返回给调用方。

每个工具可以设一条打开快捷键，只把该工具展开到刘海或甲板。要看页面的指令快捷键同样只展开。直接执行的指令快捷键只跑动作，不打开这两面。都在插件页里该工具下面改。

### 自带工具

系统监控、在终端打开、剪贴板、暂存架各自一个进程。某一个退出不会把应用带走。

- 剪贴板历史能预览图片。图标上只显示条数。
- 把文件拖近屏幕顶部正中，刘海开着时岛展开成暂存架，刘海关着时打开甲板里的同一页。文件留在架上，左侧贴满高度的窄条可以用隔空投送或其他系统分享发出去。菜单栏图标不接收拖放。
- 在终端打开可以在终端或编辑器里打开当前访达窗口的目标，或复制它的路径。没有打开的窗口时只提示失败。第一次使用会请求允许本应用控制访达；若已拒绝，同样只提示，不会因此打开一整页。

### 设置

状态项的「设置…」打开独立窗口。偏好是登录启动、隐藏 Dock 和语言（改语言后旁侧出现「重启 Canopy」，点了才重开生效；关设置且未重启则恢复原语言）。视图页是刘海、设置与甲板外观、菜单栏、召唤、悬停、收起和耳翼。菜单栏图标和左耳翼上的那条状态在左耳翼下面选。插件页分「已安装」和「发现」。已安装里是启用开关、字段、打开快捷键和命令快捷键。助手页是 MCP，按插件列出命令开关，决定本机助手能不能列出并执行它；关掉不影响刘海、甲板和快捷键。助手还可以读取已登记的指标、读日志。权限、热键、访达、版本和恢复默认在系统页。窗口、甲板与刘海外观默认可跟随系统，也可在视图页强制浅色或深色；岛中心仍用黑盖住物理刘海。紧凑态耳翼向外渐变；展开后黑留在刘海处，下沿用圆弧接到岛体。菜单栏甲板是带尖角的气泡，尖角对准状态项图标。第一次打开时，权限说明占满设置窗口，用这扇窗自己的字号和按钮。

Dock 默认按 `UserSettings.DEFAULT_HIDE_DOCK_ICON` 隐藏。设置窗口打开时会暂时出现，同时屏幕顶部左侧出现本应用的菜单；窗口关掉后按偏好恢复。

碰顶唤出需要辅助功能权限。第一次打开会先说明再请求。读取访达窗口需要自动化权限，引导里可以当场允许，也可以稍后在真正使用时再问。设置里只出现当前版本真正用到的权限。

### 外部工具

插件页的「发现」列出作者自己打了 topic `canopydeck-plugin` 的公开仓库。点某一行的安装才会下载。没在列表里的，用最后一行的地址，写成 `owner/repo` 或 GitHub 仓库链接。装好的出现在「已安装」里，标成 GitHub，展开后更新和卸载。标识已经被内置插件占用、安装记录还在时，「已安装」底部「没出现在列表里」可以卸载。提交没变时不重新下载；登记没成功时原来的版本还在。卸掉后才能再装。更新进行时不能卸载。装好后单独一个进程，下次启动会再拉起。仓库根上要有 `canopy.json`，并且这个提交的 Release 里要有清单写的可执行文件，否则装不上。

### 安装与更新

外部工具进程跟随应用的语言偏好：宿主写入 `CANOPY_APPLE_LANGUAGES`，工具按该键取文案后再登记。外部单文件工具不要附带 `Bundle.module` 资源包。写法见 `docs/PluginSystemDesign.md` 第 7 节；示例仓库是 [CanopyText](https://github.com/AeroSheepZ/CanopyText)。

新机器用浏览器下载 DMG 时，系统会提示无法验证开发者，需要到「系统设置 → 隐私与安全性」里选择仍要打开。要避开这次提示，把下面三条整段贴进终端。第一条把安装脚本存成文件，第二条核对校验和，第三条才执行。

```bash
curl -fsSL https://github.com/AeroSheepZ/CanopyDeck/releases/latest/download/install_release.sh -o /tmp/canopydeck-install.sh
echo "09c60198c1803134487ca58d0fb1ee199a6b6d0f6fdac288033abf42d5ed2569  /tmp/canopydeck-install.sh" | shasum -a 256 -c -
bash /tmp/canopydeck-install.sh
```

源码仓库打不开时，用备用地址：https://github.com/AeroSheepZ/CanopyDeckReleases/releases/latest/download/install_release.sh 。脚本相同，校验和不变。

它会在源码仓库和安装包仓库里取较新的一版，核对校验和与签名，再放进「应用程序」。辅助功能和访达自动化仍按应用里的说明询问，需要你自己授权。

从 [源码仓库](https://github.com/AeroSheepZ/CanopyDeck/releases) 或 [安装包仓库](https://github.com/AeroSheepZ/CanopyDeckReleases/releases) 下载 DMG 再打开里面的应用，确认后也会进入「应用程序」并收走安装包；取消则安装包留在原地。这条路径仍会遇到上面的系统提示。已经装好的正式版发现更新后，刘海、甲板底部和设置侧栏会出现更新按钮，点一下下载并重新打开。右键菜单里也有同一项。

---

架构不变量在 `AGENTS.md`。插件契约在 `docs/PluginSystemDesign.md`。

## 构建、测试与运行

```bash
# 1. 编译与静态检查 (保证 0 Error)
swift build

# 2. 运行自动化单元测试 (Swift Testing 驱动)
swift test

# 3. 本地打包并签名。产物在 build/：zip 和 DMG
bash scripts/build_app.sh

# 4. 打开 DMG，再打开里面的应用
open build/CanopyDeck.dmg
```

版本由 `scripts/build_app.sh` 的 `APP_VERSION` 与 `APP_BUILD_VERSION` 注入。不是发布标签上的干净构建时，设置里的版本行会带 `dev`。何时改这两个值见 `AGENTS.md` 4.3。

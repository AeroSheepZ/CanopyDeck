# CanopyDeck

> macOS 菜单栏状态控制面与低侵入小工具箱。

授权协议是 [GPL-3.0](LICENSE)。

[![Platform](https://img.shields.io/badge/Platform-macOS%2014.0%2B-orange.svg)](https://www.apple.com/macos/)
[![Language](https://img.shields.io/badge/Language-Swift%206.0%2B-brightgreen.svg)](https://swift.org)
[![License](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

---

## 用法

CanopyDeck 常驻菜单栏：

- **左键**：打开紧贴图标的下拉面板，失焦即收。顶部显示应用状态与设置/退出入口，下方切换已启用的工具页（剪贴板、暂存架、在终端打开、端口、开发服务），并记住上次停留页。
- **暂存架拖放**：拖动文件、链接或文本时轻轻摇晃鼠标（或拖到菜单栏图标上），展开菜单栏下拉面板并切到暂存架页（不抢焦点）；放下后留在原地供分享或拖出，未放下松手自动收起。
- **右键**：打开设置、检查更新（开发包仅开放手动检查）或退出。
- **设置窗口**：分为「通用」「工具」「助手」「系统」四页。语言更改后需点击「重启 Canopy」生效，直接关窗恢复原语言。
- **权限说明**：辅助功能仅用于把剪贴板历史中选中的内容自动粘贴回先前使用的应用；访达自动化在使用「在终端打开」时按需询问。
- **内置工具隔离**：在终端打开、剪贴板、暂存架、端口和开发服务各自独立进程运行，单个工具退出不会拖垮主应用。
- **本地助手（CLI / MCP / Skill）**：通过 `~/Library/Application Support/CanopyDeck/canopy.sock` 共享同一套结构化控制协议。终端和脚本优先调用 `CanopyDeck.app/Contents/MacOS/canopy`（支持 `ping` / `plugins` / `commands` / `call` / `status` / `logs` / `ports` / `port-stop` / `services`，含 `services restart` 原子重启，加 `--json` 输出单行 JSON）；MCP 客户端接入 `CanopyDeck.app/Contents/MacOS/CanopyMCP`（换行分隔 JSON-RPC 2.0）。两者共用设置窗「助手」页开关（高危操作如 `port-stop` 与 `services stop --force` 默认关闭，需显式开启；`services stop` / `services restart` 优雅操作默认开放）。应用包内置 [skills/canopy/SKILL.md](skills/canopy/SKILL.md)，可在设置窗「助手」页一键软链 CLI/Skill、安全写入 Cursor/Gemini JSON MCP，或复制 Claude/Codex 官方命令与 TOML 片段。
- **全量项目列表窗口（L3）**：从开发服务页工具栏点击「全部项目」打开按需独立窗口，集中筛选运行态/运行器（含 `custom`）、管理扫描目录与自定义前台命令服务、执行启停；关闭（`Cmd+W`）即销毁。

## 安装与更新

从 [GitHub Releases](https://github.com/AeroSheepZ/CanopyDeck/releases/latest) 下载 `CanopyDeck.dmg`，打开后将 `CanopyDeck.app` 拖入「应用程序」文件夹即可；可通过 `SHA256SUMS.txt` 校验下载文件完整性。

若版本未经过 Apple Developer ID 公证，首次打开被系统拦截时，请到「系统设置 → 隐私与安全性」里选择仍要打开。

内置 [Sparkle 2](https://sparkle-project.org/) 更新（EdDSA 验签与 `appcast.xml`）：正式包可在右键菜单或设置窗「系统」页手动检查更新并开关自动检查，含合法 Sparkle 配置的开发包仅开放手动检查。从源码构建与发版流程见 [AGENTS.md](AGENTS.md)。

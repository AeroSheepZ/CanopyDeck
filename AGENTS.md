# CanopyDeck 开发准则 (AGENTS.md)

本文件是开发规则的唯一出处。安装和用法见 `README.md`。数值只出现在代码的具名常量里。不另写设计文档。

---

## 方针

CanopyDeck 是 macOS **菜单栏状态控制面 + 低侵入高频小工具箱**。

- 不做全局搜索启动器（不和 Raycast / Spotlight 抢入口）。
- 不做灵动岛 / 刘海外壳。
- 不做第三方 GitHub 插件市场。
- 不重造系统级 Hook 工具（如输入法切换、专业截图）；这类能力只留快捷入口或交给专门工具。

### 三层无感交互（L1 / L2 / L3）

1. **L1 菜单栏图标**（0 点击，扫一眼）：克制的单色模板图标与可选短指标；空闲时保持安静，不制造视觉焦虑。
2. **L2 菜单栏下拉 Popover**（1 次点击，3 秒内完成）：紧贴菜单栏图标下方，失焦即收，承接 80% 高频瞬时动作；默认只呈现当前有关内容，不铺满九宫格。
3. **L3 按需主工作台窗口**（低频专注操作）：单一按需打开的主窗口（左侧半透导航轨统一承接「开发服务」等大画幅工作台页与「通用 / 工具 / 快捷键 / 助手 / 系统」设置分区）。平时不存在，用完 `Cmd+W`。

菜单栏左键打开 Popover；右键是设置、更新（有更新时）和退出。

---

## AI 能力基建与编排开发（CLI / MCP / Skill）

人与 AI 共享同一份内核状态真相，不维护第二套逻辑。

- **唯一真源**：内核（`Kernel`）维护已登记状态、命令、工具、日志与受管服务快照，统一通过本地 Unix Domain Socket 协议对外暴露（`KernelControlServer`，协议定义于 `CanopyToolWire/ControlWire.swift`，套接字位于 `~/Library/Application Support/CanopyDeck/canopy.sock`）。
- **无 UI 闭环优先（新增能力开发顺序）**：
  1. 先定义内核能力与结构化 Socket JSON 协议。
  2. 再接入 **CLI**（`canopy`，随包分发于 `Contents/MacOS/canopy`，输出紧凑 JSON / 短文本，最省 Token，供终端 Agent 和脚本优先调用）。
  3. 再接入 **MCP**（`CanopyMCP`，同一套 Socket 协议的薄转发，标准 NDJSON JSON-RPC 2.0）与仓库内薄 **Skill**（`skills/canopy/SKILL.md`，只写何时调用、复用与安全约束，不塞业务逻辑）。
  4. 最后画菜单栏 Popover 或 L3 独立窗口界面。
  无 UI 闭环没跑通之前，不算功能完成。
- **权限边界**：哪些命令对本机助手开放由设置窗「助手」页统一开关控制；停用的工具不暴露；高危/破坏性动作默认不静默执行。
- **进程隔离**：内置工具以独立进程运行，通过 `CanopyToolWire` 通信，单个工具退出不得拖垮宿主。

---

## 工程不变量

### 并发与状态

- 核心模型用 `@Observable`，高频读取留在主线程。Combine 只用于桥接系统通知，业务状态不回到 `ObservableObject` / `@Published`。
- 引入 AppKit 或依赖 `DispatchQueue.main` / `Thread.isMainThread` 的无窗工具进程禁用 `dispatchMain()`，统一改用 `NSMachPort` + `RunLoop.main.run()`（或同步管道循环），并给长周期线程循环体包裹 `autoreleasepool`。
- 异常在源头阻断（Fail-Fast），严禁擅自兜底、容错补丁或为已删逻辑留兼容层。

### 配置

- 偏好只走 `SettingsStore`，视图层不写 `@AppStorage`，不引入 SwiftData / Core Data。
- `UserSettings` 每新增字段，必须在逐字段容错解码里登记默认值；每删除字段，必须登记进 `UserSettings.DeprecatedCodingKeys` 并在解码时读取丢弃（仅用于版本迁移，如 `mcpHiddenCommandIDs` 迁入 `assistantHiddenCommandIDs` 时继承旧值且不再写回旧键，不得掩盖运行时错误）。

### 存储分层契约

1. `UserDefaults` 是用户偏好的唯一真源，不双存。
2. `Keychain` 仅保存敏感凭据与密钥。
3. `Application Support/CanopyDeck/<Module>/` 按数据性质分层：轻状态用 JSON；高频/检索历史用零依赖 `libsqlite3`（WAL + FTS5 + 工具独占连接）；原始资产（`blobs` / `Images`）与可再生缓存（`cache` / `logs`）分离，且后者设置 `isExcludedFromBackup = true`。
4. 全仓统一复用 `CanopySupportPaths` 与 `SafeFileStore`：目录 `0o700`、文件 `0o600`、禁静默 `try?`、损坏文件按价值分级隔离为 `.corrupt-*`。

### 权限

- `PermissionType.explanation` 只写当前版本真实用途。设置窗只列 `PermissionType.presentedInSettings`，无消费点的权限不展示也不索取。
- 当前辅助功能仅用于把剪贴板历史选中的内容粘贴回先前应用（未授权则跳过，不弹框）。
- 访达自动化由宿主代问：命令路径上未决定才询问，已拒绝则失败并提示，不自动跳系统设置；启动时不弹。

### 依赖与外观

- 唯一第三方依赖为 `Sparkle` 2（应用内更新与 `appcast.xml` EdDSA 验签）；其余保持零依赖、网络只用 `URLSession`，兼容 macOS 14.0+，不使用私有 CGS / SkyLight API。
- 只锁各窗口/面板的 `appearance`，不改 `NSApp.appearance`。外观令牌统一用 `FluidTheme`。
- 宿主通过 `CANOPY_APPLE_LANGUAGES` 传递语言偏好；工具只通过 `ProcessLocalization.string` / `resolvedLocale()` 读取，不调用 `applyAppleLanguagesCode`，严禁改写宿主 `AppleLanguages`。

### 架构边界

- 内核与工具不创建 `NSWindow` / `NSPanel` / `NSPopover` / SwiftUI `Settings` / `WindowGroup`。窗口归菜单栏外壳拥有。
- `CanopyDeck` 遵循 GPL-3.0。

---

## 打包与发版

CI 与本机共用同一份打包脚本 `.github/scripts/package.sh`：

```bash
swift build
swift test
bash .github/scripts/package.sh
```

- `swift build` 保持 0 Error、0 Warning；`swift test` 全部通过。
- `.github/scripts/package.sh` 编译 Release、嵌入并由内向外签名 `Sparkle.framework`、输出 `build/CanopyDeck-macos.zip` 与标准拖拽 `build/CanopyDeck.dmg`（含 `/Applications` 替身），随后删除组装用的 `.app`。
- 正式发版默认走本机：创建 `vX.Y.Z` 注解标签后执行 `bash .github/scripts/release.sh vX.Y.Z`（跑测试、调用 `package.sh`、从本机钥匙串 Sparkle 账户 `CanopyDeck` 或 `SPARKLE_ED25519_KEY` 生成 `appcast.xml`、推送 `main` 与标签、仅上传 `.dmg` 与 `.zip` 到 `AeroSheepZ/CanopyDeck` GitHub Releases，再经共享脚本 `.github/scripts/publish-appcast.sh` 将 `appcast.xml` 原子推送至 `gh-pages` 分支由 GitHub Pages 托管：`https://aerosheepz.github.io/CanopyDeck/appcast.xml`）。
- `.github/workflows/release.yml` 仅保留 `workflow_dispatch`（需传入已有注解标签 `tag`）作为线上手动兜底，并使用与本机同步的 `secrets.SPARKLE_ED25519_KEY` 及同一套 `.github/scripts/publish-appcast.sh`；不再随标签推送自动触发。
- `CFBundleVersion` 由 `git rev-list --count HEAD` 生成，单调递增。若配置 `DEVELOPER_ID_CERT_P12`、`APPLE_API_KEY_P8` 等 Secrets，工作流自动启用 Developer ID 签名与 Apple 公证。
- 启动核对：进程在，菜单栏图标在，左键打开下拉 Popover 且失焦即收，右键可打开设置与退出。

---

## 编码与 Git

- 注释用中文。类型用 `PascalCase`，方法与变量用 `camelCase`，静态常量用 `UPPER_SNAKE_CASE`。不写 Emoji。不留临时调试打印。
- 未经明确要求不 commit、不 push（发版标签版本同步提交例外）。提交说明用中文：`类型: 简短描述`（允许 `feat` / `fix` / `refactor` / `docs` / `chore` / `style` / `perf` / `test`）。
- 禁止 `git push --force`、`git push --force-with-lease`、`git reset --hard`，以及对非临时目录执行 `rm -rf`。
- 重要改动先说明涉及文件、改动和理由，等用户明确确认再动代码。

---
name: canopy
description: 查询或调用本机 CanopyDeck 菜单栏状态控制面。需要读取当前状态摘要、已安装插件、对本机助手开放的命令、最近日志，或执行已开放的桌面命令时使用。
---

# CanopyDeck 本机控制面

终端 Agent 和脚本**优先使用 `canopy` CLI**（默认输出紧凑短文本，需要结构化解析时加 `--json`）；仅在客户端只接入 MCP 工具时使用 `CanopyMCP`。

默认随应用分发位置：
- CLI：`/Applications/CanopyDeck.app/Contents/MacOS/canopy`
- MCP：`/Applications/CanopyDeck.app/Contents/MacOS/CanopyMCP`

## 子命令与 MCP 工具映射

| `canopy` CLI | `CanopyMCP` 工具 | 用途 |
|---|---|---|
| `canopy ping [--json]` | `ping` | 检查宿主是否运行与协议版本 |
| `canopy plugins [--json]` | `list_plugins` | 列出插件、分组、启停与依赖状态 |
| `canopy commands [--json]` | `list_commands` | 列出设置窗「助手」页已开放的命令 |
| `canopy call <commandID> [--path <p> ...] [--json]` | `call_command` | 执行已开放命令 |
| `canopy status [--no-alerts] [--json]` | `read_status` | 读取状态摘要 |
| `canopy logs [--limit <n>] [--json]` | `read_logs` | 读取最近日志 |
| `canopy ports [--loopback] [--json]` | `list_ports` | 列出当前用户监听的 TCP 端口（含进程启动时间与 `category`: `managed`/`dev`/`app`/`system`） |
| `canopy port-stop <pid> <port> [--force] [--start-sec <n> --start-usec <n>] [--json]` | `stop_port` | 停止监听进程（`SIGTERM` 与 `SIGKILL`/`--force` 分级授权，默认均关闭） |
| `canopy services list [--json]` | `list_services` | 列出运行中的受管开发服务及端口 |
| `canopy services exits [--json]` | `list_service_exits` | 列出最近异常退出或已完成的一次性任务（含退出码/信号/耗时与日志尾） |
| `canopy services exit-dismiss <serviceID> [--json]` | `dismiss_service_exit` | 忽略指定退出记录（异常或已完成，受 `services stop` 权限控制） |
| `canopy services projects [--query <q>] [--json]` | `list_projects` | 列出已扫描项目与已登记自定义服务 |
| `canopy services ensure <project> <script> [--json]` | `ensure_service` | 幂等启动或复用开发服务（快速完成的一次性任务返回 `completedExit` 且 `service.isRunning=false`；自定义服务传 `custom:<id>` 或唯一名称及脚本 `run`，来源强制标记为 `ai`） |
| `canopy services restart <serviceID> [--json]` | `restart_service` | 原子重启运行中的受管服务（沿用原启动来源，已退出时报错需改用 `ensure`） |
| `canopy services stop <serviceID> [--force] [--json]` | `stop_service` | 停止受管服务进程组（优雅 `SIGTERM` 默认开放，`--force` 立即 `SIGKILL` 需显式开启） |
| `canopy services logs <serviceID> [--lines <n>] [--grep <text>] [--since-offset <n>] [--since-token <t>] [--json]` | `read_service_logs` | 读取受管服务最近日志尾、关键词过滤或增量字节（返回 `nextOffset`、`fileToken` 与 `didReset`） |
| `canopy clipboard list [--query <q>] [--category <c>] [--limit <n>] [--json]` | `list_clipboard` | 检索剪贴板摘要（不含正文，默认关闭需显式授权） |
| `canopy clipboard get <id> [--json]` | `get_clipboard_item` | 按 ID 读取剪贴板原文（默认关闭需显式授权） |
| `canopy clipboard pin <id> --on\|--off [--json]` | `pin_clipboard_item` | 幂等固定或取消固定剪贴板项（默认关闭需显式授权） |
| `canopy clipboard delete <id> [--json]` | `delete_clipboard_item` | 删除剪贴板记录（默认关闭需显式授权） |
| `canopy clipboard restore <id> [--json]` | `restore_clipboard_item` | 写回剪贴板但不自动粘贴（默认关闭需显式授权） |
| `canopy shelf list [--json]` | `list_shelf` | 列出暂存架条目摘要 |
| `canopy shelf add [--file <p> ...] [--text <t> ...] [--link <u> ...] [--json]` | `add_shelf_items` | 向暂存架加入常规文件、文本或 http(s) 链接（拒绝符号链接） |
| `canopy shelf remove <id> [--json]` | `remove_shelf_item` | 移除指定暂存架条目 |
| `canopy shelf clear [--json]` | `clear_shelf` | 清空暂存架（默认关闭需显式授权） |

CLI 退出码：`0` 成功，`1` 执行/协议/权限失败，`2` 参数错误，`3` 宿主未运行。

## 安全与边界约束

- 只通过 `canopy` 或 `CanopyMCP` 调用，不要直接读写 `~/Library/Application Support/CanopyDeck/canopy.sock` 内部帧。
- 遇到 `command_not_allowed` 或 `command_not_found` 时直接如实汇报，不绕过设置窗「助手」页开关。
- 执行 `port-stop` / `stop_port` 前必须先查 `ports` / `list_ports`、向用户确认目标 PID/端口/进程名/工作目录，并尽量一并传入返回的 `startTimeSec`/`startTimeUsec` 防 PID 复用；若端口已带 `managedServiceID` / `managedServiceLabel`（TSV 末段键值列 `service_id=<id>`、`service_label=<name> (<script>)`），优先改用 `services stop` / `services restart` 而非直接停 PID；`--force` / `force: true`（`SIGKILL`）需额外显式开启「强制终止进程」。
- 启动或检查开发服务前优先调用 `canopy services ensure <project> <script>`（或 `ensure_service`），避免重复启动多个实例抢端口或盲目 `kill -9`；`services projects --query` 与 `services ensure <project>` 支持目录名、自定义服务名、`package.json` 的 `packageName` 及 `custom:<id>` 精确标识（命中多个项目或大小写碰撞时会报错；TSV 模式下自定义服务第 5 列附带 `id:custom:<id>`，作用域包名不同时附带 `pkg:<packageName>`；无端口但存活的服务在 TSV 端口列显示 `starting` 或 `running`）。自定义命令仅能拉起用户事先登记的条目，不能通过 CLI / MCP 传入任意 shell 命令。若返回 `reused: true`，直接复用其 `openURL`（`logTail` 仅在设置窗开启「读取服务日志」时返回）。
- 不要通过 `canopy call` / `call_command` 调用 `services.*`、`clipboard.assistant-*` 或 `airdrop.assistant-*` 专用命令（会被拒绝，请改用上述专用子命令与工具）。
- 剪贴板控制面默认全部关闭（含 `clipboard.clear`、`clipboard.history` 与 `read_status` 中的剪贴板状态摘要），需在设置窗「助手 → 权限 → 需显式授权」中按需开启；检索时先用 `clipboard list` 获取摘要与 ID，仅在确需原文时再调用 `clipboard get <id>`；`clipboard restore` 只写回剪贴板，不会自动粘贴到前台应用。
- 暂存架 `shelf add` 仅接受本机常规文件绝对路径（拒绝符号链接与目录）、非空有界文本及 `http/https` 链接，不提供直接触发隔空投送弹窗的能力；`shelf clear` 需显式开启。
- 排查服务异常或确认打包任务结果时优先查 `canopy services exits --json`（或 `list_service_exits`）；轮询日志时复用返回的 `nextOffset` 与 `fileToken` 传入 `--since-offset` / `--since-token`（当 `didReset: true` 表示文件发生轮转、截断或增量超出单次窗口），并配合 `--grep` 精简输出。
- `services stop` 默认仅发优雅 `SIGTERM`（超时升级 `SIGKILL`），`--force` 需额外显式开启「强制终止服务」。
- 执行会打开外部应用、分享文件或其他有副作用的命令前同样先向用户确认。
- 若退出码为 `3` 或错误码为 `not_running`，提示用户先启动 CanopyDeck，不要自行启动替代进程。

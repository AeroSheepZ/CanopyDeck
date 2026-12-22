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
| `canopy ports [--loopback] [--json]` | `list_ports` | 列出当前用户监听的 TCP 端口（含进程启动时间） |
| `canopy port-stop <pid> <port> [--force] [--start-sec <n> --start-usec <n>] [--json]` | `stop_port` | 停止监听进程（`SIGTERM` 与 `SIGKILL`/`--force` 分级授权，默认均关闭） |

CLI 退出码：`0` 成功，`1` 执行/协议/权限失败，`2` 参数错误，`3` 宿主未运行。

## 安全与边界约束

- 只通过 `canopy` 或 `CanopyMCP` 调用，不要直接读写 `~/Library/Application Support/CanopyDeck/canopy.sock` 内部帧。
- 遇到 `command_not_allowed` 或 `command_not_found` 时直接如实汇报，不绕过设置窗「助手」页开关。
- 执行 `port-stop` / `stop_port` 前必须先查 `ports` / `list_ports`、向用户确认目标 PID/端口/进程名/工作目录，并尽量一并传入返回的 `startTimeSec`/`startTimeUsec` 防 PID 复用；`--force` / `force: true`（`SIGKILL`）需额外显式开启「强制终止进程」。
- 执行会打开外部应用、分享文件、清空剪贴板或其他有副作用的命令前同样先向用户确认。
- 若退出码为 `3` 或错误码为 `not_running`，提示用户先启动 CanopyDeck，不要自行启动替代进程。

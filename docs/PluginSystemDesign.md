# CanopyDeck 插件系统设计文档（PluginSystemDesign）

> 文档定位：本文件是插件契约的唯一出处：进程边界、SPI、承载模型、偏好、协议版本。架构不变量在 `AGENTS.md`。代码实现这两处。两处与代码不一致时改代码；只有用户改了规则，才改文档。
>
> 依据 AGENTS.md 第 0 章「事实唯一归属」：本文件**不承载**架构不变量，凡架构事实引用 `AGENTS.md` 对应章节；不复制不变量原文，不复述数值。新引入的具名常量只声明「存在与位置」，具体数值在代码落地时以具名常量声明为唯一出处，本文件不内联数值。
>
> [`docs/PluginSystemAnalysis.md`](./PluginSystemAnalysis.md) 已退役，不再当事实读。

---

## 1. 决策基线（已确认）

| 决策点 | 选择 | 内容 |
| :--- | :--- | :--- |
| A 边界形态 | A2 修正版 | **XPC 隔离插件逻辑**（子进程），**UI 渲染恒在宿主主进程主线程直读**；渲染树严禁跨进程触碰（AGENTS.md 2.8 红线保留） |
| B 承载模型 | B2 两层 + 命令层 | 紧凑态按优先级把指示器画进耳翼，排布见 `AGENTS.md` 3.1。展开第一页是命令搜索。打开插件后主槽才是该插件的内容。耳翼由宿主绘制。命令层仍是可寻址入口 |
| C 配置与生命周期 | C2 完整版 | 插件级偏好命名空间 + displayID 生命周期通道 + 子页面导航 + 协议版本化与迁移通道 |
| D 平台纯净原则 | 零面孔 | **平台层只承载平台能力**（视口/几何/交互/状态机/布局/设置基础设施/插件宿主/权限/持久化/命令搜索）。**面向用户的功能内容一律以插件形式进入**。`BuiltinDemoPlugin` 已删除。紧凑态指示器画进耳翼，排布见 `AGENTS.md` 3.1。展开第一页是平台自己的命令搜索，不是某个插件的面孔。没有命令时，搜索页里仍是空态引导。 |

配套修订：`AGENTS.md` 2.8 只保留进程隔离与渲染铁律。通道形态以本文件 3.2 为准，不在 `AGENTS.md` 复述。

---

## 2. 目标与问题映射

设计要解决的 7 条问题与采用机制的对应关系。分析笔记已退役，下表只保留对应关系：

| # | 现状问题 | 目标机制 |
| :--- | :--- | :--- |
| 1 | 无独立交付与分发通道 | 插件打包为独立 `.canopyplugin` bundle，宿主按目录扫描拉起，独立版本号（更新通道属未来工作，本轮不设计） |
| 2 | 进程内直通，无隔离与资源治理 | 独立子进程崩溃隔离 + 拉起前签名拒载 + 调用超时降级（Fail-Fast，AGENTS.md 2.4）。本轮不做 App Sandbox，子进程仍以用户身份运行，白名单约束不到它自己发起的网络与文件访问 |
| 3 | 单一激活模型过刚性 | 常驻指示层 + 展开焦点层 + 命令层三层模型 |
| 4 | 生命周期太粗 | 全平台展开计数一次通知（AGENTS.md 2.8）+ 命令返回栈（5.3）。v1 不按屏区分内容 |
| 5 | 偏好与配置缺位 | 插件声明偏好 schema，宿主在插件详情画出（6.3）；SettingsStore 二级命名空间 |
| 6 | Swift 形态固有代价 | 协议版本协商 + deprecation 迁移通道；插件逻辑脱离主线程（子进程） |
| 7 | 文档缺口 | 本文件 + 后续插件作者手册（落于 `docs/`） |

---

## 3. 总体架构：双进程拓扑

分界线划在「**内容**」与「**呈现**」之间：插件进程负责一切逻辑与数据，宿主进程负责一切渲染与交互。

```
主进程 CanopyDeck.app                           插件子进程（每插件独立进程）
┌────────────────────────────────────┐          ┌─────────────────────────────┐
│ IslandHostView / IslandHostingView │          │ CanopyPluginService          │
│  · 120Hz 渲染（主线程直读）         │          │  · manifest + schema         │
│  · Hit-Test / 手势                 │          │  · 状态快照推送             │
├────────────────────────────────────┤          │  · 命令执行 / 动作回调        │
│ PluginRegistry                     │  分帧管道 │  · 定时器 / 网络 / 文件逻辑   │
│  · 扫描 / 拉起 / 协商 / 仲裁        │ ═══════► ├─────────────────────────────┤
│  · 多屏生命周期引用计数             │          │  · onExpand/onCollapse(含    │
│  · 协议版本对齐                    │  ◄═══════ │    displayID)               │
├────────────────────────────────────┤  Codable │                             │
│ PluginLiveSurface (宿主渲染器)      │  数据包   └─────────────────────────────┘
│  · 描述模型 → SwiftUI 映射          │
│  · FluidTheme 视觉度量统一施加      │
├────────────────────────────────────┤
│ SettingsStore（偏好二级命名空间）    │
└────────────────────────────────────┘
```

### 3.1 边界规则（与本项目既有不变量对齐）

- **渲染不跨进程**：以 `AGENTS.md` 2.8 为准，本条不复述。
- **插件进程不感知 UI**：插件侧契约中不存在任何视图类型（无 `AnyView`），只存在描述模型与数据。插件不知道也很不关心屏幕上怎么画。
- **Fail-Fast（AGENTS.md 2.4）**：XPC 协商未命中版本、插件不可信签名、进程内重复注册——一律记录并阻断，绝不猜测兜底。同一 ID 出现在多个目录时的取舍见 `AGENTS.md` 2.8，本条不复述。

### 3.2 进程生命周期

- **部署形态（决策 Q1，通道见本条）**：插件为独立可执行，宿主以 `Process` 拉起。**数量与内容动态增删，无编译期绑定**；不使用编译期嵌入的 Embedded XPC Service（其数量写死，与分发模型冲突）。
- **业务通道（现行）**：匿名 `NSXPCListenerEndpoint` 含 Mach port，公开 API 只允许 `NSXPCCoder` 编码，写不进管道。因此现行业务帧走标准输入输出上的分帧协议（`PluginPipeHostTransport` / `PluginPipeServiceTransport`）。身份、签名、退出计数、返回栈与热键不依赖这条通道的种类。`PluginEndpointHandoff` 与匿名 listener 类型仍在仓库中，生产拉起不使用。
- **身份**：注册、偏好、热键与命令面板的主键一律是握手返回的 `manifest.id`。Info.plist 声明的插件 ID、代码签名标识符与 `manifest.id` 不一致则拒载。bundle 文件名不是身份。
- **拉起**：按需。`PluginRegistry` 扫描三处目录：内置 `Resources/Plugins`、用户目录、开发目录 `Plugins-Dev`。签名规则见 8.1，此处不复述。声明了常驻指示器的插件在启用后拉起，以便紧凑态耳翼有内容可画，进程去留见 `AGENTS.md` 2.8。启动器可见时还会拉起当前常驻摘要插件，谁算常驻见 `AGENTS.md` 2.8。只有命令或展开页、且没有被选进常驻的插件，在命令、热键或被打开时拉起。握手对齐协议版本。
- **进程去留与收起后的计算**：退出条件、慢更新与 `isEngaged` 不保留进程，一律以 `AGENTS.md` 2.8 为准。本文件不另写一套。
- **正常退出与崩溃**：宿主已经发出 `shutdownRequest` 之后的进程结束是正常退出，不计崩溃。同一次退出若同时出现连接失效与进程结束，只记一笔。未发出 `shutdownRequest` 的异常退出才记崩溃，短窗内超过阈值则标记降级（Fail-Fast，阈值落码时具名常量）。
- **崩溃隔离**：插件进程异常退出时宿主记录崩溃并降级。展开态回到启动器，该插件不再出现在搜索结果里。
- **冷启动快照未到达窗口（B1，零面孔版）**：自宿主启动到首个插件 `descriptor` / 快照经业务通道抵达之间存在确定性空窗（握手、验签、拉起均有耗时）。此窗口内：
  - 紧凑态：耳翼是否画出只看 `IslandSurface.compactWingVisibility(settings:)`（`AGENTS.md` 3.1）。还没有指示内容时两侧都不展示，胶囊与物理刘海等宽；
  - 展开态：主槽是命令搜索。还没有命令时，搜索页里是空态引导，文案区分「未安装插件」与「全部停用」（见 8.2）。画幅见 `FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH` 与 `LAUNCHER_EXPANDED_HEIGHT`；
  - 快照到达后按 `AGENTS.md` 3.1 画进紧凑态耳翼。用户打开插件后，主槽才显示该插件发布的 `mainContent`。
- **展开计数的两个上报点须保留**：`onExpand` / `onCollapse` 的语义以 `AGENTS.md` 2.8 为准（全平台一个计数，一次边界一次通知）。上报点仍是两处——视图层 `IslandHostView.onChange`，以及拔屏补报点 `IslandWindowCoordinator.reconcilePanels`（被拔屏若处于展开态必须补报一次收起，面板销毁不触发 SwiftUI onChange，这是引用计数 1→0 的唯一补报口）。改造 XPC 生命周期派发时**必须保留这两个上报点**，否则插件会永远收不到被拔屏的 `onCollapse`，展开计数泄漏。

---

## 4. 新 SPI 契约

### 4.1 传输层类型约束（A1）

协议形状仍按 NSXPC 能承载的类型来约束。现行通道是 3.2 的分帧管道，但这层约束保留，避免以后把 Swift 类型直接塞进帧负载：

- 协议必须是 `@objc` 协议，参数与返回值只能是 property-list 类型（NSString / NSNumber / NSData / NSArray / NSDictionary）、`NSSecureCoding` 对象或代理对象。
- **任意 Swift Codable struct 不能直接作为 XPC 参数/返回值**；`AnyView` 等视图类型更不可能跨进程。
- `throws` 不跨进程——错误经由 reply block 的 `NSError?` 回传。
- `AsyncStream` 不能作为 XPC 类型存在。
- `CGDirectDisplayID`（UInt32 别名）可直接作为 XPC 标量参数传递。

**因此新 SPI 必须是双层结构**：

- **传输层**：底层协议只传 `Data` 与完成回调，双方各自用 JSONEncoder / JSONDecoder 进行 Codable ↔ Data 的序列化。全部可枚举、可版本化、Fail-Fast。现行通道是 3.2 的分帧管道，帧负载仍是这层 `Data`。
- **类型安全层（进程内两侧各包一层）**：宿主侧与插件侧各自把传输层封装为 async/await 的类型安全 API，上层业务代码只接触 Codable 模型，不接触传输对象。

任何后续协议签名必须经由这两层落地，业务签名不得直接出现在 `@objc protocol` 上。

**两条横切纪律（对齐既有不变量）**：

- **主线程绝不阻塞等待 XPC**：宿主→插件的全部调用经类型安全层异步发起并设**调用超时**（阈值落码时具名常量）；超时视同插件无响应——记录并降级（指示器隐藏、焦点回落空态），绝不阻塞主线程（对齐 2.4 Fail-Fast 与 2.5 无锁直读）。
- **XPC 回调一律入主线程域**：插件→宿主的回调（`publish` / `update` / `request` / `log`）到达于后台队列，类型安全层收口后一律经 MainActor 跳转入宿主状态域，宿主状态消费方（`PluginRegistry` / 渲染层）保持主线程同步直读不变（对齐 2.5）。

### 4.2 宿主侧接口（宿主进程实现，插件进程调用）

```swift
/// 宿主侧能力接口（类型安全层，两侧各自封装传输层后对外暴露）
public protocol PluginHost: AnyObject {
    /// 推送最新状态快照（宿主经合并窗口吸收，驱动渲染）
    func publish(snapshot: PluginSnapshot)

    /// 请求宿主执行界面级动作（展开/收起/切换命令），宿主仲裁后执行
    func request(surfaceAction: PluginSurfaceAction)

    /// 上报 engaged 变化（专用通道，不混入普通快照流；宿主去抖窗口仲裁）
    func update(engaged: Bool)

    /// 日志上报（宿主统一收敛到系统日志）
    func log(entry: PluginLogEntry)
}
```

设计要点：

- **推送方向为插件 → 宿主**（决策 Q2）：宿主渲染所需的一切状态，统一经 `publish(snapshot:)` 上行，下方 4.3 不再有宿主侧拉取通道。
- **无视图类型**：所有接口参数与返回值均为 Codable 数据。`PluginSnapshot` 为插件当前状态的完整描述，宿主据此重建「渲染所需的一切」，两者一一对应、重建无歧义。
- **session 化**：单次 execute/perform 的结果通过 `PluginCommandResult` 带回。主槽返回栈的规则见 5.3。结果不另建一份与 `publish` 平行的指示器或 engaged 缓存。
- **展开计数通知**：`onExpand` / `onCollapse` 的次数与 `displayID` 的含义以 `AGENTS.md` 2.8 为准。插件只知道当前有没有屏处于展开，不知道展开中的屏集合。
- **async/await**：上层类型安全层以 async/await 封装，插件执行天然脱离主线程，问题 6「插件无事可做只能主线程」一并解决。底层传输层的 reply block 在两侧各自以 continuation 桥接。
- **快照频率（决策 Q2）**：插件仅在内部状态**实际变化**时 `publish` 一次快照；宿主在合并窗口内吸收同批事件，每窗口最多向渲染树 apply 一次；快照为纯值类型且 Equatable，宿主 diff 后内容未变则跳过渲染。「即时性」由事件驱动保证，「不浪费」由合并窗口 + diff 保证。合并窗口时长属实现常量，落码时在 `FluidTheme.Timing` 具名声明。
- **engaged 上报（决策 Q4）**：`isEngaged` 变化经 `update(engaged:)` 专用通道上报（不混入普通快照流），宿主缓存为「该插件最近已知 engaged」；仲裁唯一事实仍在 `PluginRegistry`（AGENTS.md 2.8 铁律），宿主对 engaged 变化施加去抖窗口（窗口常量在插件仲裁命名空间具名声明），窗口内不仲裁切换，防展开焦点横跳。
- **快照与 engaged 均为全局语义**：`publish` / `update` 不携带 displayID——与全局仲裁一致（`activePlugin` 是注册表全局事实，各屏同显一个激活插件）。按屏差异化内容不在 v1，协议不预留字段。
- **插件发起展开的通路语义（C2）**：插件经 `request(surfaceAction:)` 请求展开/切命令，属**程序化唤出**（服务 AGENTS.md 3.2 的分类）——视同宿主 `showSurface` 语义：设驻留、可立即生效，但**严禁触碰 `isHoverSuppressed`**。现状 `showSurface` 会清除抑制态（[IslandStateMachine.showSurface](file:///Users/sheep/Documents/develops/CanopyDeck/Sources/CanopyDeckKit/Core/Interaction/IslandStateMachine.swift)），若插件通道直接复用，会导致「用户刚显式收起、插件立即请求展开 = 点了没反应的变种」。因此 **插件请求展开必须走不触碰抑制态的专用路径**——该路径只负责把岛展开到目标面板/命令，不解除用户的悬停抑制，不构成对用户显式收起意图的对抗。

### 4.3 插件侧接口（插件进程实现，宿主调用）

```swift
/// 插件进程实现的协议（XPC 服务端点，类型安全层）
public protocol CanopyPluginService {
    /// 握手：返回插件描述（manifest + 偏好 schema + 命令清单 + 常驻指示描述）
    func descriptor(apiVersion: Int) async throws -> PluginDescriptor

    /// 执行指定命令
    func execute(commandID: PluginCommandID, parameters: [String: String]) async throws -> PluginCommandResult

    /// 处理用户动作（表单提交、按钮点击、开关切换等）；结果同 execute 经 PluginCommandResult 带回
    func perform(action: PluginAction) async throws -> PluginCommandResult

    /// 生命周期：指定屏展开（displayID 通道）
    func onExpand(displayID: CGDirectDisplayID)

    /// 生命周期：指定屏收起
    func onCollapse(displayID: CGDirectDisplayID)

    /// 偏好值下发（host→plugin，握手后全量 + 变更增量；见 6.4）
    func applyPreferences(values: PluginPreferenceValues)
}
```

注：`stateStream()` **已删除**（A2）——状态推送唯一通道是 `PluginHost.publish`。所有签名均指类型安全层，底层 `@objc protocol` 只传 `Data` 皮负载。

### 4.4 描述的数据模型（Codable）

```swift
/// 插件静态描述：握手时返回的唯一事实（全部为静态声明，动态内容一律走快照）
public struct PluginDescriptor: Codable {
    public let manifest: PluginManifest        // 沿用现状 id/name/description/icon/priority 语义；
                                               // 类型本体随 P1 从 CanopyDeckKit 迁入 CanopyPluginSPI（A5）
    public let preferenceSchema: PreferenceSchema
    public let commands: [PluginCommand]
    public let indicator: PluginIndicatorSpec?  // 常驻指示层的静态声明（存在性/默认图标/档位）；
                                                // 指示器的动态内容（数值/文案）一律经快照下发
    public let preferredExpandedSize: PluginSize // 展开画幅的引擎入参（纯 Codable 尺寸，不依赖 CoreGraphics）。
                                                 // 画幅唯一事实是 IslandLayoutEngine（AGENTS.md 2.13）：
                                                 // 宿主把该值送进引擎，并钳制到引擎已有的具名上下限。
                                                 // 快照不得携带尺寸覆盖，动态尺寸留作未来扩展
    public let apiVersion: Int
}

/// 插件状态快照：一切动态内容的唯一通道（插件 → 宿主，经 PluginHost.publish）
public struct PluginSnapshot: Codable, Equatable {
    public let indicatorContent: PluginIndicatorContent?  // 指示器当前内容（文案/数值/图标态），nil 表示隐藏
    public let mainContent: PluginContent                 // 展开态主槽位内容树
    // 禁带字段（单一事实纪律）：
    // - engaged：只允许经 update(engaged:) 专用通道上报（决策 Q4）
    // - 画幅尺寸：只允许经 descriptor.preferredExpandedSize 静态声明（v1）
}

/// 声明式内容树：插件的「展开态主内容」是数据的树，不是视图
public enum PluginContent: Codable {
    case stack([PluginContent], spacing: PluginSpacing)
    case text(String, style: PluginTextStyle)
    case badge(PluginBadge)
    case divider
    case spacer(size: PluginRelativeSize)
    case grid([[PluginContent]])
    case form(PluginForm)       // 表单：由偏好 schema 派生的字段渲染
    case list(PluginList)       // 列表渲染（对标 Raycast List 的信息架构）
    case action(PluginActionButton) // 可点击动作按钮
    case wave(PluginWave)           // 右对齐波形；槽位容量、采样与语气由插件声明，像素由宿主映射
}

/// 布局间距枚举档位：插件只声明「疏 / 常规 / 紧」，具体数值由宿主映射 FluidTheme 具名常量
/// （C1：插件严禁内联间距数值，违反视觉度量唯一出处纪律）
public enum PluginSpacing: String, Codable {
    case compact, regular, loose
}

/// 相对尺寸档位：插件声明相对量（如 small / medium / large），宿主映射具体像素
public enum PluginRelativeSize: String, Codable {
    case small, medium, large, readout
}
```

要点：

- `PluginContent` 是**呈现描述**不是视图实现：宿主渲染器把它映射为 SwiftUI 时统一下发 `FluidTheme.Panel` / `FluidTheme.Chrome` 视觉度量（对齐 2.13「视觉度量唯一出处」——宿主支持层是唯一消费方，插件不内联任何视觉常量）。**间距与尺寸一律经 `PluginSpacing` / `PluginRelativeSize` 枚举档位声明，数字由宿主映射具名常量（C1）**——插件可声明布局档位，但不得内联像素数值。
- `PluginList` 是命令结果的载体（B2 命令层的信息架构），支持搜索过滤元数据，为后续「命令可搜索」预留。

---

## 5. 承载模型：两层 + 命令层

### 5.1 常驻指示层

- 插件仍可在快照里发布 `indicatorContent`。紧凑态怎么排见 `AGENTS.md` 3.1，进程去留见 `AGENTS.md` 2.8。
- 快照不增加耳翼内容字段。展开态耳翼由宿主绘制，不在那里堆指示器。

### 5.2 展开页

- 悬停、点击与托盘切换展开后的主槽是命令搜索。谁被打开、搜索如何过滤、收起后回到哪里，见 `AGENTS.md` 2.8，此处不复述。
- `isEngaged` 仍由插件经 `PluginHost.update(engaged:)` 上报。`PluginRegistry.activePlugin` 只服务生命周期派发，不挑选用户看见的那一页。
- 没有已启用命令时，搜索页里是空态引导，文案区分「未安装插件」与「全部停用」（见 8.2）。这不是伪造的插件面孔。
- 用户打开插件后：有 `mainContent` 就画它，画幅用该插件的 `preferredExpandedSize`；没有就由宿主按 `descriptor.commands` 画一页，画幅与启动器相同（`FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH` / `LAUNCHER_EXPANDED_HEIGHT`）。
- 搜索为空时，命令列表上方是常驻摘要。`PluginDescriptor.showsLauncherCard` 缺省为 false，旧描述仍能解码。快照增加可选的 `launcherContent`，缺省为 nil，不升 `apiVersion`。这是摘要，不是整页；谁能占名额、卡片何时让位给搜索，见 `AGENTS.md` 2.8。点卡片等于打开该插件。
- 左耳翼是宿主画的身份：启动器是平台标记，打开插件后是该插件的图标和名称。右耳翼见 5.3。

### 5.3 命令层（可寻址入口）

- 命令 = `PluginCommand`（id / name / icon / 描述 / 可选快捷键 / `presentation` / `contexts`）。快捷键的默认值写在命令声明里。用户覆盖存在 `UserSettings.commandShortcutOverrides`，清空后回到声明。启动器快捷键的默认值是 `UserSettings.DEFAULT_LAUNCHER_SHORTCUT`。
- **呈现**（缺字段按 `.page`、空上下文解码，不因此升 API 版本）：
  - `.page`：没有上下文时先展开实况。有上下文时先解析；失败只弹轻提示，不调用插件。解析成功后再展开，结果进入下面的主槽返回栈。
  - `.toast`：不预先展开。成功且 `message` 非空时，在光标所在屏以定时驻留画一行。画幅见 `FluidTheme.Dimension.TOAST_EXPANDED_WIDTH` 与 `TOAST_EXPANDED_HEIGHT`，停留见 `FluidTheme.Timing.TOAST_DISPLAY_DURATION`，驻留规则见 `AGENTS.md` 3.2 I4。轻提示是独立插槽填充者，标识由该面板自己声明，不改其他屏上正在显示的插件画幅。
  - `.silent`：成功不画界面。失败仍用轻提示。
- **上下文**：宿主在 `execute` 之前解析，失败不调用插件。`PluginCommandContext.finderTargets` 的参数键是它的 raw value，多项 POSIX 路径以换行拼接。有选中项时是这些文件或目录；没有选中项时是窗口正在显示的目录。没有窗口、当前视图没有目录、或自动化未授权：轻提示失败，不回退到桌面。插件不得自己向访达发 Apple Event。启动器或已打开插件需要这份路径时，宿主用同一套解析结果调用 `applyLauncherContext`。成功仍用上面的键；失败改用 `PluginCommandContext.finderTargetsMessageKey`，不把空路径当成成功。何时刷新见 `AGENTS.md` 2.8。插件把收到的路径或失败句画进 `launcherContent`，需要时也画进 `mainContent`。
- **命令不是面板**。不为每条命令登记 `IslandSurface`。搜索行按命令名、命令说明和插件名过滤。点一行按 `presentation` 执行。另有打开插件的入口，不执行命令。右耳翼只放当前打开插件的命令，外加返回启动器；放不下时由宿主折叠。启动器的右耳翼只有设置入口。
- **注销**：插件断开、崩溃降级或被停用时，注销它的热键。没有登记过命令面板时，注销面板是空操作。
- **全局快捷键**：命令可声明可选全局快捷键。宿主以生效值注册（有覆盖用覆盖，否则用声明）。冲突一律报给用户，严禁静默后注册覆盖先注册。命中后该按键不再交给前台应用。`InteractionMonitor` 的 `.keyDown` 监视吞不掉命令热键。录制快捷键时，这次按键归录制，规则见 `AGENTS.md` 3.2。热键怎么呈现由 `presentation` 决定：`.page` 进入该插件，`.toast` 与 `.silent` 不进入。
- **持键**：只有点搜索框、启动器热键或录制快捷键才让面板成为 key window。悬停展开不抢前台应用的键盘。见 `AGENTS.md` 3.2。
- **主槽返回栈**（只服务 `.page`）：宿主为当前打开的插件持有一叠主槽内容。栈底是该插件经 `publish` 推送的 `mainContent`；没有主槽声明时，栈底是宿主按命令清单画的页，最近一条结果说明写在这一页上。`execute` / `perform` 的结果若带快照，写回当前页：根页调用 `applySnapshot`，不新压一层；已经压入的页替换栈顶（带 `message` 时，这一层是说明加主内容）。只有纯 `message` 才压入新页。结果里的指示器与 engaged 不进栈。栈深超过根页面时，右耳翼显示宿主绘制的返回按钮，点击弹出一层；回到根页面后，右耳翼恢复该插件的命令和返回启动器。插件不提供关闭或返回控件。显式收起（AGENTS.md 3.2：点空白、点岛外、Esc、托盘切换）以及插件请求收起时清空该栈。收起同时清空打开的插件，再次展开从启动器开始。全程在展开态视口内完成（AGENTS.md 2.10）。

---

## 6. 偏好体系

### 6.1 Schema 声明（插件侧，唯一事实）

```swift
/// 插件偏好 schema：由插件声明字段，宿主自动生成设置表单（对齐 Raycast preferences 的自动生成形态）
public struct PreferenceSchema: Codable {
    public let fields: [PreferenceField]
}

public enum PreferenceField: Codable {
    case toggle(id: String, label: String, defaultValue: Bool)
    case stepper(id: String, label: String, min: Double, max: Double, step: Double, defaultValue: Double)
    case text(id: String, label: String, placeholder: String, defaultValue: String)
    case secure(id: String, label: String, placeholder: String)  // 敏感凭据，宿主经 Keychain 存取
    case picker(id: String, label: String, options: [(String, String)], defaultValue: String)
}
```

### 6.2 存取（宿主侧，单一出口）

- 偏好值持久化仍走 `SettingsStore` 单一出口（AGENTS.md 2.6）：新增 `UserSettings.pluginPreferences: [String: PluginPreferenceValues]`，以插件 ID 为一级键（插件二次命名空间），字段 ID 为二级键。
- **secure 字段不落盘**：敏感凭据宿主经 Keychain 存取（对齐 2.4 Fail-Fast——禁止把凭据明文落 UserDefaults）。
- **schema 演进**：新增字段按 AGENTS.md 3.3 偏好演进纪律在逐字段容错解码登记；删除字段引入 `PluginDeprecatedCodingKeys` 登记废弃（对齐 `UserSettings.DeprecatedCodingKeys` 既有模式）。该纪律的边界（持久化格式跨版本差异）同样适用，不豁免运行时数据异常。

### 6.3 设置面板自动生成

- 插件页由平台统一绘制，插件不提供设置视图。
- 列表是索引：图标、名称、描述、生效快捷键的键帽、启用开关。点开关只改启用。点行的其余区域进入该插件。键帽由平台格式化，插件不画。列表顶部有启动器快捷键。
- 详情固定三段：抬头（描述与启用）、命令（名称、描述、键帽；未声明且无覆盖时显示无）、偏好。声明了 `showsLauncherCard` 的插件，抬头里多一行「在启动器常驻」。能不能打开、名额满时的提示，见 `AGENTS.md` 2.8。偏好只在 `descriptor.preferenceSchema` 有字段时出现，控件复用 `Settings/Components` 的行容器、数值步进与开关。
- 点键帽后按下新的组合即写入覆盖。Esc 取消，不收起岛体。已有覆盖时可以恢复声明值。冲突仍标在这一行上，不静默覆盖。
- 加载时的冲突卡留在列表顶部。进入插件后，未注册成功的那条命令上再标原因。
- 行内按钮的命中区必须铺满该行（AGENTS.md 3.2 I2）。
- 页面层不需为任一具体插件写死字段。

### 6.4 偏好值下发通道（A1：插件进程如何拿到自己的配置）

schema 声明（插件→宿主）、存储与 UI（宿主）之外，**值的下发（宿主→插件）是第三条必经通道**，否则整套偏好体系对插件进程不可见：

- **全量下发时机**：握手完成后宿主立即向插件 `applyPreferences(values:)` 全量下发一次当前值（已存值或 schema 默认值）；此后用户在设置面板的每次变更，宿主即时推送增量。
- **secure 字段的下发**：宿主从 Keychain 读出后，经业务通道把原值发给**该插件自己**。凭据是插件的私有物，回传其属主不构成越权。脱敏只发生在日志里。严禁出现在非属主插件可见的任何通道。
- **插件不自存偏好**：插件进程一律不自行持久化偏好值（无第二处出处，对齐 2.6 单一出口）；重启后值一律来自宿主的握手全量下发。
- **接口落位**：`CanopyPluginService` 增加 `func applyPreferences(values: PluginPreferenceValues)`（host→plugin 方向，与 `onExpand` / `onCollapse` 同通道）。

```swift
/// 插件偏好值集合：以字段 ID 为键；secure 字段的值同结构下发（仅宿主→属主插件单向）
public typealias PluginPreferenceValues = [String: PluginPreferenceValue]

public enum PluginPreferenceValue: Codable, Equatable {
    case bool(Bool)
    case number(Double)
    case text(String)
    case secure(String)   // 经业务通道原样发给属主插件；日志一律脱敏；落盘只进 Keychain
    case selection(String)
}
```

---

## 7. 协议版本化与核心演进纪律

### 7.1 版本协商

- `PluginDescriptor.apiVersion` 必须与 `CanopyPluginXPCConstants.currentAPIVersion` 相等；不相等时宿主记录并拒载（Fail-Fast）。Info.plist 的 `PluginAPIVersion` 装载前核对，值与该常量相同。
- 兼容的增补字段用 `decodeIfPresent` 和声明默认值，留在同一 `apiVersion`。缺字段等于「当时还没这个声明」。不兼容的线上变更才升版本。
- 传输层是 `@objc` 协议，没有 Swift 默认实现。给传输层新增方法就是破坏性变更，必须升 API 版本。类型安全层可以给本进程内的调用方提供便利封装，这不表示旧插件可以不改就连上新的传输方法。

### 7.2 Deprecation 通道

- 插件层采用与持久化层同构的纪律：被移除的接口原占位登记为「已废弃并忽略」（如 `DeprecatedPluginAPI`），既有握手载荷里多余键不导致解码失败。
- 该纪律适用边界同样严格限于「契约跨版本差异」，不豁免运行时逻辑异常（对齐 3.3 的边界性声明）。

### 7.3 稳定性纪律（承载模型排序键）

- 搜索结果和插件列表的**呈现顺序**一律以 `manifest.priority` 为稳定排序键，**严禁**以 `isEngaged` 等易变运行时值为键——否则每次状态变化都会打乱界面次序引发跳动。

---

## 8. 分发、打包与兼容层

### 8.1 插件产物 `.canopyplugin`

- 结构：`Contents/MacOS/<可执行>` + `Contents/Info.plist`（声明插件 ID、API 版本、作者、图标、最低系统版本）。
- **签名与权限（决策 Q3 + B3）**：宿主拉起前一律 `SecStaticCodeCheckValidity` 校验签名，但**对 ad-hoc 签名实行分支策略**（ad-hoc 无签名身份，「bundle 标识符与签名主体一致」规则无法适用）：
  - **用户插件目录**（`~/Library/Application Support/CanopyDeck/Plugins`）：要求**有效身份签名**（Developer ID 或本地证书），bundle 标识符与签名主体一致，不通过即拒载（Fail-Fast）。
  - **开发插件目录**（`Plugins-Dev`）：接受 ad-hoc 签名；首次信任时宿主记录该 bundle 的 **cdhash 钉扎**（pin），后续拉起校验 cdhash 一致（防止二进制被篡改而签名不变），不一致即拒载。
  - 插件以**无特权身份**运行，不授予特殊 entitlement。TCC，以及读取其他应用的状态，走宿主：访达目标由宿主解析后放进命令参数（5.3）。启动应用与写入剪贴板是插件自己的副作用。插件不得自己弹 TCC（AGENTS.md 2.7）。本轮不引入 App Sandbox。
- **目录**：内置插件打包进宿主 `Resources/Plugins`；用户插件置于 `~/Library/Application Support/CanopyDeck/Plugins`。插件 ID 的主键规则见 3.2。
- **开发态加载**：宿主提供开发插件目录（`Plugins-Dev`）。目录变更后的热重载尚未做，见第 9 节。

### 8.2 现状 `CanopyPlugin` 的去留与 Demo 清退（决策 D）

- **`BuiltinDemoPlugin` 彻底删除**（决策 D 平台纯净原则）：初版占位 Demo 不降级、不保留——文件整体删除，平台层不承载任何功能面孔。
- **logo 资产迁移平台层**：`CanopyLogoView` / `logoImage` 是托盘图标（`StatusItemIcon`）的唯一资源底——logo 属平台 chrome 资产（托盘图标是平台能力，不是功能内容），须从 `BuiltinDemoPlugin.swift` 迁出到平台层（与 `StatusItemIcon` 同处或收敛至 `FluidTheme` 资源层），迁移后删除原文件。
- **空态文案区分**：删除 Demo 后「无插件」与「全部停用」两种空态共享现成的空态引导组件，但**文案须区分**：无已安装插件 → 引导安装；全部已停用 → 引导前往设置启用。
- **`CanopyPlugin` 协议移除**：现状 `CanopyPlugin`（AnyView 声明式）与 XPC 模型不兼容（视图无法跨进程），**不设双轨长期并存**；Demo 删除后协议即无实现者，P5 阶段原子移除。迁移期间经**单 Commit 原子切换**（见第 9 节），不留过渡双轨。

---

## 9. 已决定、本阶段不做

契约、渲染、偏好、命令呈现、返回栈、可吞键热键、启动器搜索、快捷键录制与进程去留已经按正文落地。持键只覆盖搜索框和快捷键录制，见 `AGENTS.md` 3.2。下面这些已经决定，不在本阶段实现，也不要用文档去要求代码先补上：

- 交互式列表与表单。现有声明树里的列表和表单是静态的。搜索框不是这份声明树。
- 剪贴板由宿主持有。现在写入剪贴板是插件自己的副作用（8.1）。
- 开发目录变更后的热重载，以及已钉扎 cdhash 的重新确认。扫描发生在启动与显式加载。
- 热键只在访达处于前台时生效。现在热键是全局的。
- 终端与编辑器列表之外的自定义外部应用。

---

## 10. 历史迁移涉及的文件

下表是当时的迁移地图，不是待办。当前契约以正文为准。

| 文件 | 改动 |
| :--- | :--- |
| `Package.swift` | **新增 `CanopyPluginSPI` 库 target（A3）**：独立共享协议类型模块（描述模型 + 传输层 `@objc` 协议 + 类型安全层封装），宿主与插件进程双方依赖，**不放 `CanopyDeckKit`**（避免插件链接宿主全框架与 `Bundle.module` 资源）；`PluginManifest` / `PluginPriority` 从 `CanopyDeckKit` 迁入此 target（A5） |
| `Sources/CanopyPluginSPI/**` | **新增（A3）**：`PluginDescriptor` / `PluginSnapshot` / `PluginContent` / `PreferenceSchema` / `PluginManifest` / `PluginPriority` 等 Codable 模型 + 底层 `@objc` 传输协议 + 双方类型安全层 |
| `scripts/build_app.sh` | **新增插件打包管线（A3）**：编译插件可执行 → 组装 `.canopyplugin` bundle → 签名 → 拷入 `Resources/Plugins`；签名身份须与宿主一致（脚本 L119 `--deep` 整体重签不会覆盖插件签名） |
| `Sources/CanopyDeckKit/Host/CanopyPlugin.swift` | P5 协议原子移除（Demo 删除后无实现者，协议不兼容 XPC 模型，见 8.2） |
| `Sources/CanopyDeckKit/Host/PluginRegistry.swift` | P2 扫描/协商/拉起改造；仲裁与引用计数字面保留 |
| `Sources/CanopyDeckKit/Host/PluginLiveSurface.swift` | P3 描述模型渲染器化 |
| `Sources/CanopyDeckKit/Host/IslandSurface.swift` | P3 紧凑槽位改为多插件聚合语义（协议扩展） |
| `Sources/CanopyDeckKit/Host/IslandSurfaceResolver.swift` | P3 新增**动态注销能力**（插件断开/崩溃/停用时注销其命令面板与热键，见 5.3 B4） |
| `Sources/CanopyDeckKit/Host/BuiltinDemoPlugin.swift` | **P5 彻底删除**（决策 D）；`CanopyLogoView` / `logoImage` 迁出至平台层（`StatusItemIcon` 同处或 `FluidTheme` 资源层，托盘图标依赖，8.2） |
| `Sources/CanopyDeckKit/Core/Interaction/GlobalHotKeyManager.swift` | **P4 新增**（B4 / R4）：系统级热键注册/注销/冲突检测，命中后吞键。`InteractionMonitor` 的 `.keyDown` 只保留 Esc 收起 |
| `Sources/CanopyDeckKit/Core/Persistence/UserSettings.swift` | P4 增 `pluginPreferences` 二级命名空间 + `PluginDeprecatedCodingKeys` |
| `Sources/CanopyDeck/Settings/Pages/PluginSettingsPage.swift` | P4 插件列表与详情；命令、键帽与偏好 schema 由平台绘制 |
| `Sources/CanopyDeck/CanopyDeckApp.swift` | P2 插件目录扫描启动；P5 注册入口改扫描驱动 |
| `Tests/CanopyDeckTests/PluginRegistryTests.swift` | P2 增协商/崩溃降级用例 |
| `Tests/CanopyDeckTests/CanopyPluginTests.swift` | P5 重写为 XPC 桩仿真测试（双层协议内存传输单测） |
| `Tests/CanopyDeckTests/SettingsStoreTests.swift` | P4 增插件偏好 schema 演进用例 |
| `AGENTS.md` | 2.8 修订（本条先行，见配套编辑）；P6 对齐决策 D 平台纯净原则 |
| `docs/` | 本文件 + P6 作者手册 |

---

## 11. 前置与二轮决策（已确认）

前置决策（Q1-Q4）于首轮设计评审确认；二轮决策（B1-B4）于第二轮审查确认。正文各章节已同步（标注「决策 Qn / Bn」）。记录于此作为实施基线：

| # | 决策点 | 结论 | 正文落位 |
| :--- | :--- | :--- | :--- |
| Q1 | 插件进程部署形态 | **独立可执行**：`Process` 拉起，不用 Embedded XPC Service。现行业务通道以 3.2 与 R5 为准，进程去留以 R1 为准 | 3.2 |
| Q2 | 状态快照粒度 | **事件驱动 + 宿主合并窗口**：仅在状态实际变化时推送；宿主合并窗口内至多 apply 一次；快照 Equatable diff 无变化跳过渲染；窗口常量落 `FluidTheme.Timing` | 4.2 |
| Q3 | 插件进程权限 | **签名验证**。TCC 与读取其他应用状态走宿主；启动应用与写剪贴板是插件自己的副作用。插件不弹 TCC。不引入 App Sandbox | 8.1 |
| Q4 | `isEngaged` 判定与仲裁 | **宿主仲裁 + 去抖**：engaged 变化经专用事件通道上报、宿主缓存最近已知值、去抖窗口内不切换；仲裁唯一事实不变 | 4.2 |
| B1 | 冷启动空窗与宿主面孔 | **零面孔（决策 D）**：平台不内建功能面孔。紧凑态按 `AGENTS.md` 3.1 画指示器。展开第一页是命令搜索；没有命令时搜索页里是空态引导 | 3.2, 5.2, 8.2 |
| B2 | 展开态两翼归属 + 紧凑态 | **耳翼由宿主绘制**。展开第一页是命令搜索；打开插件后右耳翼只放该插件的命令。紧凑态指示器排布见 `AGENTS.md` 3.1 | 5.1, 5.2, 5.3 |
| B3 | ad-hoc 签名策略 | **ad-hoc 仅限开发目录**：用户目录要求有效身份签名；开发目录接受 ad-hoc + 首次信任 cdhash 钉扎 | 8.1 |
| B4 | 命令入口归属与快捷键 | **搜索命令 + 当前插件耳翼 + 全局热键**。命令不是面板。呈现由 `presentation` 决定。声明值可被设置覆盖。热键必须吞键，见 R4 | 5.3 |
| R1 | 进程去留 | 退出条件只写在 `AGENTS.md` 2.8：无紧凑指示内容且全平台展开计数为 0 才 `shutdownRequest`。`isEngaged` 不保留进程。收起只停高频计算 | 3.2 |
| R2 | 展开通知的信息量 | 维持全平台 0→1 / 1→0 各一次。`displayID` 只标识推动边界的那块屏。v1 不按屏区分内容 | 4.2 |
| R3 | 主槽返回栈 | 只服务 `.page`。带快照的结果写回当前页，纯说明才压栈。返回按钮是宿主右耳翼 chrome。显式收起与插件请求收起清空栈；悬停收起保留 | 5.3 |
| R4 | 热键吞键 | 命令热键在系统级注册，命中后前台应用收不到该键。`.keyDown` 监视不再承担命令热键 | 5.3 |
| R5 | 业务通道 | 匿名 endpoint 无法用公开归档交给宿主。现行业务帧走标准输入输出分帧。身份与治理不依赖通道种类 | 3.2 |

第三轮决策（R1–R5）已闭合。契约以正文为准。第 9 节列出已经决定、本阶段不做的事。
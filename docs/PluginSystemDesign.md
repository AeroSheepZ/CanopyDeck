# CanopyDeck 插件系统设计文档（PluginSystemDesign）

> 文档定位：本文件是**插件系统设计完善的正式设计基线**，描述目标架构、进程边界、SPI 契约、承载模型、偏好体系、协议版本化与迁移阶段。后续一切实现与本文件为准，本文件与代码不符时以本文件为基线推进修正，直至实现完成后回归对齐。
>
> 依据 AGENTS.md 第 0 章「事实唯一归属」：本文件**不承载**架构不变量，凡架构事实引用 `AGENTS.md` 对应章节；不复制不变量原文，不复述数值。新引入的具名常量只声明「存在与位置」，具体数值在代码落地时以具名常量声明为唯一出处，本文件不内联数值。
>
> 背景文档：[`docs/PluginSystemAnalysis.md`](./PluginSystemAnalysis.md)（现状诊断与 Raycast 对比，7 条问题逐条解析）。

---

## 1. 决策基线（已确认）

| 决策点 | 选择 | 内容 |
| :--- | :--- | :--- |
| A 边界形态 | A2 修正版 | **XPC 隔离插件逻辑**（子进程），**UI 渲染恒在宿主主进程主线程直读**；渲染树严禁跨进程触碰（AGENTS.md 2.8 红线保留） |
| B 承载模型 | B2 两层 + 命令层 | 常驻指示层（两翼槽多插件共存）+ 展开焦点层（主槽 isEngaged 仲裁）+ 命令层（可寻址入口） |
| C 配置与生命周期 | C2 完整版 | 插件级偏好命名空间 + displayID 生命周期通道 + 子页面导航 + 协议版本化与迁移通道 |
| D 平台纯净原则 | 零面孔 | **平台层只承载平台能力**（视口/几何/交互/状态机/布局/设置基础设施/插件宿主/权限/持久化），**一切面向用户的功能内容一律以插件形式进入**。`BuiltinDemoPlugin` 为初版占位示例，本轮**彻底删除且不内建任何替代面孔**：无插件时岛完全隐退（紧凑态耳翼收拢不可见，展开态空态引导），**岛随内容醒来**。预置功能未来以 XPC 插件形式随包分发，不经平台层后门。 |

配套修订：`AGENTS.md` 2.8 只保留进程隔离与渲染铁律。通道形态以本文件 3.2 为准，不在 `AGENTS.md` 复述。

---

## 2. 目标与问题映射

设计要解决的 7 条现状问题（详见 PluginSystemAnalysis.md 第 3 节）与本研究采用机制的对应关系：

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
- **Fail-Fast（AGENTS.md 2.4）**：XPC 协商未命中版本、插件不可信签名、重复 ID——一律记录并阻断，绝不猜测兜底。

### 3.2 进程生命周期

- **部署形态（决策 Q1，通道见本条）**：插件为独立可执行，宿主以 `Process` 拉起。**数量与内容动态增删，无编译期绑定**；不使用编译期嵌入的 Embedded XPC Service（其数量写死，与分发模型冲突）。
- **业务通道（现行）**：匿名 `NSXPCListenerEndpoint` 含 Mach port，公开 API 只允许 `NSXPCCoder` 编码，写不进管道。因此现行业务帧走标准输入输出上的分帧协议（`PluginPipeHostTransport` / `PluginPipeServiceTransport`）。身份、签名、退出计数、返回栈与热键不依赖这条通道的种类。`PluginEndpointHandoff` 与匿名 listener 类型仍在仓库中，生产拉起不使用。
- **身份**：注册、偏好、热键与命令面板的主键一律是握手返回的 `manifest.id`。Info.plist 声明的插件 ID、代码签名标识符与 `manifest.id` 不一致则拒载。bundle 文件名不是身份。
- **拉起**：按需。`PluginRegistry` 扫描三处目录：内置 `Resources/Plugins`、用户目录、开发目录 `Plugins-Dev`。签名规则见 8.1，此处不复述。声明了常驻指示器的插件在启用后拉起，以便紧凑态耳翼有内容可画。只有命令或展开页的插件，在命令、热键或它成为展开焦点时拉起。握手对齐协议版本。
- **进程去留与收起后的计算**：退出条件、慢更新与 `isEngaged` 不保留进程，一律以 `AGENTS.md` 2.8 为准。本文件不另写一套。
- **正常退出与崩溃**：宿主已经发出 `shutdownRequest` 之后的进程结束是正常退出，不计崩溃。同一次退出若同时出现连接失效与进程结束，只记一笔。未发出 `shutdownRequest` 的异常退出才记崩溃，短窗内超过阈值则标记降级（Fail-Fast，阈值落码时具名常量）。
- **崩溃隔离**：插件进程异常退出时宿主记录崩溃、降级呈现（紧凑态隐藏其指示器、展开态回退空态引导）。
- **冷启动快照未到达窗口（B1，零面孔版）**：自宿主启动到首个插件 `descriptor` / 快照经业务通道抵达之间存在确定性空窗（握手、验签、拉起均有耗时）。此窗口内：
  - 紧凑态：耳翼是否画出只看 `IslandSurface.compactWingVisibility(settings:)`（AGENTS.md 3.1）。冷启动尚无指示内容时两侧都不展示，胶囊与物理刘海等宽，屏上不可见——首帧几何与「无内容」语义天然一致，无需任何占位面孔；
  - 展开态：主槽位呈现**空态引导卡片**（现成组件，几何取默认展开画幅），文案区分「未安装插件」与「全部停用」两种场景（见 8.2）；
  - 首个快照到达后，耳翼随指示器内容长出——**岛随内容醒来**，唤醒形变即内容入场形变，无先后面孔切换。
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

### 5.1 常驻指示层（两翼槽，多插件共存）

- 每个插件在 `descriptor.indicator` 声明指示器的静态描述（存在性/默认图标/档位），**动态内容经快照的 `indicatorContent` 下发**。
- **多插件共存**：紧凑态两翼槽不再由单一 `activePlugin` 独占，宿主从所有启用插件的指示器构造**指示器堆叠**，按确定顺序排列（稳定性原则：以 `manifest.priority` 为排序键，严禁以 `isEngaged` 等易变运行时值为键，见第 7 节）。
- **分边与溢出（B2 决策）**：指示器按 `manifest.priority` 从高到低排列。第一个进左耳翼，其余进右耳翼。右耳翼放不下的由宿主截断，不渲染；被截断插件的展开焦点与命令不受影响。截断与既有 `lineLimit(1) + minimumScaleFactor` 文本降级正交叠加，插件不感知。左右跨度仍只取 0 或 `FluidTheme.Dimension.EAR_WING_SPAN`，几何由 `IslandLayoutEngine` 定夺。
- **耳翼是否画出**：只看 `IslandSurface.compactWingVisibility(settings:)`（AGENTS.md 3.1），其中已包含总开关、左右子开关与该侧有没有内容。本文件不另写收拢条件。冷启动空窗、零插件、该侧没有可展示内容时，对应耳翼不画出——**岛随内容醒来**（决策 D）。
- 实现路径：宿主聚合各插件快照的 `indicatorContent` 渲染为紧凑槽位内容，经 `IslandSurface` 既有槽位契约接入，不新增第二套渲染通路。
- 常驻指示层不参与展开焦点仲裁（AGENTS.md 2.12 两翼槽位定位天然支持该解耦，不违反 2.13 契约）。

### 5.2 展开焦点层（主槽位，isEngaged 仲裁）

- 保留现状仲裁规则核心（AGENTS.md 2.8「激活仲裁唯一事实」）：启用中 `isEngaged` 且优先级最高者胜出；**全部无实况即空态**（决策 D，零面孔——无兜底面孔伪造，见下文回落目标）。**仲裁语义不变**，仅实现载体从进程内直调变为 XPC 调用。
- `isEngaged` 判定权归插件进程（插件自己知道是否持有实况），经 `PluginHost.update(engaged:)` 专用通道上报宿主（A2：不再经 `stateStream`，该通道已删除）。
- **回落目标即空态（决策 D，零面孔）**：平台层不内建任何面孔（原 `BuiltinDemoPlugin` 为初版占位示例，本轮彻底删除，见 8.2）。无激活候选（零插件 / 全部停用 / 冷启动空窗 / 全部降级）时主槽位一律呈现**空态引导卡片**（现成组件，文案区分「未安装插件」与「全部停用」）——仲裁的 nil 结果即空态，**严禁伪造兜底面孔**（Fail-Fast 精神在呈现层的延伸）。
- **展开态槽位归属（B2 决策）**：快照没有展开态耳翼字段。展开时左耳翼是宿主用焦点插件的图标与名称合成的身份，右耳翼是命令入口、返回按钮与切换 chrome（见 5.3），主槽是返回栈当前层的主槽内容。指示器堆叠只存在于紧凑态。

### 5.3 命令层（可寻址入口）

- 命令 = `PluginCommand`（id / name / icon / 描述 / 可选快捷键 / 子页面内容或动作）。
- **可寻址**：命令可独立于插件主视图被唤起。命令面板标识约定为 `com.canopydeck.surface.command.<pluginID>.<commandID>`（`IslandSurfaceID` 为开放字符串标识，天然容纳动态命令空间）；重复标识注册一律 Fail-Fast（对齐既有 `registerBuiltin` 纪律）。
- **全量命令注入（B4 决策）**：宿主在展开态右侧耳翼注入**全部启用插件的命令入口**（沿用 AGENTS.md 2.13 的开关式契约，登记源扩展为命令清单）；命令按钮按所属插件优先级排序，**槽位容量不足时由宿主统一折叠进溢出菜单**——折叠是宿主对槽位容量的裁决，插件不感知，与指示器截断规则同精神（5.1）。
- **注销路径（B4 决策）**：`IslandSurfaceResolver` 新增注销能力——插件断开、崩溃降级或被停用时，宿主注销其全部命令面板与热键；命令面板生命周期与其插件连接严格同生共死，杜绝「死面板」残留（Fail-Fast：注销未注册标识原地阻断）。
- **全局快捷键（B4，第三轮改为可吞键）**：命令可声明可选全局快捷键。宿主以系统级热键注册（注册/注销/冲突检测——冲突一律报给用户裁决，严禁静默后注册覆盖先注册）。命中后该按键不再交给前台应用。`InteractionMonitor` 的 `.keyDown` 监视吞不掉按键，只保留 Esc 收起，不再承担命令热键。热键触发 = 执行该命令并按下面的返回栈规则呈现结果，视同程序化唤出（设驻留、不触碰 `isHoverSuppressed`，同 C2 纪律）。
- **主槽返回栈**：宿主为当前会话持有一叠主槽内容。栈底是焦点插件经 `publish` 推送的 `mainContent`。`execute` / `perform` 的结果若带快照，写回当前页：根页调用 `applySnapshot`，不新压一层；已经压入的页替换栈顶（带 `message` 时，这一层是说明加主内容）。只有纯 `message` 才压入新页。结果里的指示器与 engaged 不进栈。栈深超过根页面时，右耳翼显示宿主绘制的返回按钮，点击弹出一层；回到根页面后，右耳翼恢复命令入口与切换 chrome。插件不提供关闭或返回控件。显式收起（AGENTS.md 3.2：点空白、点岛外、Esc、托盘切换）以及插件请求收起时清空该栈，再次展开从根页面开始。悬停离开导致的收起保留栈。全程在展开态视口内完成（AGENTS.md 2.10）。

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
- 列表是索引：图标、名称、描述、已声明快捷键的键帽、启用开关。点开关只改启用。点行的其余区域进入该插件。键帽由平台把快捷键声明格式化，插件不画。
- 详情固定三段：抬头（描述与启用）、命令（名称、描述、键帽；未声明快捷键显示无）、偏好。偏好只在 `descriptor.preferenceSchema` 有字段时出现，控件复用 `Settings/Components` 的行容器、数值步进与开关。
- 快捷键这一轮只展示声明值，不在面板里录制改键。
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

- `PluginDescriptor.apiVersion` 必须与宿主的 `PluginAPIVersion.current` 精确相等；不相等时宿主记录并拒载（Fail-Fast）。v1 不设旧版并存窗口。
- 传输层是 `@objc` 协议，没有 Swift 默认实现。给传输层新增方法就是破坏性变更，必须升 API 版本。类型安全层可以给本进程内的调用方提供便利封装，这不表示旧插件可以不改就连上新的传输方法。

### 7.2 Deprecation 通道

- 插件层采用与持久化层同构的纪律：被移除的接口原占位登记为「已废弃并忽略」（如 `DeprecatedPluginAPI`），既有握手载荷里多余键不导致解码失败。
- 该纪律适用边界同样严格限于「契约跨版本差异」，不豁免运行时逻辑异常（对齐 3.3 的边界性声明）。

### 7.3 稳定性纪律（承载模型排序键）

- 常驻指示器堆叠、命令清单等**呈现顺序**一律以 `manifest.priority` 为稳定排序键，**严禁**以 `isEngaged` 等易变运行时值为键——否则每次状态变化都会打乱界面次序引发跳动。

---

## 8. 分发、打包与兼容层

### 8.1 插件产物 `.canopyplugin`

- 结构：`Contents/MacOS/<可执行>` + `Contents/Info.plist`（声明插件 ID、API 版本、作者、图标、最低系统版本）。
- **签名与权限（决策 Q3 + B3）**：宿主拉起前一律 `SecStaticCodeCheckValidity` 校验签名，但**对 ad-hoc 签名实行分支策略**（ad-hoc 无签名身份，「bundle 标识符与签名主体一致」规则无法适用）：
  - **用户插件目录**（`~/Library/Application Support/CanopyDeck/Plugins`）：要求**有效身份签名**（Developer ID 或本地证书），bundle 标识符与签名主体一致，不通过即拒载（Fail-Fast）。
  - **开发插件目录**（`Plugins-Dev`）：接受 ad-hoc 签名；首次信任时宿主记录该 bundle 的 **cdhash 钉扎**（pin），后续拉起校验 cdhash 一致（防止二进制被篡改而签名不变），不一致即拒载。
  - 插件以**无特权身份**运行、不授予任何特殊 entitlement，能力一律经宿主白名单转发；需要 TCC 权限时经宿主 `PermissionManager` 集中引导（AGENTS.md 2.7），禁止插件自行弹授权框。本轮不引入 App Sandbox（对纯逻辑子进程属过度工程），第二版若需更强隔离在「签名 + 白名单」基础上叠加。
- **目录**：内置插件打包进宿主 `Resources/Plugins`；用户插件置于 `~/Library/Application Support/CanopyDeck/Plugins`。插件 ID 的主键规则见 3.2。
- **开发态加载**：宿主提供开发插件目录（`Plugins-Dev`）。目标是目录变更时热重载（卸掉再建连接）。这一点尚未落地，见 9.1。

### 8.2 现状 `CanopyPlugin` 的去留与 Demo 清退（决策 D）

- **`BuiltinDemoPlugin` 彻底删除**（决策 D 平台纯净原则）：初版占位 Demo 不降级、不保留——文件整体删除，平台层不承载任何功能面孔。
- **logo 资产迁移平台层**：`CanopyLogoView` / `logoImage` 是托盘图标（`StatusItemIcon`）的唯一资源底——logo 属平台 chrome 资产（托盘图标是平台能力，不是功能内容），须从 `BuiltinDemoPlugin.swift` 迁出到平台层（与 `StatusItemIcon` 同处或收敛至 `FluidTheme` 资源层），迁移后删除原文件。
- **空态文案区分**：删除 Demo 后「无插件」与「全部停用」两种空态共享现成的空态引导组件，但**文案须区分**：无已安装插件 → 引导安装；全部已停用 → 引导前往设置启用。
- **`CanopyPlugin` 协议移除**：现状 `CanopyPlugin`（AnyView 声明式）与 XPC 模型不兼容（视图无法跨进程），**不设双轨长期并存**；Demo 删除后协议即无实现者，P5 阶段原子移除。迁移期间经**单 Commit 原子切换**（见第 9 节），不留过渡双轨。

---

## 9. 迁移阶段（实施顺序）

| 阶段 | 内容 | 验证 |
| :--- | :--- | :--- |
| P1 契约落地 | 新增 `CanopyPluginSPI` 库 target：`PluginHost` / `CanopyPluginService` / `PluginDescriptor` / `PluginSnapshot` / `PluginContent` / `PreferenceSchema` 等 Codable 模型 + 传输层 `@objc` 协议 + 类型安全层（A1/A3）；`PluginManifest` / `PluginPriority` 从 `CanopyDeckKit` 迁入此 target（A5） | `swift build` + Codable 往返测试 |
| P2 宿主框架 | `PluginRegistry` 改造：目录扫描、`CanopyPluginSPI` 接入、XPC 连接（含调用超时降级，4.1）、版本协商、崩溃重启限次、B1 冷启动零面孔空态回落；生命周期引用计数外壳保留（含 B3 拔屏补报点） | `swift test`（双层协议的类型安全层以内存传输单测覆盖 + 少量真 XPC 集成测试） |
| P3 渲染器 | `PluginContent` → SwiftUI 映射器（`PluginLiveSurface` 改造）、两翼指示器聚合、命令入口全量注入（B4）+ 溢出折叠 | 手动运行 + 现有 `IslandSurfaceResolver` 测试 |
| P4 偏好与生命周期 | SettingsStore 二级命名空间、Keychain 存取、偏好值下发通道（6.4 `applyPreferences`）、设置面板自动生成、展开计数通知（AGENTS.md 2.8）、主槽返回栈（R3）、C2 插件展开专用路径、可吞键的系统级热键（R4） | `SettingsStoreTests` 增补 schema 演进用例 |
| P5 Demo 清退与协议移除 | `BuiltinDemoPlugin` **彻底删除**（决策 D）；`CanopyLogoView` / `logoImage` 迁移平台层（托盘图标依赖，8.2）；空态文案区分「未安装」与「全部停用」；`CanopyPlugin` 协议原子移除（无实现者即删除）；首个真实 XPC 插件接入验证 | 全量 `swift test` + `bash scripts/build_app.sh` 打包自测 |
| P6 收尾 | AGENTS.md 各处引用对齐（含决策 D 平台纯净原则）、README 特性更新、`docs/` 补插件作者手册、`.canopyplugin` 打包脚本 | 4.1–4.4 全流程 |

每阶段独立可验证，P2 之后宿主保持可运行（未迁移插件不注册，不破坏现状功能）。

### 9.1 相对本文件尚未对齐的实现

阶段表是当时的实施顺序，不是完成宣告。契约、渲染、偏好、命令、返回栈写回（5.3）、可吞键热键、进程去留（`AGENTS.md` 2.8）与设置页列表详情（6.3）已经按正文落地。仍未做、后续以本文件纠正代码的只有：

- 开发目录变更后的热重载（8.1）。现行扫描发生在启动与显式加载，目录变了不会自动卸掉再建连接。

---

## 10. 涉及现有文件清单（P1–P5）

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
| Q3 | 插件进程权限 | **签名验证 + 白名单**：`SecStaticCodeCheckValidity` 校验、无特权身份、能力白名单转发、TCC 经宿主 `PermissionManager` 引导；本轮不引入 App Sandbox | 8.1 |
| Q4 | `isEngaged` 判定与仲裁 | **宿主仲裁 + 去抖**：engaged 变化经专用事件通道上报、宿主缓存最近已知值、去抖窗口内不切换；仲裁唯一事实不变 | 4.2 |
| B1 | 冷启动空窗与宿主面孔 | **零面孔（决策 D）**：平台层不内建任何面孔；无插件时耳翼收拢、岛完全隐退；首个快照到达后岛随内容醒来；回落目标即空态引导（非伪造兜底面孔） | 3.2, 5.2, 8.2 |
| B2 | 展开态两翼归属 + 紧凑态溢出 | **展开归焦点插件**（现状语义延续）；紧凑态指示器按优先级从高到低填充，放不下即截断（宿主统一裁决，插件不感知） | 5.1, 5.2 |
| B3 | ad-hoc 签名策略 | **ad-hoc 仅限开发目录**：用户目录要求有效身份签名；开发目录接受 ad-hoc + 首次信任 cdhash 钉扎 | 8.1 |
| B4 | 命令入口归属与快捷键 | **全量命令聚合注入 + 全局热键**：全部启用插件命令注入右耳翼（溢出折叠）；新增全局热键管理（注册/注销/冲突检测）；`IslandSurfaceResolver` 增注销路径。第三轮起热键必须吞键，见 R4 | 5.3 |
| R1 | 进程去留 | 退出条件只写在 `AGENTS.md` 2.8：无紧凑指示内容且全平台展开计数为 0 才 `shutdownRequest`。`isEngaged` 不保留进程。收起只停高频计算 | 3.2 |
| R2 | 展开通知的信息量 | 维持全平台 0→1 / 1→0 各一次。`displayID` 只标识推动边界的那块屏。v1 不按屏区分内容 | 4.2 |
| R3 | 主槽返回栈 | 宿主持有主槽内容栈。带快照的结果写回当前页，纯说明才压栈。返回按钮是宿主右耳翼 chrome。显式收起与插件请求收起清空栈；悬停收起保留 | 5.3 |
| R4 | 热键吞键 | 命令热键在系统级注册，命中后前台应用收不到该键。`.keyDown` 监视不再承担命令热键 | 5.3 |
| R5 | 业务通道 | 匿名 endpoint 无法用公开归档交给宿主。现行业务帧走标准输入输出分帧。身份与治理不依赖通道种类 | 3.2 |

第三轮决策（R1–R5）已闭合。后续实现按第 9.1 节把代码对齐到本文件，不再从 P1 重做已经落地的契约。
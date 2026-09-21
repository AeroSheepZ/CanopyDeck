# CanopyDeck 开发准则与 Agent 协作规范 (AGENTS.md)

本文件是 **CanopyDeck** 项目的全局架构与开发指引，面向所有参与本仓库特性开发、插件扩展、重构优化、故障排查与日常维护的 AI 编程智能体（Agents）及人类开发者。任何代码修改均须严格遵守本规范。

---

## 目录
0. [事实唯一归属（Single Home per Fact）](#0-事实唯一归属single-home-per-fact)
1. [系统架构全景与模块职责](#1-系统架构全景与模块职责)
2. [核心工程哲学与架构不变量](#2-核心工程哲学与架构不变量)
3. [视口体系与流体交互准则](#3-视口体系与流体交互准则)
4. [研发自测与发布闭环工作流](#4-研发自测与发布闭环工作流)
5. [编码规范与协作纪律](#5-编码规范与协作纪律)

---

## 0. 事实唯一归属（Single Home per Fact）

**硬规则**：每一类事实在本仓库**有且只有一个权威「家」**；其余文档**只能引用，不得复制**——不得复述别处的定义，不得内联别处的数值。

违反此规则即制造「**文档幻觉**」：同一事实存在多个可能被读到的地方，AI 编程智能体便会随机采纳其中一个，产出与代码不符的方案与代码。

| # | 事实类型 | 唯一权威「家」 | 其余文档的义务 |
| :--- | :--- | :--- | :--- |
| 1 | 架构不变量、模块分层与职责、编码与协作纪律 | 本文件（`AGENTS.md`） | 唯一权威，其他文档不得重述 |
| 2 | 面向用户的安装与特性说明 | `README.md` | 不得陈述架构不变量，不得内联数值 |
| 3 | **一切数值常量与阈值** | **代码中的具名常量声明** | 文档**只准引用常量名，禁止内联数值** |

**推论（须自觉遵守）**：
- 需要引用数值时写常量名（如 `FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH`、`NotchGeometry.TOP_EDGE_HOT_ZONE_THRESHOLD`、`FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL`），**禁止写出数值本身**；代码若尚无具名常量，先抽常量再引名。
- 若某事实无处安放、或与既有文档冲突，**先向用户澄清再落笔**，不要新增第二处出处。

---

## 1. 系统架构全景与模块职责

CanopyDeck 是一款专为 macOS 打造的原生模块化灵动岛宿主平台（The Extensible Dynamic Island for Mac）。整个工程分为主应用入口（`CanopyDeck`）、核心框架（`CanopyDeckKit`）与全量自动化测试套件（`CanopyDeckTests`）。

### 1.1 技术栈基准表

| 维度 | 规范与具体选型 | 场景约束与设计哲学 |
| :--- | :--- | :--- |
| **语言与并发** | Swift 6.4 + async/await + Actor + @Observable | 全面采用原生 `@Observable` 宏实现属性访问级依赖追踪。高频事件判定（50Hz 光标/120Hz 视口形变）保持主线程无锁同步直接读取，杜绝 Actor 异步等待引入帧撕裂。Combine 严格限制于系统通知桥接。 |
| **UI 体系** | SwiftUI 内容 + AppKit NSPanel 异形浮层 | 通过 `IslandHostingView` 桥接，实现稳固吸顶视口（StableViewport）与像素级透明 Hit-Test 穿透。 |
| **架构设计** | 轻量 MVVM + 依赖注入 + 按屏隔离 StateMachine | 纯原生轻量单向流，拒绝引入重型 TCA 框架，避免高频事件下单向状态拷贝导致掉帧与内存激增。 |
| **依赖管理** | SPM 单 Package + 内部清晰目录分层 | 零第三方重型依赖库（Zero External Dependencies），保持极速编译、高可维护性与最小供应链攻击面。 |
| **数据持久化** | 强类型 Codable JSON / UserDefaults (`SettingsStore`) | 统一收敛为单入口强类型仓储，严禁在视图层散落 `@AppStorage`；拒绝 SwiftData/Core Data 避免拉起 SQLite 引擎引发常驻内存膨胀。 |
| **网络请求** | 原生 URLSession + async/await | 纯标准库实现轻量网络通讯，严禁引入 Alamofire 等冗余第三方网络包。 |
| **扩展系统** | 进程内原生 Swift Plugin SPI (`CanopyPlugin`) | 严格遵循 `@MainActor` 隔离与 `onExpand` / `onCollapse` 生命周期钩子，确保折叠态 0 CPU 占用；拒绝早期过早 XPC 引入渲染断层；未来若引入脚本仅作为纯后台数据源。 |
| **权限管理** | Accessibility + ScreenCapture 双权限探针 | 统一由 `PermissionManager` 集中检测与引导，遵循 Fail-Fast 原则，未授权时显式降级并在日志暴露，杜绝隐性失效。 |
| **测试与质量** | Swift Testing + XCTest | 基于 Apple 官方全新 Swift Testing 框架，全量覆盖几何测绘、状态机、持久化仓储、权限探针与插件 SPI。 |

### 1.2 核心模块分层

```
CanopyDeck/
├── Sources/CanopyDeck/               # 主应用入口
│   ├── CanopyDeckApp.swift           # 应用生命周期代理、托盘常驻与权限启动引导
│   ├── LoginItemManager.swift        # 基于 SMAppService 的登录自启动管理
│   └── SettingsView.swift            # 灵动岛内嵌设置面板（交互时序、外接热区、登录启动、权限状态与插件列表）
├── Sources/CanopyDeckKit/            # 核心领域框架
│   ├── Core/
│   │   ├── Viewport/                 # 常驻吸顶视口、穿透 Hit-Test 与多屏调度 (IslandPanel, IslandWindowCoordinator, IslandHostingView)
│   │   ├── Theme/                    # 纯黑实体底座形变与流体弹簧曲线 (IslandBaseShape, FluidSpring)
│   │   ├── Geometry/                 # 屏幕拓扑、刘海硬件几何测量与热区感知 (ScreenManager, NotchGeometry)
│   │   ├── Interaction/              # 顶边缘光标节流感知与有限状态机 (InteractionMonitor, IslandStateMachine)
│   │   ├── Layout/                   # 灵动岛布局与空间拓扑唯一事实源，渲染与 Hit-Test 共同消费 (IslandLayoutEngine, IslandSpatialLayout)
│   │   ├── Permissions/              # 系统权限检测与授权引导 (PermissionManager, PermissionType)
│   │   └── Persistence/              # 用户偏好单一真实来源与持久化 (SettingsStore, UserSettings)
│   └── Host/                         # 灵动岛宿主视图、插件抽象标准与注册仲裁 (IslandHostView, CanopyPlugin, PluginRegistry, BuiltinDemoPlugin)
└── Tests/CanopyDeckTests/            # Swift Testing 自动化单元测试套件
    ├── NotchGeometryTests.swift      # 物理刘海居中计算、外接屏 0 宽隐退与几何相等性测试
    ├── IslandStateMachineTests.swift # 紧凑态初始值、手动切换与幂等立接收起测试
    ├── IslandLayoutEngineTests.swift # 空间拓扑、冷启动隐匿态、紧凑/展开布局、平直屏隐藏归零与视口内矩形居中测试
    ├── PluginRegistryTests.swift     # 注册排序、engaged 仲裁、回落常驻与生命周期引用计数测试
    ├── SettingsStoreTests.swift      # 偏好默认值、持久化更新重载与重置默认值测试
    ├── PermissionManagerTests.swift  # 权限类型枚举、深层路由 URL 与状态判定测试
    └── CanopyPluginTests.swift       # 插件优先级排序、生命周期钩子与默认协议容错测试
```

### 1.3 单向数据流动拓扑

整个系统的状态流转严格遵循单向数据流原则，禁止逆向依赖：

```
[NSScreen / 系统屏幕拓扑]
           │
           ▼
     ScreenManager (几何测绘与 displayID 拓扑追踪)
           │
           ▼
 IslandWindowCoordinator (按 displayID 独立注册与面板生命周期对账)
           │
           ▼
     InteractionMonitor (全局 50Hz 节流顶边缘光标感知)
           │
           ▼
    IslandStateMachine (按屏独立的紧凑 / 悬停 / 展开交互状态机)
           │
           ▼
     IslandHostView / CanopyPlugin (SwiftUI GPU 驱动 120Hz 流体形变与插件渲染)
```

---

## 2. 核心工程哲学与架构不变量

任何改动不得破坏以下核心工程基石：

### 2.1 单一真实来源与多屏物理隔离 (Single Source of Truth)
- 每一台显示器（`displayID`）拥有完全独立的数据空间、几何配置、视口面板与交互状态机；
- **屏幕数量不设上限，一律按 `displayID` 注册与取用**：视口与状态机分别注册于 `IslandWindowCoordinator.panelsByDisplay` / `machinesByDisplay`，严禁出现写死屏数的结构（如主屏/副屏成对字段）；
- **坚决禁止任何跨屏状态借用或全局兜底**：状态机与面板未命中一律 Fail-Fast 返回 nil，绝不回退到其他屏幕；
- **严格遵循生命周期安全，杜绝构造递归重入**：单例类的 `init()` 内部严禁向外部广播同步全局通知（例如 `ScreenManager.init` 严禁调用触发广播的 `refreshAllScreens`），跨模块订阅必须使用 `.receive(on: RunLoop.main)` 切断重入栈，杜绝 `libdispatch` 递归锁死。

### 2.2 硬件级透明事件物理穿透 (Zero-Occlusion Passthrough)
- **稳固常驻吸顶视口（StableViewport）**：灵动岛窗口采用稳定常驻吸顶视口，高度与宽度预留充裕空间（常量见 `FluidTheme.Dimension.MAX_VIEWPORT_WIDTH` 与 `FluidTheme.Dimension.VIEWPORT_HEIGHT`），展开与收起绝不频繁创建、销毁或拉伸 `NSPanel` 原生窗口 Frame，杜绝黑边撕裂与跳动；
- **高精度像素级 Hit-Test 物理穿透**：通过 `IslandHostingView.hitTest` 严格限制鼠标认领范围。仅在当前灵动岛胶囊有效像素区（`currentIslandBounds`）内响应鼠标，其余透明区域 100% 物理直通底层应用（确保底层 Chrome 标签栏、书签栏及全屏操作毫无阻滞）；
- **平直外接屏常态完全直通**：无物理刘海的平直外接屏在未展开常态下，有效交互区严格归零（`currentIslandBounds == .zero`），底层窗口 100% 物理直通。

### 2.3 纯原生流体弹簧形变与官方公开 API
- **100% 官方公开 API**：杜绝使用私有 CGS / SkyLight 黑魔法，保持系统大版本升级的高鲁棒性；
- **流体弹簧阻尼曲线**：主面板尺寸拉伸与形变恒定采用 Apple 级物理弹簧（常量见 `FluidTheme.Animation.FLUID_SPRING`），过渡自然丝滑；
- **实体吸光纯黑底座**：采用 `IslandBaseShape` 贝塞尔弧度绘制喇叭口耳翼（半径常量见 `FluidTheme.CornerRadius.TOP_EAR`），描边形状采用平直顶边开口（`NotchBorderShape`），杜绝刘海顶边反光露白。

### 2.4 Fail-Fast 快速失败原则
- 遇到数据异常应遵循 Fail-Fast（快速失败）原则并在源头阻断；
- **严禁擅自兜底**：禁止自行添加猜测性兜底（如多层 `?? fallback` 级联）、容错补丁或对废弃旧逻辑的兼容层；严禁用私自容错掩盖底层架构缺陷与事实。

### 2.5 语言并发与属性级追踪不变量
- **全面采用 Swift 6 原生 Observation**：核心模型（`ScreenManager`, `IslandStateMachine`, `SettingsStore`）统一采用 `@Observable` 宏；
- **微秒级无锁同步直接读取**：高频交互与 120Hz 渲染时序中，状态与几何参数必须保持主线程无锁直接读取，严禁包装为 Actor 异步 `await` 造成跨 RunLoop 调度与帧撕裂（Frame Jitter）；
- **严格划定 Combine 边界**：Combine 仅允许作为系统级事件（如 `NotificationCenter` 的屏幕参数变动）的订阅桥接管道，业务状态流严禁退化回 `ObservableObject` / `@Published`。

### 2.6 单一出口配置持久化不变量
- **集中式配置仓储**：所有用户偏好读写强制通过 `SettingsStore` 强类型仓储（基于 Codable JSON / UserDefaults）集中管理；
- **严禁在视图层散落声明 `@AppStorage`**：破坏单一真实来源的多处散落持久化一律禁止；
- **杜绝重型数据库引擎**：严格禁止在轻量配置场景盲目引入 SwiftData / Core Data，杜绝后台拉起 SQLite 引擎与 WAL 上下文造成的常驻内存膨胀与冷启动延迟，坚守轻量常驻基准。

### 2.7 权限前置感知与 Fail-Fast 不变量
- **前置依赖强校验**：全局光标与碰顶监听必须经由 `PermissionManager.checkAccessibility()` 校验。未授权时显式降级并在系统控制台/日志中明确输出警告，严禁假装正常注册监听造成隐性失效；
- **双权限探针支持**：统一维护 Accessibility 与 ScreenCapture 双权限状态探针，系统设置跳转必须使用标准 URL 路由（`x-apple.systempreferences:com.apple.preference.security?Privacy_*`）。

### 2.8 插件 SPI 进程内契约与能耗自律不变量
- **UI 线程安全隔离**：插件声明式 UI 方法（`compactLeadingView`, `compactTrailingView`, `expandedView`）必须显式约束为 `@MainActor`；
- **生命周期能耗闭环**：宿主在展开与收起时必须准确派发 `onExpand()` 与 `onCollapse()` 通知；插件在收起后必须主动释放或挂起后台高频计时器与密集计算，坚守空闲态 0 CPU 铁律；
- **激活仲裁唯一事实**：多插件激活由 `PluginRegistry` 统一仲裁——持有实况内容（`isEngaged`）的插件中优先级最高者胜出，全部无实况时回落至优先级最低的常驻插件；重复插件 ID 注册一律 Fail-Fast 阻断；
- **多屏生命周期引用计数**：全平台展开计数 0→1 派发 `onExpand()`，1→0 向同一插件闭环派发 `onCollapse()`，插件 SPI 不感知 displayID；
- **坚持进程内 Swift SPI 优先**：现阶段严格采用进程内原生协议契约，杜绝过早设计 XPC 跨进程 UI 隔离引发的通信延迟与渲染撕裂；未来若引入外部脚本，必须限制为“纯后台异步数据源”，严禁脚本直接跨桥操控 120Hz 实时渲染树。

### 2.9 依赖与网络边界不变量
- **零外部重型依赖（Zero External Dependencies）**：整个框架与应用坚持 100% 纯原生 Apple 官方 SDK 构建，禁止引入第三方外部库；
- **原生网络请求**：若未来涉及更新检测或数据拉取，统一使用原生 `URLSession` + `async/await`，严禁引入 Alamofire 等重型网络包。

### 2.10 灵动岛单一视口闭环不变量（Single Island Viewport Invariant）
- **零独立窗口哲学**：CanopyDeck 坚守零独立原生系统窗口架构；
- **灵动岛全量交互闭环**：平台所有用户界面（包括插件实况、系统偏好设置、权限引导等）强制在灵动岛展开态流体视口内自闭环呈现；
- **严禁创建独立设置窗口**：严禁创建任何形式的独立辅助窗口（如 AppKit 独立设置面板、SwiftUI `Settings` / `WindowGroup` 场景）；
- **托盘直通展开态导航**：系统托盘菜单中的设置项直接展开当前显示器的灵动岛并切换至内嵌设置面板，达成沉浸式统一交互。

### 2.11 冷启动流体唤醒与空间拓扑不变量（Fluid Wake-up & Spatial Region Invariant）
- **冷启动首帧硬件死区隐匿**：视口建立首帧，胶囊宽度必须严格钳制为物理刘海硬件宽度（`physicalNotchRect.width`），耳翼完全收拢于不可见硬件死区内，严禁首帧直接跳变为终态宽度导致视觉跳闪；
- **流体弹簧展翅唤醒**：在微延迟（常量见 `FluidTheme.Timing.WAKEUP_ANIMATION_DELAY`）后由流体弹簧（常量见 `FluidTheme.Animation.FLUID_SPRING`）平滑向两端拉伸长出耳翼，耳翼内容同步执行微缩放与淡入；
- **非对称三区拓扑唯一事实**：胶囊内部所有交互与内容必须严格由 `IslandSpatialLayout` 空间拓扑网格驱动，禁止任何内容与物理刘海硬件死区（`hardwareNotchBounds`）产生重叠；展开态必须 100% 榨干利用刘海左右两翼空间（`leadingWingBounds` 与 `trailingWingBounds`），主视口安全下沉坐落于 `subNotchContentBounds`。

---

## 3. 视口体系与流体交互准则

### 3.1 多显示器物理适配
- **内建物理刘海屏 (`hasPhysicalNotch == true`)**：
  - 状态栏高度以系统安全区（`safeAreaTop`）实测为准；无安全区数据时兜底 `FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT`；
  - 顶部保留硬件级平滑耳翼（半径常量见 `FluidTheme.CornerRadius.TOP_EAR`，上限常量见 `FluidTheme.CornerRadius.TOP_EAR_MAX`）；
  - 紧凑态有效宽度统一由 `NotchGeometry.compactIslandWidth` 派生，耳翼跨度由常量 `FluidTheme.Dimension.EAR_WING_SPAN` 定义，耳翼内容必须施加容器级单行截断（`.lineLimit(1)`）；
  - 展开态下物理刘海两翼空间（外侧避让边距见 `FluidTheme.Dimension.WING_OUTER_PADDING`，内侧避让边距见 `FluidTheme.Dimension.WING_INNER_PADDING`）对称分配为左翼导航/徽标槽与右翼操作/指示槽，主视口以呼吸间距（常量见 `FluidTheme.Dimension.NOTCH_CONTENT_SPACING`）安全下沉避让。
- **外接平直显示器 (`hasPhysicalNotch == false`)**：
  - 平直屏无硬件死区，折叠常态下 `compactIslandWidth == 0.0` 且 `physicalNotchRect == .zero`；
  - 常态下 100% 隐形且鼠标完全穿透，不制造视觉污染；
  - 仅当用户开启外接热区开关（`UserSettings.enableExternalHotZone == true`）且光标碰触屏幕顶部中央受限热区（跨度常量见 `NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN`）时原位平滑唤出展开，收起后平滑淡退。

### 3.2 交互防抖与时序
- **碰顶唤醒深度**：光标距离屏幕顶边缘小于等于阈值（常量见 `NotchGeometry.TOP_EDGE_HOT_ZONE_THRESHOLD`）判定为碰顶；
- **移入意图识别防抖**：悬停展开延迟默认值派生自常量 `FluidTheme.Timing.HOVER_EXPAND_DELAY`，运行时以用户设置 `UserSettings.hoverExpandDelayMs` 为准，光标快速划过顶部不触发展开；
- **移出离开缓冲**：离开灵动岛后保留宽限缓冲（默认值派生自常量 `FluidTheme.Timing.COLLAPSE_DELAY`，运行时以 `UserSettings.collapseDelayMs` 为准），防止轻微滑出误收起；
- **冷启动流体唤醒微延迟**：视口就绪到启动展翅动画的等待时长由常量 `FluidTheme.Timing.WAKEUP_ANIMATION_DELAY` 唯一定义；
- **50Hz 节流熔断**：`InteractionMonitor` 按节流间隔（常量见 `FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL`）在顶部监听带（比例常量见 `NotchGeometry.TOP_EDGE_FUSE_BAND_RATIO`）之外快速熔断，不做无谓的距离计算，确保空闲时 0 CPU 占用。

---

## 4. 研发自测与发布闭环工作流

代码修改完成后，必须严格依次执行以下自检、测试与打包流程：

### 4.1 编译与静态检查
```bash
swift build
```
- 保证 **0 Error，0 Warning**；兼容 macOS 14.0+。

### 4.2 自动化单元测试验证
```bash
swift test
```
- 必须保证全量测试套件（Suite）与用例 **100% Passed（0 Failures）**，覆盖几何计算、状态机时序、持久化存储、权限探针与插件 SPI。

### 4.3 本地打包与签名
```bash
bash scripts/build_app.sh
```
- 自动完成以下流水线：
  1. 编译 Release 二进制文件；
  2. 组装标准 `.app` Bundle 目录结构与 `Info.plist`（配置 `LSUIElement = true`）；
  3. 优先执行本地持久证书代码签名（`CanopyDeck Development`，确保 TCC 权限永久记忆），未命中时安全回落 Ad-hoc 签名；
  4. 生成产物：`build/CanopyDeck.app`。

### 4.4 运行验证
```bash
open build/CanopyDeck.app
```
- 确认后台常驻进程正常启动；
- 确认状态栏出现 Sparkles 托盘图标；
- 确认托盘菜单「设置…」直接展开并切换至灵动岛内嵌设置面板，且时序/热区/登录启动改动即时生效；
- 确认刘海处/天顶处灵动岛响应悬停展开与收起；
- 确认透明区域对底层窗口（如浏览器标签栏）点击 100% 物理直通。

---

## 5. 编码规范与协作纪律

### 5.1 编码规范
- **语言习惯**：代码注释统一使用中文，变量名、函数名、文件名遵循标准英文命名；
- **命名惯例**：
  - 类名、结构体、枚举名：`PascalCase`；
  - 变量名、属性名、方法名：`camelCase`；
  - 静态常量与阈值：`UPPER_SNAKE_CASE`；
- **代码整洁**：严禁过度工程化与臆想抽象；任务完成后必须主动清理插入的临时调试打印（如 `print`、`NSLog` 等）；
- **杜绝使用任何 Emoji**：严禁在代码、注释、提交信息（Git Commit Message）、日志输出、脚本以及任何技术文档中使用任何 Emoji 符号，保持严谨工程风格；
- **杜绝未经允许的依赖版本回退**：严禁在未经明确讨论与用户授权的情况下，擅自降低或回退任何第三方依赖库、平台 SDK 目标或 Swift 工具链版本；
- **严禁擅自兜底**：禁止在未经明确讨论与用户授权的情况下，自行添加任何形式的猜测性兜底或废弃兼容层。

### 5.2 Git 提交规范
- **禁止未经许可的提交**：不要主动 commit / push，除非用户发出明确指令；
- **提交信息格式**：必须使用中文，严格遵循格式：`类型: 简短描述`（严禁包含任何 Emoji）；
  - 允许类型：`feat` / `fix` / `refactor` / `docs` / `chore` / `style` / `perf` / `test`；
  - 示例：`fix: 消除 ScreenManager 初始化同步通知递归死锁`。

### 5.3 安全协作红线
- **破坏性命令绝对禁令**：
  - **严禁执行** `git push --force` 或 `git push --force-with-lease`；
  - **严禁执行** `git reset --hard`；
  - **严禁执行** `rm -rf` 等破坏性删除非临时目录的操作；
- **配置与依赖安全禁令**：
  - **严禁未经授权回退任何依赖或工具链版本**；
  - **严禁在代码或文档中引入 Emoji 符号**；
- 遇到需要撤销历史的场景，必须通过前向安全提交或精准安全检出解决。

---

> **致 Agent 协作备忘**：重要改动先给方案（说明涉及文件、改动内容与理由），进入等待状态，获用户明确确认指令后再执行；方案设计坚守 Fail-Fast 原则与单一真实来源，切忌自行揣测假设。

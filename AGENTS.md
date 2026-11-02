# CanopyDeck 开发准则与 Agent 协作规范 (AGENTS.md)

本文件是 **CanopyDeck** 项目的全局架构与开发指引，面向所有参与本仓库特性开发、插件扩展、重构优化、故障排查与日常维护的 AI 编程智能体（Agents）及人类开发者。任何代码修改均须严格遵守本规范。

**先读 [方针](#方针)。** 后面各章是它的约束，不是另一套产品定义。目标契约与迁移顺序的唯一出处是 `docs/PluginSystemDesign.md`。本文件只写不变量，不复述契约字段。

**目录树描述的是现行代码。** 外壳可关、工具独立进程、平台三份目录和外部工具安装都已经落地。不要把内容树、启动器首页、优先级抢耳翼或进程内工具加回来。第 3 章只约束刘海外壳。

***

## 目录

1. [方针](#方针)
2. [事实唯一归属（Single Home per Fact）](#0-事实唯一归属single-home-per-fact)
3. [系统架构全景与模块职责](#1-系统架构全景与模块职责)
4. [核心工程哲学与架构不变量](#2-核心工程哲学与架构不变量)
5. [视口体系与流体交互准则](#3-视口体系与流体交互准则)
6. [研发自测与发布闭环工作流](#4-研发自测与发布闭环工作流)
7. [编码规范与协作纪律](#5-编码规范与协作纪律)

***

## 方针

产品是 macOS 工具台。核心只留三份目录：视觉能力、服务钩子、视窗职责。目录里有哪些项、外部工具怎样安装，见 `docs/PluginSystemDesign.md`，这里不复述。

刘海、甲板、设置窗口是视窗。三者由本仓库编写，留在应用进程里，从核心隔出去。它们不是外部仓库装进来的插件。三者实现同一份视觉目录。刘海另有几何、弹簧、命中和悬停，规则在第 3 章。甲板另有状态项和自己的窗口。设置窗口负责偏好字段和权限行。核心源码不出现刘海、甲板、耳翼、唤出区。

工具是独立进程，从核心隔出去。它填视觉目录里的数据，按名字调用服务钩子，不认识当前是哪一个视窗。自由布局用网页。插件不把原生界面交进应用进程，不自己弹权限。

热键和权限是平台上的服务钩子，插件替换不了。插件可以另登记一个服务名，供别的插件按名字依赖。屏幕几何属于刘海视窗，不是服务。

改任何代码之前先用这一句验收：关掉刘海之后，已经登记的工具还在，甲板还能用，进程也还在。做不到，就是把刘海又做成了产品本身。刘海和甲板可以同时开，也可以全关。全关时命令仍可被本地 MCP 调用。

内核只装卸、维护登记表、转发事件、保存配置，不创建窗口。装卸器本身不是插件。内核只通知「登记表变了」。画不画、画在哪，每个视窗自己决定。

| 放进核心 | 放进视窗 | 放进工具 |
| :-- | :-- | :-- |
| 三份目录、装卸、依赖、卸载时撤回登记 | 自己的窗口、命中、动画、本视窗的交互 | 填目录的数据、调用服务钩子 |
| 配置仓储、事件转发 | 刘海：几何、弹簧、命中、悬停 | 采样、打开外部应用 |
| 热键与权限的实现 | 甲板：状态项、窗口 | |
| | 设置：偏好字段、权限行 | |

几何与视口的类型可以留在 `Core`，但只由刘海视窗启动和停止。第 3 章只约束刘海，不能拿去规定核心或甲板。

产品方向图里有过、后来明确拿掉的规划，不要当未完成项做回去：第三块「命令面板」外壳；把剪贴板变化做成服务（剪贴板是工具）；菜单栏图标接收拖放；插件把 SwiftUI 视图交进应用进程；把刘海、甲板或设置窗口做成可下载插件。插件交数据，视窗画。

***

## 0. 事实唯一归属（Single Home per Fact）

**硬规则**：每一类事实在本仓库**有且只有一个权威「家」**；其余文档**只能引用，不得复制**——不得复述别处的定义，不得内联别处的数值。

违反此规则即制造「**文档幻觉**」：同一事实存在多个可能被读到的地方，AI 编程智能体便会随机采纳其中一个，产出与代码不符的方案与代码。

| #  | 事实类型                  | 唯一权威「家」                         | 其余文档的义务              |
| :- | :-------------------- | :------------------------------ | :------------------- |
| 1  | 架构不变量、模块分层与职责、编码与协作纪律 | 本文件（`AGENTS.md`）                | 唯一权威，其他文档不得重述        |
| 2  | 面向用户的安装与现行行为说明        | `README.md`                     | 不得陈述架构不变量，不得内联数值     |
| 3  | **一切数值常量与阈值**         | **代码中的具名常量声明**                  | 文档**只准引用常量名，禁止内联数值** |
| 4  | 目标插件契约、外壳协议、迁移顺序      | `docs/PluginSystemDesign.md`    | 不得复述步骤与契约字段          |

**推论（须自觉遵守）**：

- 需要引用数值时写常量名（如 `FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH`、`NotchGeometry.topEdgeHotZoneThreshold(hasPhysicalNotch:externalHotZoneDepth:)`、`FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL`），**禁止写出数值本身**；代码若尚无具名常量，先抽常量再引名。

- 若某事实无处安放、或与既有文档冲突，**先向用户澄清再落笔**，不要新增第二处出处。

- 目标不变量以本文件为准。目标契约与迁移顺序以 `docs/PluginSystemDesign.md` 为准，本文件不复述。
- 现行行为以代码为准。不要为了对齐旧文档去补启动器、内容树或进程内工具。
- 用户已改规则：旧版「文档与代码不一致就改代码去迁就旧契约」作废。迁移按设计文档的顺序改代码。设计文档不得再写「文档优先于代码」，也不得把已替换掉的旧契约摘要留在正文里。

***

## 1. 系统架构全景与模块职责

CanopyDeck 是 macOS 工具台。工具登记进内核；刘海、菜单栏是可装卸的外壳。工程分为主应用入口（`CanopyDeck`）、核心框架（`CanopyDeckKit`）、工具帧（`CanopyToolWire`）与测试套件（`CanopyDeckTests`）。

### 1.1 技术栈基准表

| 维度        | 规范与具体选型                                           | 场景约束与设计哲学                                                                                                         |
| :-------- | :------------------------------------------------ | :---------------------------------------------------------------------------------------------------------------- |
| **语言与并发** | Swift 6.4 + async/await + Actor + @Observable     | 全面采用原生 `@Observable` 宏实现属性访问级依赖追踪。高频事件判定（50Hz 光标/120Hz 视口形变）保持主线程无锁同步直接读取，杜绝 Actor 异步等待引入帧撕裂。Combine 严格限制于系统通知桥接。 |
| **UI 体系** | SwiftUI 内容 + AppKit NSPanel 异形浮层                  | 通过 `IslandHostingView` 桥接，实现稳固吸顶视口（StableViewport）与像素级透明 Hit-Test 穿透。                                             |
| **架构设计**  | 轻量 MVVM + 依赖注入 + 按屏隔离 StateMachine                | 纯原生轻量单向流，拒绝引入重型 TCA 框架，避免高频事件下单向状态拷贝导致掉帧与内存激增。                                                                    |
| **依赖管理**  | SPM 单 Package + 内部清晰目录分层                          | 零第三方重型依赖库（Zero External Dependencies），保持极速编译、高可维护性与最小供应链攻击面。                                                      |
| **数据持久化** | 强类型 Codable JSON / UserDefaults (`SettingsStore`) | 统一收敛为单入口强类型仓储，严禁在视图层散落 `@AppStorage`；拒绝 SwiftData/Core Data 避免拉起 SQLite 引擎引发常驻内存膨胀。                               |
| **网络请求**  | 原生 URLSession + async/await                       | 纯标准库实现轻量网络通讯，严禁引入 Alamofire 等冗余第三方网络包。                                                                            |
| **扩展系统**  | 核心三份目录 + 本仓库视窗 + 独立进程工具（契约见 `docs/PluginSystemDesign.md`） | 工具逻辑一律独立进程，崩溃不带走应用。应用进程只跑内核与视窗。120Hz 绘制留在刘海视窗内。内核源码不得出现刘海、甲板、耳翼、唤出区。 |
| **权限管理**  | Accessibility、ScreenCapture、Finder 自动化三探针        | 统一由 `PermissionManager` 集中检测与引导。辅助功能与访达自动化为当前消费项；屏幕录制仍只是探针。未授权时显式降级并在日志暴露，杜绝隐性失效。插件不自行弹 TCC。 |
| **测试与质量** | Swift Testing + XCTest                            | 基于 Apple 官方全新 Swift Testing 框架，全量覆盖几何测绘、状态机、持久化仓储、权限探针与工具帧。                                                    |

### 1.2 现行目录

内核目录不得新增刘海、耳翼、唤出区、岛面板类型。几何与视口留在刘海外壳使用的 `Core` 里。

```
CanopyDeck/
├── Sources/CanopyDeck/               # 主应用入口
│   ├── CanopyDeckApp.swift           # 应用生命周期代理、托盘常驻与权限启动引导
│   ├── AppMainMenu.swift             # 顶部左侧菜单，以及设置窗口打开时的激活策略
│   ├── AppVersion.swift              # 版本号读取（营销版本、构建号与非发布修订均来自打包脚本注入的 Info.plist）
│   ├── LoginItemManager.swift        # 基于 SMAppService 的登录自启动管理
│   ├── Shells/                       # 菜单栏外壳
│   ├── Settings/                     # 菜单栏外壳的设置窗口
│   │   ├── SettingsWindowView.swift  # 左侧栏。刘海与工具分开，页面用 FluidTheme 卡片
│   │   ├── SettingsChrome.swift      # 设置页的卡片、行、键帽
│   │   ├── NotchPreferenceCatalog.swift # 刘海偏好行，只由设置窗口画
│   │   ├── SettingsBindings.swift    # 偏好字段的泛型双向绑定工厂
│   │   ├── ShortcutCaptureControl.swift # 快捷键录制
│   │   └── ExternalToolInstallSection.swift # 插件页「发现」。按行安装公开仓库，地址安装在这一段最后
│   ├── Update/                       # 版本检查、换包与映像安装
│   └── Onboarding/                   # 首次权限引导
├── Sources/CanopyDeckKit/            # 核心领域框架
│   ├── Core/
│   │   ├── Viewport/                 # 常驻吸顶视口、穿透 Hit-Test 与多屏调度 (IslandPanel, IslandWindowCoordinator, IslandHostingView)
│   │   ├── Theme/                    # 纯黑实体底座形变、流体弹簧曲线、平台 Logo 与视觉度量 (IslandBaseShape, FluidSpring, CanopyLogoView)
│   │   ├── Geometry/                 # 屏幕拓扑、刘海硬件几何测量与热区感知 (ScreenManager, NotchGeometry)
│   │   ├── Interaction/              # 悬停意图唯一感知源、全局快捷键、插槽填充者标识与有限状态机 (InteractionMonitor, GlobalHotKeyManager, IslandStateMachine, IslandSurfaceID)
│   │   ├── Layout/                   # 灵动岛布局、视口 Frame 与屏幕坐标系交互矩形的唯一事实源，渲染 / Hit-Test / 悬停感知共同消费 (IslandLayoutEngine, IslandSpatialLayout)
│   │   ├── Permissions/              # 系统权限检测与授权引导 (PermissionManager, PermissionType)
│   │   └── Persistence/              # 用户偏好单一真实来源、持久化与取值边界 (SettingsStore, UserSettings, SettingsLimits)
│   ├── Host/                         # 刘海外壳的槽位视图，以及与甲板共用的实况页 (DeckContentView, ChipStrip, DeckPageView, IslandHostView, PluginLiveSurface, PluginToastSurface, ShellUpdateCenter)
│   ├── Kernel/                       # 装卸、登记、外部工具进程、本地套接字
│   ├── Services/                     # 访达路径与热键服务插件
│   └── Shells/                       # 刘海外壳
├── Sources/CanopyToolWire/           # 工具进程与宿主之间的长度前缀帧
├── Sources/Tools/                    # SysPulse、OpenInTerminal、剪贴板、暂存架、CanopyMCP，各自独立进程
└── Tests/CanopyDeckTests/            # Swift Testing 自动化单元测试套件
    ├── NotchGeometryTests.swift      # 物理刘海居中计算、外接屏 0 宽隐退、热区跨度参数化与几何相等性测试
    ├── IslandStateMachineTests.swift # 紧凑态初始值、手动切换、插槽填充者流转复位与防抖撤销测试
    ├── IslandLayoutEngineTests.swift # 空间拓扑、冷启动隐匿态、紧凑/展开布局、平直屏隐藏归零、视口 Frame 与屏幕坐标系交互矩形合成测试
    ├── IslandSurfaceResolverTests.swift # 插槽填充者登记解析、未登记 Fail-Fast 与动态注销测试
    ├── GlobalHotKeyManagerTests.swift# 全局热键注册、按键事件匹配与冲突检测测试
    ├── SettingsStoreTests.swift      # 偏好默认值、持久化更新重载、schema 演进兼容解码与 Keychain 敏感凭据存取测试
    ├── PermissionManagerTests.swift  # 权限类型枚举、深层路由 URL 与状态判定测试
    └── ToolWireTests.swift           # 工具帧往返
```

### 1.3 刘海外壳内部的数据流

下面这条链只属于刘海外壳。它不是内核的数据流。内核的登记方向见 `docs/PluginSystemDesign.md`。岛体内部仍禁止逆向依赖：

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
     IslandHostView / PluginLiveSurface (SwiftUI GPU 驱动 120Hz 流体形变与插件渲染)
```

***

## 2. 核心工程哲学与架构不变量

任何改动不得破坏以下核心工程基石：

### 2.1 单一真实来源与多屏物理隔离 (Single Source of Truth)

- 每一台显示器（`displayID`）拥有完全独立的数据空间、几何配置、视口面板与交互状态机；

- **屏幕数量不设上限，一律按** **`displayID`** **注册与取用**：视口与状态机分别注册于 `IslandWindowCoordinator.panelsByDisplay` / `machinesByDisplay`，严禁出现写死屏数的结构（如主屏/副屏成对字段）；

- **坚决禁止任何跨屏状态借用或全局兜底**：状态机与面板未命中一律 Fail-Fast 返回 nil，绝不回退到其他屏幕；

- **严格遵循生命周期安全，杜绝构造递归重入**：单例类的 `init()` 内部严禁向外部广播同步全局通知（例如 `ScreenManager.init` 严禁调用触发广播的 `refreshAllScreens`），跨模块订阅必须使用 `.receive(on: RunLoop.main)` 切断重入栈，杜绝 `libdispatch` 递归锁死。

### 2.2 硬件级透明事件物理穿透 (Zero-Occlusion Passthrough)

- **稳固常驻吸顶视口（StableViewport）**：灵动岛窗口采用稳定常驻吸顶视口，高度与宽度预留充裕空间（常量见 `FluidTheme.Dimension.MAX_VIEWPORT_WIDTH` 与 `FluidTheme.Dimension.VIEWPORT_HEIGHT`），展开与收起绝不频繁创建、销毁或拉伸 `NSPanel` 原生窗口 Frame，杜绝黑边撕裂与跳动；

- **高精度像素级 Hit-Test 物理穿透**：通过 `IslandHostingView.hitTest` 严格限制鼠标认领范围。仅在当前灵动岛胶囊有效像素区（`currentIslandBounds`）内响应鼠标，其余透明区域 100% 物理直通底层应用（确保底层 Chrome 标签栏、书签栏及全屏操作毫无阻滞）；

- **无物理刘海的屏幕不建岛**：`IslandWindowCoordinator` 只为 `hasPhysicalNotch` 的屏幕建立面板。平直屏没有岛面板，鼠标全部落到下面的窗口。实况由菜单栏甲板呈现。

### 2.3 纯原生流体弹簧形变与官方公开 API

- **100% 官方公开 API**：杜绝使用私有 CGS / SkyLight 黑魔法，保持系统大版本升级的高鲁棒性；

- **流体弹簧阻尼曲线**：主面板尺寸拉伸与形变恒定采用 Apple 级物理弹簧（常量见 `FluidTheme.Animation.FLUID_SPRING`），过渡自然丝滑；

- **中心黑盖硬件、外沿跟外观**：采用 `IslandBaseShape` 贝塞尔弧度绘制喇叭口耳翼（半径常量见 `FluidTheme.CornerRadius.TOP_EAR`）。收拢与物理刘海等宽时纯 `HARDWARE_VOID` 隐匿；**紧凑伸出**在黑底上叠 `capsuleFillGradient`（黑带起止取自 `hardwareNotchBounds`，可非居中）；**展开**主槽与顶带耳翼填 `BACKGROUND`，黑只覆盖硬件宽度。刘海两个下角用圆弧接进岛体，半径 `EXPANDED_NOTCH_JOIN_RADIUS`。圆弧内侧按 `EXPANDED_NOTCH_JOIN_SOLID_STOP` 保持纯黑，外侧过渡到外观色。菜单栏高度上、刘海左右仍是外观色。胶囊宽由流体弹簧插值，终态 `hardwareNotchBounds.minX` 不能拿去去除以实时帧宽；展开黑区按当前帧宽重新居中，宽度仍是硬件宽度。禁止从胶囊外缘一直涂到刘海，禁止黑带向下贯穿主槽，也禁止方角硬切。禁止半透明玻璃。紧凑态禁止假定黑带居中。描边形状采用平直顶边开口（`NotchBorderShape`），收拢隐匿态不描边。

### 2.4 Fail-Fast 快速失败原则

- 遇到数据异常应遵循 Fail-Fast（快速失败）原则并在源头阻断；

- **严禁擅自兜底**：禁止自行添加猜测性兜底（如多层 `?? fallback` 级联）、容错补丁或对废弃旧逻辑的兼容层；严禁用私自容错掩盖底层架构缺陷与事实。

### 2.5 语言并发与属性级追踪不变量

- **全面采用 Swift 6 原生 Observation**：核心模型（`ScreenManager`, `IslandStateMachine`, `SettingsStore`）统一采用 `@Observable` 宏；

- **微秒级无锁同步直接读取**：高频交互与 120Hz 渲染时序中，状态与几何参数必须保持主线程无锁直接读取，严禁包装为 Actor 异步 `await` 造成跨 RunLoop 调度与帧撕裂（Frame Jitter）；

- **严格划定 Combine 边界**：Combine 仅允许作为系统级事件（如 `NotificationCenter` 的屏幕参数变动）的订阅桥接管道，业务状态流严禁退化回 `ObservableObject` / `@Published`。

### 2.6 单一出口配置持久化不变量

- **集中式配置仓储**：所有用户偏好读写强制通过 `SettingsStore` 强类型仓储（基于 Codable JSON / UserDefaults）集中管理；

- **严禁在视图层散落声明** **`@AppStorage`**：破坏单一真实来源的多处散落持久化一律禁止；

- **杜绝重型数据库引擎**：严格禁止在轻量配置场景盲目引入 SwiftData / Core Data，杜绝后台拉起 SQLite 引擎与 WAL 上下文造成的常驻内存膨胀与冷启动延迟，坚守轻量常驻基准。

### 2.7 权限前置感知与 Fail-Fast 不变量

- **前置依赖强校验**：全局光标与碰顶监听必须经由 `PermissionManager.checkAccessibility()` 校验。未授权时显式降级并在系统控制台/日志中明确输出警告，严禁假装正常注册监听造成隐性失效；

- **三探针**：辅助功能、屏幕录制、访达自动化。系统设置跳转必须使用标准 URL 路由（`x-apple.systempreferences:com.apple.preference.security?Privacy_*`）。访达自动化由宿主代问：命令路径上未决定才弹框，已经拒绝则只失败，不打开系统设置；设置页里点这一行，拒绝过则打开自动化隐私页。启动时不弹这个框。插件不得自己向访达发 Apple Event，也不得自己弹 TCC；

- **权限说明严禁预支**：`PermissionType.explanation` 必须严格如实描述当前版本的实际用途，严禁为尚未落地的能力编造说辞（例如声称「无感截取菜单栏状态项并 GPU 渲染」而仓库内并无任何屏幕捕获调用）；

- **设置面板只呈现实际消费的权限**：面板权限列表一律取自 `PermissionType.presentedInSettings`（即 `isConsumedByCurrentBuild` 为真者）。无消费点的权限**不得展示、更不得索取授权**——为一个用不到的能力弹系统授权框属欺骗性引导。新增屏幕捕获类能力时须同步翻转该标记，权限行随之自动露出。

### 2.8 内核、外壳与工具（目标不变量）

产品分层与验收句见「方针」。契约字段与迁移顺序见 `docs/PluginSystemDesign.md`。本节不复述那两处，只写改代码时不得破坏的规则。

- **内核没有界面**：内核只装卸插件、维护登记表、转发事件、保存配置。装卸器本身不是插件。内核源码不得出现刘海、甲板、耳翼、唤出区、岛面板类型名；

- **视窗留在本仓库**：刘海、甲板、设置窗口从核心隔开，留在应用进程里，不走外部工具的安装。可以同时开，也可以全关。关掉刘海后，岛从屏幕消失，已登记的状态和命令仍由甲板呈现，应用进程仍在。要打开界面的快捷键一次只展开一面：有物理刘海且刘海开着时展开岛，否则只打开甲板。直接执行的指令快捷键不打开这两面；

- **工具不认识视窗**：工具只填视觉目录、按名字调用服务钩子。它不知道自己被画在岛上还是甲板里；

- **热键和权限留在平台**：二者是服务钩子，插件不能替换，也不能自己弹权限。插件可以另登记服务名供依赖。钩子名单见 `docs/PluginSystemDesign.md`。卸掉一个被依赖的服务时，依赖它的插件一并卸下，登记由内核撤回。现行代码里的热键服务插件在搬迁前可以留着，新代码不要再把热键或权限做成可替换插件；

- **谁画界面**：视窗画。插件交数据：一行状态、条目列表、图片、拖放的文件。需要自由布局时，插件在自己的进程里提供网页，视窗放进网页视图。插件不把 SwiftUI 视图交进应用进程；

- **进程边界**：工具逻辑一律独立进程，自己写的 Swift 工具也一样。插件崩溃只停该插件，内核与视窗继续跑。应用进程只跑内核、视窗，以及视窗用来绘制的代码；

- **不要加回旧模型**：内容树、展开第一页的命令搜索、用优先级抢耳翼、用 `isEngaged` 决定看见哪一页、把工具逻辑编进应用进程。新能力按 `docs/PluginSystemDesign.md` 来做。

### 2.8a 现行岛体在迁移完成前仍须遵守的能耗约束

刘海外壳负责岛的生命周期。改岛体代码时仍遵守：收起后挂起为展开准备的高频计时器；宿主空闲态保持 0 CPU。这不是内核规则。

### 2.9 依赖与网络边界不变量

- **零外部重型依赖（Zero External Dependencies）**：整个框架与应用坚持 100% 纯原生 Apple 官方 SDK 构建，禁止引入第三方外部库；

- **原生网络请求**：若未来涉及更新检测或数据拉取，统一使用原生 `URLSession` + `async/await`，严禁引入 Alamofire 等重型网络包。

### 2.10 外壳可卸载（原「单一视口闭环」作废）

用户已取消「所有界面必须长在灵动岛里」。

- **窗口属于外壳插件**：内核与工具插件不创建 `NSWindow` / `NSPanel` / SwiftUI `Settings` / `WindowGroup`。刘海外壳拥有岛面板，且只建在物理刘海屏上。菜单栏外壳拥有状态项、甲板和自己的设置窗口。除此以外不另开插件窗口；

- **两套设置读写同一份仓储**：菜单栏外壳的「设置…」打开自己的窗口。偏好页是登录启动、隐藏 Dock 和语言。视图页是刘海、设置与甲板外观、菜单栏、召唤、悬停、收起和耳翼。耳翼总开关不单独成行，任一侧打开时写入 `UserSettings.showWingContent`。插件页分「已安装」和「发现」。已安装列出工具，启用开关、字段、打开快捷键和命令快捷键都在该工具下面，更新和卸载在该工具自己的行上。发现列出带标签的公开仓库，安装在每一行上，按地址安装在这一段最后。助手页是 MCP 里每条命令能否被本机助手调用。系统页是权限、热键和访达、版本和恢复默认。刘海偏好的行只有一份定义（`NotchPreferenceCatalog`）。刘海、设置窗口与甲板外观由 `UserSettings.appAppearance` 决定（默认跟随系统）；岛底座黑与外观的衔接见 2.12。菜单栏甲板是带尖角的气泡，尖角对准状态项。工作台浮层用系统材质 / `workbenchBackdrop`，令牌用 `FluidTheme.Ink` / `FluidTheme.Surface`，只锁各窗口 `appearance`、不改 `NSApp.appearance`。岛上不放设置页。岛展开主槽和菜单栏甲板是同一块实况（`DeckPageView`）。底栏和状态项右键菜单的操作只有一份定义（`ShellChromeCatalog`）：设置和退出；有更新时这两处再加一项更新，设置侧栏底部用同一项。指标和甲板关掉时，右键菜单多一项「启用指标和甲板」。关掉刘海只在设置窗口的视图页。隐藏 Dock 图标由 `UserSettings.DEFAULT_HIDE_DOCK_ICON` 派生默认值；设置窗口打开期间暂时显示 Dock 和顶部左侧菜单，窗口关掉后按该偏好恢复；

- **岛内插槽规则只约束刘海外壳**：见 2.13 与第 3 章。它们不是内核规则，也不是菜单栏外壳的规则。

### 2.11 冷启动流体唤醒与空间拓扑（归刘海外壳）

与 2.12、2.13、第 3 章一样，这些规则只约束刘海外壳。类型仍在 `Core`，由刘海外壳启动和停止。内核源码不得引用它们。

- **冷启动首帧硬件死区隐匿**：视口建立首帧，胶囊宽度必须严格钳制为物理刘海硬件宽度（`physicalNotchRect.width`），耳翼完全收拢于不可见硬件死区内，严禁首帧直接跳变为终态宽度导致视觉跳闪——该收敛目标与「紧凑态耳翼收拢」严格同值（见 3.1）；

- **流体弹簧展翅唤醒**：在微延迟（常量见 `FluidTheme.Timing.WAKEUP_ANIMATION_DELAY`）后由流体弹簧（常量见 `FluidTheme.Animation.FLUID_SPRING`）过渡到布局引擎给出的紧凑宽度。实况通道不报告紧凑内容时，这个宽度与物理刘海等宽，不往菜单栏伸出；

- **非对称三区拓扑唯一事实**：胶囊内部所有交互与内容必须严格由 `IslandSpatialLayout` 空间拓扑网格驱动，禁止任何内容与物理刘海硬件死区（`hardwareNotchBounds`）产生重叠；展开态必须 100% 榨干利用刘海左右两翼空间（`leadingWingBounds` 与 `trailingWingBounds`），主视口安全下沉坐落于 `subNotchContentBounds`。

### 2.12 岛体窗口外观与中心黑带（归刘海外壳）

- **窗口外观跟 `appAppearance`**：`IslandPanel` 建立与偏好变更时，将面板 `appearance` 设为 `AppAppearancePreference.windowAppearance`（跟随系统时为 nil）。外沿 `BACKGROUND` 与墨色令牌同源自适应；中心黑带恒用 `HARDWARE_VOID`；

- **只锁面板，不锁 App**：严禁改写 `NSApp.appearance`——菜单栏状态项菜单等系统级 UI 仍须随系统外观走；

- **底座必须不透明且中心盖硬件**：收拢隐匿用 `HARDWARE_VOID`；紧凑伸出叠 `capsuleFillGradient`（起止由 `capsuleVoidBandStops` 从 `hardwareNotchBounds` 推导）；展开主槽与顶带耳翼用 `BACKGROUND`，黑覆盖硬件宽度，下角圆弧半径是 `EXPANDED_NOTCH_JOIN_RADIUS`，内侧按 `EXPANDED_NOTCH_JOIN_SOLID_STOP` 保持纯黑，外侧过渡到外观色；弹簧插值帧宽时按当前帧重新居中。禁止半透明玻璃；禁止把紧凑水平黑带拉通展开主槽；紧凑态禁止把黑带对称夹在胶囊中心。

- **错配一律在窗口层根治**：若出现前景色与底座同色的显示异常，修正点恒为该面板的 `appearance` 与底座令牌是否同源，严禁退化成逐个控件手工刷前景色的补丁（同 2.4 精神）。

### 2.13 刘海外壳的插槽规则（Generic Slot Support Layer）

本节只约束刘海外壳。菜单栏甲板不实现三槽。

- **三槽位是稳定支持层**：左右两侧耳翼槽（`leadingWingBounds` / `trailingWingBounds`）与刘海下方主槽位（`subNotchContentBounds`）构成灵动岛唯一的通用支持层；槽位几何、展开画幅解析与屏幕坐标系交互矩形一律由 `IslandLayoutEngine` 唯一定义，渲染层、Hit-Test 层与悬停感知层共同消费；

- **一切界面都是消费者**：插件实况以及以后的界面，一律实现 `IslandSurface` 契约接入槽位；插件实况经宿主内建的 `PluginLiveSurface`，展开主槽是 `DeckPageView`，与菜单栏甲板同一块；

- **呈现层严禁出现面板身份分支**：`IslandHostView` / `IslandHostingView` / `IslandWindowCoordinator` 以及状态机内部，严禁出现任何具体面板的标识字面量或「若处于某面板则……」的分支。面板标识常量必须由该面板自身所在模块声明（如轻提示标识声明在轻提示所在文件）。新增面板只需「实现契约 + 登记」两步，**不得改动任何一行呈现代码**；

- **宿主 chrome 由契约驱动自动注入**：面板切换按钮由宿主依据已登记的 `IslandSwitchableSurface` 统一注入右侧耳翼，按钮的数量与图标完全由登记结果决定，严禁在呈现层硬编码任何具体入口；

- **视觉度量不跨层命名**：岛内面板通用视觉度量统一收敛于 `FluidTheme.Panel`，宿主耳翼面孔与切换 chrome 度量收敛于 `FluidTheme.Chrome`；支持层视图严禁引用任何具体面板专用的度量命名空间；

- **面板身份解析 Fail-Fast**：`IslandSurfaceResolver.surface(for:)` 未命中一律返回 nil，绝不回退到其他面板（同 2.4 精神）。

***

## 3. 视口体系与流体交互准则

本章只约束刘海外壳。内核、菜单栏外壳、工具插件不得引用本章的类型与判定。禁止把本章抄进内核。岛只存在于物理刘海屏。

### 3.1 多显示器物理适配

- **内建物理刘海屏 (`hasPhysicalNotch == true`)**：

  - 状态栏高度以系统安全区（`safeAreaTop`）实测为准；无安全区数据时兜底 `FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT`；

  - 顶部保留硬件级平滑耳翼（半径常量见 `FluidTheme.CornerRadius.TOP_EAR`，上限常量见 `FluidTheme.CornerRadius.TOP_EAR_MAX`）；

  - 紧凑态有效宽度唯一由 `IslandLayoutEngine.layout` 定夺，**左右耳翼各自独立伸缩**：没有提示时每侧跨度 0 或 `FluidTheme.Dimension.EAR_WING_SPAN`，胶囊宽度 = 物理刘海宽 + 左跨度 + 右跨度；两侧全收拢时与物理刘海全等宽，底座填 `ColorPalette.HARDWARE_VOID`（屏上不可见）。该侧收拢判定 = 未完成冷启动唤醒（整体收拢）**或**该侧展示判定为假——展示判定唯一出处为 `IslandSurface.compactWingVisibility(settings:)`（= 总开关 `UserSettings.showWingContent` && 该侧子开关 `showLeadingWingContent` / `showTrailingWingContent` && 该侧存在紧凑内容）。耳翼是紧凑态插件内容的**唯一**落点，无内容可承载的一侧耳翼没有任何存在理由。冷启动隐匿与无内容收拢收敛到同一几何目标，判定唯一定夺于布局引擎入参，**严禁在渲染层或交互层另立同义判定**；

  - **紧凑提示只加长右耳翼，宽度按内容收**：有提示且岛仍是紧凑态时，左耳翼保持指标跨度（0 或 `FluidTheme.Dimension.EAR_WING_SPAN`），物理刘海仍锚在原位。图标、名称和正文先量宽，换行收成一行。整条提示只画在右耳翼，靠可见外沿排成一行，跨度按这行内容收到上限，高度仍是状态栏高度。放不下就在这一行里缩小。主槽位不承接提示。宽度上限是 `FluidTheme.Dimension.TOAST_EXPANDED_WIDTH`，并且扣掉 `FluidTheme.Dimension.WING_CONTENT_PADDING` 后仍落在视口里。没有刘海时屏幕底部那一行用同一套量宽。岛已经展开就不为提示再改胶囊；

  - **实况通道的紧凑内容**：左耳翼和菜单栏图标画 `leadingStatus()` 的短指标。右耳翼只画会提醒且未标成只提醒的状态（`notice`、`warning`、`critical`），已经出现在左边的那一条不重复；排序按 `StatusLevel.alertRank`，数量上限 `FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT`，放不下的截断。`quiet` 不占右耳翼。短指标是登记里的 `indicator`，标题 `text` 不进紧凑态。没有内容的一侧不伸出。状态在登记表里的位置按插件安装顺序保持，更新不改变位置；同一提醒级别内也保持这个顺序。未指定 `UserSettings.leadingStatusID` 时取登记表里第一条可作指标的状态。只提醒的状态不进左耳翼、菜单栏图标、右耳翼和紧凑指标。内容变化怎么提示见 3.2 I1。启动时已经存在的内容不弹。设置页耳翼开关只在本屏 `NotchGeometry.hasPhysicalNotch` 为真时可改；

  - **耳翼收拢必须贯通三处同源消费方**：渲染层（`IslandHostView`）、Hit-Test 层（`IslandHostingView.currentIslandBounds`）与悬停感知层（`InteractionMonitor.isCursorInsideIsland`）必须以同一复合判定（`IslandSurface.compactWingVisibility(settings:)`，单一出处）调用同一布局引擎。任一处漏传，都会让某个消费方仍按耳翼延伸态计算，表现为「看不见的耳翼照样能唤起」或反之；因此 `showsLeadingWingContent` / `showsTrailingWingContent` 是**必填入参、不设默认值**，由编译器强制每个调用点显式表态。紧凑提示的撑开只进入渲染和命中：悬停仍按未撑开的紧凑胶囊，避免提示把菜单栏整段变成唤出区。点在撑开后的胶囊上不能穿透；

  - **耳翼内容的呈现判定只有一处**：`PluginLiveSurface` 的紧凑态耳翼视图**不得**再读一次 `showWingContent` 或左右子开关。收拢时耳翼槽位宽度归零、槽位根本不构建，内容自然不出现；适配器里再加一道同义 guard 即构成同一事实的第二处出处（违反第 0 章）。内容存在性判定（`hasCompactLeadingContent` / `hasCompactTrailingContent`）与展示判定（`compactWingVisibility(settings:)`）职责分离：前者只回答「有没有内容」，后者才消费偏好开关；

  - **耳翼收拢态不构成唤出通路缺口**：收拢时胶囊与物理刘海完全重合（屏上不可见），此刻唯一唤出通路是顶边唤出区（整条顶边、浅阈值）。这**不违反** 3.2 I1。刘海屏的可见目标就是**物理刘海本身**。

  - 耳翼跨度须按「最宽单侧紧凑内容 + 两侧统一留白 + 少量余量」取值，严禁显著宽于内容而在胶囊两端留下大片空黑；

  - **耳翼内容降级策略**：紧凑态与展开态耳翼内容一律由宿主施加容器级单行等比缩放降级（`.lineLimit(1)` + `.minimumScaleFactor(...)`，下限常量见 `FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE` 与 `FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE`），**杜绝尾部硬截断**；插件名称等可变长文本严禁依赖固定槽位宽度恰好容纳；

  - 展开态下物理刘海两翼空间（统一留白常量见 `FluidTheme.Dimension.WING_CONTENT_PADDING`）对称分配为左翼导航/徽标槽与右翼操作/指示槽，主视口以呼吸间距（常量见 `FluidTheme.Dimension.NOTCH_CONTENT_SPACING`）安全下沉避让；

  - **耳翼留白一致的是「槽位」两侧，不是内容两侧**：槽位到岛体可见外边缘与到物理刘海边缘的两段留白必须**等宽**（各 `WING_CONTENT_PADDING`），且在紧凑/展开两态下**同值恒定**，视觉才统一。度量基准是**可见体边缘**——底座轮廓的主竖边位于 `minX + topEarRadius` / `maxX − topEarRadius`，标称胶囊框与可见轮廓之间恒差一个喇叭弧半径。因此布局必须先经 `FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch:)` 退让再留白，否则留白会被喇叭弧整段吃掉。喇叭弧半径与耳翼留白各只有一处出处，**严禁在布局、形状、描边、裁剪任一处自行书写** **`hasPhysicalNotch ? TOP_EAR : 0`** **或另立同义常量**，否则判定会各自漂移；

  - **内容在槽内撑满并贴可见外沿，严禁居中**：耳翼空间宝贵，内容须占满槽位、把留白集中到靠刘海一侧；居中会在内容两侧各摊一大块空白，属于浪费空间。槽位几何由 `IslandLayoutEngine` 定夺，槽内排布由支持层（`PluginLiveSurface` / `IslandHostView`）统一施加；插件指示器与耳翼声明只准返回固有尺寸内容，**严禁**在插件内声明槽内对齐或撑满宽度——内层一旦撑满就会吃掉整个槽位，外层排布随即失效。**注意区分两层契约**：需要一致的是槽位的两段留白，而不是内容到两侧的距离（后者随内容宽度变化，强求相等只会逼出居中浪费）。

- **无物理刘海的屏幕 (`hasPhysicalNotch == false`)**：不建岛面板，不响应顶边唤出。实况只在菜单栏甲板里。几何函数里留下的平直屏分支只供既有测绘测试，外壳不得据此创建面板。`enableExternalHotZone`、`externalHotZoneSpan`、`externalHotZoneDepth` 已在 `UserSettings.DeprecatedCodingKeys` 登记为废弃并忽略。

### 3.2 交互防抖、时序与唤出/收起通路不变量

**术语**：本文档统一称屏幕顶部的判定区域为「唤出区」；代码中该区域仍以 `HotZone` 命名（`NotchGeometry.isPointInTopHotZone` / `NotchGeometry.topEdgeHotZoneThreshold`），二者同指一物。

- **I1 唤出通路不得被单个开关取消**：

  - 「悬停唤出」**不是可关闭的总开关**。原「碰顶自动展开」（`UserSettings.enableHoverToExpand`）已随本次交互模型改造删除，并在解码处登记为「已废弃并忽略」（登记处：`UserSettings.DeprecatedCodingKeys`）。刘海屏的默认行为是「悬停 + 点击」。平直屏不建岛，唤出改由菜单栏甲板承担；

  - 召唤快捷键只打开一面，不切换当前插件：刘海外壳开着且当前有物理刘海屏时展开岛，否则打开菜单栏甲板。插件的打开快捷键，以及要看页面的指令快捷键，把该插件展开到这一面，不先执行动作。直接执行的指令快捷键只跑该指令，不打开这两面。结果和内容变化走同一条提示：刘海紧凑且甲板没开时，现有胶囊向右加长再缩回，不另开一块窗口；岛已经展开，或甲板开着，不再另画提示，胶囊不再为提示改一回；没有物理刘海，或刘海外壳关着且甲板没开时，菜单栏外壳在屏幕底部正中放一行，不挂在状态项下面。甲板开着只用页面。两面外壳都关着不画，命令结果仍返回给调用方。停留见 `FluidTheme.Timing.TOAST_DISPLAY_DURATION`。提示始终是一行，宽度按内容收到上限。同时留下的条数上限是 `FluidTheme.Dimension.MESSAGE_MAX_COUNT`。点状态项明确要甲板，并收起已经展开的岛。悬停或点击岛明确要岛，并关掉甲板。两面不同时展开；

  - 任何设置组合下，至少保留一条可发现的通路。有刘海时是岛，没有刘海时是状态项甲板。

- **I2 点击与悬停对称成通路**：点击紧凑胶囊 = 立即展开；点击展开态岛体的**非控件区** = 收起；点击岛外（`UserSettings.enableClickOutsideToCollapse`）= 收起。面板内控件自身的点击先于收起手势被其消费，故只有空白区会走到收起分支。控件必须把命中区铺满自己的布局范围；只认字形的按钮会把行内空白漏给收起手势。**收起必须与展开对称，不允许只能进不能出。**

- **I3 显式收起后抑制悬停再展开**：任何显式收起（点击空白区、点岛外、Esc、托盘切换）后置 `IslandStateMachine.isHoverSuppressed`。理由：用户显式收起时光标必然仍在交互区内，若无抑制，悬停规则会在数十毫秒后把面板重新展开，观感即「点了没反应 / 点不动」。抑制**只挡悬停展开、不挡「光标在场」这一事实**——抑制期间光标仍停在岛内时绝不收起；解除条件唯一，且只解除一个「在场周期」：光标离开交互区域一次（`handleMouseLeave`）。显式展开（`expandByTap`）必须能立即穿透抑制态。

  - **前提：离开判定是电平触发，不得改为边沿触发**。`InteractionMonitor` 对**每一条**落区外的移动采样都会调用 `handleMouseLeave`（而非只在 inside→outside 跳变时调用一次），因此抑制态必然被解除。这条前提是「点岛外」与「Esc」两条路径成立的必要条件：二者置抑制态时光标**已经在交互区外**，若离开改为边沿触发，将不存在任何 inside→outside 跳变，抑制态永久残留，表现为「显式收起后悬停唤起永久失效，必须先移出再移回」。改动进出判定逻辑时必须同步复核本项。

- **I4 三种驻留，各有出路**：

  - **驻留**：`showSurface`、`showSurfaceFromPlugin`、`toggle` 的展开分支置 `isPinned`。点击与悬停唤出不设驻留——若点击即驻留，则「点击展开后光标已移开」这条路径上没有任何采样点能清除它，面板会永久钉死。解除至少两条且互不依赖：①光标进入后离开（`handleMouseEnter` 解除驻留 → `handleMouseLeave` 收起）；②显式收起（点击岛外 / Esc / 托盘再次切换）。**严禁让某个设置项的取值单点决定驻留能否被解除。**

  - **悬停**：`expandByTap` 与悬停展开不设驻留，离开按离开宽限收起。

  - **定时**：`presentTransient` 置驻留，不触碰 `isHoverSuppressed`。到点时长见 `FluidTheme.Timing.TOAST_DISPLAY_DURATION`。到点时仅当仍是该面板、仍驻留、仍展开，才 `collapseNow`。`collapseNow` 不置抑制，也不标记显式收起。光标进入取消定时并解除驻留，之后按悬停离开收起。显式收起、下一次定时呈现，以及其他展开入口，都取消这次定时。

- **I5 跨屏离开必须补发**：`InteractionMonitor` 记录上一次光标所在屏，本次落屏与之不同（含落到任何屏幕之外）时，**先向原屏补发一次** **`handleMouseLeave`**，再处理当前屏。严禁只处理光标当前所在屏：那会让源屏收不到任何事件，岛体永久停在展开态。补发是幂等的，对紧凑态与驻留态均安全。这与「按屏独立」（2.1）并不冲突——缺的从来只是「离开某屏」这一事件的补发。

- **I6 悬停唯一所有者不变，但点击与键盘不属于悬停语义**：

  - 悬停的进入/离开判定仍**只由** **`InteractionMonitor`** **作出**（判定区域见下），视图层严禁再自行判定 hover；

  - 点击收起由命中测试后的视图手势与全局 `.leftMouseDown` / `.rightMouseDown` 监听承担，键盘 Esc 由全局 `.keyDown` 监听承担；二者的回调链只向状态机投递离散事件（`expandByTap` / `collapseExplicitly`），**严禁调用** **`cancelPendingCollapse`** **/** **`cancelPendingExpand`** **去干预悬停定时器**——两个判定源互相撤销对方的未决定时器，正是本节明文禁止的坑；

  - 点击与键盘**不得并入移动节流**：被 `FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL` 吞掉的点击直接表现为「点了没反应」；岛外点击收起的判定必须**早于**屏幕下半部熔断短路，否则屏幕下半部的点击无法收起，收起通路随即残缺。

  - **应用不在前台时的移动采样**：全局监视器收不到落在未激活面板上的移动。辅助功能已授权时，`InteractionMonitor` 用只听不改的事件钩补这一段 `mouseMoved`；应用已在前台时不与本地监视重复采样。`IslandPanel` 使用 `.nonactivatingPanel`，点击岛体不激活应用。悬停与点击展开不得 `makeKey()`。`canBecomeKey` 仅当本屏已被登记为持键屏时为真。菜单栏甲板是外壳自己的窗口，打开时自己成为 key window，不借岛面板；

  - **点击展开后的短窗口**：点击展开后、尚未确认光标在岛内之前，忽略尚未确认的悬停离开。已经确认在岛内的离开仍收起。窗口时长是 `FluidTheme.Timing.CLICK_EXPAND_SETTLE`。同一次点击不得连着展开又收起，间隔是 `FluidTheme.Timing.CLICK_TOGGLE_COALESCE`。

- **唤出区只服务物理刘海屏**：光标距离屏幕顶边缘小于等于阈值即判定进入唤出区，阈值唯一出处为 `NotchGeometry.topEdgeHotZoneThreshold(hasPhysicalNotch:externalHotZoneDepth:)` 的刘海分支，取固定浅阈值。平直屏不建岛，运行时不读取已废弃的外接屏热区偏好；

- **悬停意图唯一所有者**：悬停的进入与离开判定**只由** **`InteractionMonitor`** **作出**，判定区域 = 本屏灵动岛胶囊交互矩形（`IslandLayoutEngine.capsuleScreenRect`）∪ 顶边缘唤出区。视图层严禁再自行判定 hover（如 SwiftUI `onHover`）。两个判定源会让各自的可撤销未决定时器互相抵消——视图层刚请求展开，监控层的下一条鼠标事件就把它撤销，表现为「只能点击唤出」。该缺陷属 2.1 单一真实来源被破坏，**是应用层缺陷而非 macOS 机制限制**；

- **拖放展开不是悬停**：文件拖进屏幕顶部正中、范围与展开实况页同宽同高（`FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH`、`FluidTheme.Dimension.DECK_PAGE_HEIGHT`）时打开暂存架。刘海外壳开着且当前有物理刘海屏，就展开岛；刘海关着、菜单栏外壳开着，就打开甲板，也认状态项下方甲板即将占据的那一块。这次展开不走悬停定时器，打开甲板时不抢键。拖放进行时岛的窗口层级降到拖放影像之下（`IslandPanel.fileDragLevel`），松手后恢复 `IslandPanel.restingLevel`。系统分享面板开着时降到 `IslandPanel.sharingLevel`，关掉后再恢复。没放下就离开岛，或甲板是这次拖开的并且松手仍没放下，等待 `FluidTheme.Timing.SHELF_DRAG_CLOSE_DELAY` 后收回。分享面板还开着时不收回。菜单栏图标不接收这次拖放；

- **移入意图识别防抖**：悬停响应延迟默认值派生自常量 `FluidTheme.Timing.HOVER_EXPAND_DELAY`，运行时以用户设置 `UserSettings.hoverExpandDelayMs` 为准，光标快速划过顶部不触发展开；

- **移出离开缓冲**：离开灵动岛后保留宽限缓冲（默认值派生自常量 `FluidTheme.Timing.COLLAPSE_DELAY`，运行时以 `UserSettings.collapseDelayMs` 为准），防止轻微滑出误收起；光标仍在判定区域内时必须撤销该宽限（`cancelPendingCollapse`）；

- **展开态内容入场次序**：主槽位内容必须被胶囊轮廓裁剪（裁剪形状与底座同取一个 `NotchShape` 轮廓），且入场曲线与胶囊形变**同源并带次序延迟**（常量见 `FluidTheme.Animation.EXPANDED_CONTENT_REVEAL` 与 `FluidTheme.Timing.EXPANDED_CONTENT_REVEAL_DELAY`）。严禁改用比形变更快的曲线（如 `SMOOTH_EASE`），否则内容会在岛体尚未长出时就位并溢出轮廓，呈现为「内容先于灵动岛出现」；

- **冷启动流体唤醒微延迟**：视口就绪到启动展翅动画的等待时长由常量 `FluidTheme.Timing.WAKEUP_ANIMATION_DELAY` 唯一定义；

- **50Hz 节流熔断**：`InteractionMonitor` 对**移动采样**按节流间隔（常量见 `FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL`）熔断，视口底沿（`IslandLayoutEngine.viewportFrame`）之下不做无谓的距离计算，确保空闲时 0 CPU 占用（点击与键盘事件不受节流约束，见 I6）。熔断阈值**必须**取自几何（岛体恒属吸顶常驻视口），**严禁**改用屏幕高度比例：展开面板高度可远超任何比例带，会把面板下半部误判为「移出」而触发收起，使下半屏控件不可操作。

### 3.3 偏好治理

- **刘海偏好只在设置窗口**：行的标题、说明、绑定和禁用条件只有一份（`NotchPreferenceCatalog`），窗口在视图页用 `FluidTheme` 卡片画。岛展开页不放设置，和菜单栏甲板是同一块实况。关掉刘海只在视图页；

- **取值边界**：步进与范围一律引用 `SettingsLimits` 具名常量。确属单文件独用的行为参数（如重置确认的等待时长）可在该文件内声明为文件级私有具名常量；

- **偏好 schema 演进纪律（2.4 的唯一边界性例外）**：`UserSettings` 每新增字段，必须同步在逐字段容错解码中登记，使旧版本持久化载荷中缺失的字段回落至各自默认值，确保用户既有偏好不因新增字段而被整体清空。**反向义务同样成立**：每删除一个字段，必须在该处显式登记为「已废弃并忽略」（如 `UserSettings.DeprecatedCodingKeys` 对 `enableHoverToExpand` 的登记），既不留无出处的字段，也不让旧载荷里的多余键造成解码失败——一旦解码失败，整份偏好会被静默清空。该例外的适用边界**严格限于持久化格式的跨版本差异**——它处理的是「数据版本低于代码版本」这一客观事实，而非某处数据异常；严禁以此为由替运行时数据不可解、几何测量失败或架构缺陷开脱，那些场景 2.4 的 Fail-Fast 依旧完全生效；

- **设置项覆盖常量的派生纪律**：任何由偏好驱动的可调量，其默认值必须派生自既有具名常量（如 `UserSettings.externalHotZoneSpan` 派生自 `NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN`），严禁将常量本身改写为可变字段；

- **插件启用状态归属**：插件启用与停用由 `UserSettings.disabledPluginIDs` 单一持久化，外壳由 `UserSettings.disabledShellIDs` 单一持久化。内核只按这两份集合决定是否 `activate`。没有状态时实况以空态承载，严禁伪造兜底面孔；

- **重置偏好不另开模态**：恢复默认设置只在菜单栏外壳的设置窗口里，两段式确认，超时自动解除。岛内不放这一项。

- **禁用必须真实生效并标注适用范围**：不适用于当前环境的偏好项，除整行置灰外必须对控件施加真实 `.disabled`——仅置灰外观而控件仍可操作，等于伪造一个不生效的偏好。凡只在物理刘海屏上生效的项（如耳翼开关），须在行内以副说明标注适用范围，适用与否一律由本屏 `NotchGeometry.hasPhysicalNotch` 判定，严禁跨屏借用，几何缺失一律按「不适用」处理而非猜测为适用（坚守 2.1 / 2.4）。

***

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
  4. 生成产物：`build/CanopyDeck-macos.zip`、`build/CanopyDeck.dmg`。组装用的 `.app` 在这两份写好之后删掉，不留可以直接打开的包。

- **营销版本与 git 标签一起动**。补丁位用于已发布版本上的缺陷修复，次版本用于一次新的可安装能力，主版本留到对外稳定之后。谁在用户推送之后打标签，见 5.2。`scripts/build_app.sh` 的 `APP_VERSION`（营销版本，写入 `CFBundleShortVersionString`）必须与该标签一致，允许 `v` 前缀。工具帧不另设营销版本，不随 `APP_VERSION` 变动；

- **构建号与营销版本脱钩**。`APP_BUILD_VERSION`（写入 `CFBundleVersion`）是单调递增的整数。每次打出要留存的可安装包时加一，禁止回退，禁止为了对齐次版本而改写。发版时这一加一发生在打标签的版本提交里；

- **未发布的包必须能被看出来**。HEAD 不是与 `APP_VERSION` 一致的干净标签时，脚本写入 `CanopyDeckSourceRevision`。`AppVersion.fullDescription` 在构建号后附 `dev`；`AppVersion.menuTitle` 仍只显示营销版本。

### 4.4 运行验证

```bash
open build/CanopyDeck.dmg
```

- 再打开映像里的应用。它会进入「应用程序」并收走这份 DMG；

- 确认后台常驻进程正常启动；

- 确认状态栏出现品牌 Logo 单色模板托盘图标（自适应深浅色外观，来源唯一住处见 `StatusItemIcon`）；

- 确认菜单栏「设置…」打开独立设置窗口。偏好页是登录启动、隐藏 Dock 和语言。视图页是刘海、设置与甲板外观、菜单栏、召唤、悬停、收起和耳翼。插件页分「已安装」和「发现」。字段、快捷键、更新和卸载在已安装里该工具下面。发现里按行安装，按地址安装在这一段最后。助手页是 MCP。岛展开页和甲板是同一块实况，底栏是设置和退出；有更新时多一项更新。关掉刘海在视图页。权限、热键、访达和恢复默认在系统页。改动即时生效；

- 确认刘海处/天顶处灵动岛响应悬停展开与收起；

- 确认透明区域对底层窗口（如浏览器标签栏）点击 100% 物理直通。

***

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

- **禁止未经许可的提交**：不要主动 commit / push，除非用户发出明确指令。5.2 的版本同步提交是这项的唯一例外；

- **提交信息格式**：必须使用中文，严格遵循格式：`类型: 简短描述`（严禁包含任何 Emoji）；

  - 允许类型：`feat` / `fix` / `refactor` / `docs` / `chore` / `style` / `perf` / `test`；

  - 示例：`fix: 消除 ScreenManager 初始化同步通知递归死锁`。

- **用户完成提交并推送之后打版本标签**。看上次版本标签以来推上去的改动，按 4.3 的位数规则决定：只有缺陷修复或行为修正时升补丁位；有新的可安装能力时升次版本，同一次里两者都有取次版本；主版本仍留到对外稳定之后。纯文档、注释、测试或格式，且没有用户可感知的行为变化时，不打标签。标签名是 `v` 加新的营销版本，附注沿用现有标签：营销版本、中文冒号、一句改动摘要。打标签的那个提交上，`APP_VERSION` 必须已经是这个版本；还不是的话，只改 `scripts/build_app.sh` 里的 `APP_VERSION`，并把 `APP_BUILD_VERSION` 加一，提交并推送，再打附注标签并推送标签。然后在该干净标签上运行 `scripts/publish_release.sh`，上传 DMG、zip 和 `appcast.json`。不补发已经打过、但没有 Release 的旧标签。打包或上传失败时不升下一个版本，只重试这一版。这是已经授权的固定动作，不必再问一次。用户还没推送时不打标签，也不发版。

### 5.3 安全协作红线

- **破坏性命令绝对禁令**：

  - **严禁执行** `git push --force` 或 `git push --force-with-lease`；

  - **严禁执行** `git reset --hard`；

  - **严禁执行** `rm -rf` 等破坏性删除非临时目录的操作；

- **配置与依赖安全禁令**：

  - **严禁未经授权回退任何依赖或工具链版本**；

  - **严禁在代码或文档中引入 Emoji 符号**；

- 遇到需要撤销历史的场景，必须通过前向安全提交或精准安全检出解决。

***

> **致 Agent 协作备忘**：重要改动先给方案（说明涉及文件、改动内容与理由），进入等待状态，获用户明确确认指令后再执行；方案设计坚守 Fail-Fast 原则与单一真实来源，切忌自行揣测假设。


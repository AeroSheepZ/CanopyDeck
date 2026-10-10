# CanopyDeck 开发准则与 Agent 协作规范 (AGENTS.md)

本文件是 **CanopyDeck** 项目的全局架构与开发指引，面向所有参与本仓库特性开发、插件扩展、重构优化、故障排查与日常维护的 AI 编程智能体（Agents）及人类开发者。任何代码修改均须严格遵守本规范。

***

## 目录

1. [事实唯一归属（Single Home per Fact）](#0-事实唯一归属single-home-per-fact)
2. [系统架构全景与模块职责](#1-系统架构全景与模块职责)
3. [核心工程哲学与架构不变量](#2-核心工程哲学与架构不变量)
4. [视口体系与流体交互准则](#3-视口体系与流体交互准则)
5. [研发自测与发布闭环工作流](#4-研发自测与发布闭环工作流)
6. [编码规范与协作纪律](#5-编码规范与协作纪律)

***

## 0. 事实唯一归属（Single Home per Fact）

**硬规则**：每一类事实在本仓库**有且只有一个权威「家」**；其余文档**只能引用，不得复制**——不得复述别处的定义，不得内联别处的数值。

违反此规则即制造「**文档幻觉**」：同一事实存在多个可能被读到的地方，AI 编程智能体便会随机采纳其中一个，产出与代码不符的方案与代码。

| #  | 事实类型                  | 唯一权威「家」          | 其余文档的义务              |
| :- | :-------------------- | :--------------- | :------------------- |
| 1  | 架构不变量、模块分层与职责、编码与协作纪律 | 本文件（`AGENTS.md`） | 唯一权威，其他文档不得重述        |
| 2  | 面向用户的安装与特性说明          | `README.md`      | 不得陈述架构不变量，不得内联数值     |
| 3  | **一切数值常量与阈值**         | **代码中的具名常量声明**   | 文档**只准引用常量名，禁止内联数值** |

**推论（须自觉遵守）**：

- 需要引用数值时写常量名（如 `FluidTheme.Dimension.DEFAULT_EXTENDED_WIDTH`、`NotchGeometry.topEdgeHotZoneThreshold(hasPhysicalNotch:externalHotZoneDepth:)`、`FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL`），**禁止写出数值本身**；代码若尚无具名常量，先抽常量再引名。

- 若某事实无处安放、或与既有文档冲突，**先向用户澄清再落笔**，不要新增第二处出处。

- 本文件与 `docs/PluginSystemDesign.md` 和代码不一致时，**改代码**。只有用户改了规则，才改文档去迁就代码。设计文档不得再写「文档优先于代码」。

***

## 1. 系统架构全景与模块职责

CanopyDeck 是一款专为 macOS 打造的原生模块化灵动岛宿主平台（The Extensible Dynamic Island for Mac）。整个工程分为主应用入口（`CanopyDeck`）、核心框架（`CanopyDeckKit`）与全量自动化测试套件（`CanopyDeckTests`）。

### 1.1 技术栈基准表

| 维度        | 规范与具体选型                                           | 场景约束与设计哲学                                                                                                         |
| :-------- | :------------------------------------------------ | :---------------------------------------------------------------------------------------------------------------- |
| **语言与并发** | Swift 6.4 + async/await + Actor + @Observable     | 全面采用原生 `@Observable` 宏实现属性访问级依赖追踪。高频事件判定（50Hz 光标/120Hz 视口形变）保持主线程无锁同步直接读取，杜绝 Actor 异步等待引入帧撕裂。Combine 严格限制于系统通知桥接。 |
| **UI 体系** | SwiftUI 内容 + AppKit NSPanel 异形浮层                  | 通过 `IslandHostingView` 桥接，实现稳固吸顶视口（StableViewport）与像素级透明 Hit-Test 穿透。                                             |
| **架构设计**  | 轻量 MVVM + 依赖注入 + 按屏隔离 StateMachine                | 纯原生轻量单向流，拒绝引入重型 TCA 框架，避免高频事件下单向状态拷贝导致掉帧与内存激增。                                                                    |
| **依赖管理**  | SPM 单 Package + 内部清晰目录分层                          | 零第三方重型依赖库（Zero External Dependencies），保持极速编译、高可维护性与最小供应链攻击面。                                                      |
| **数据持久化** | 强类型 Codable JSON / UserDefaults (`SettingsStore`) | 统一收敛为单入口强类型仓储，严禁在视图层散落 `@AppStorage`；拒绝 SwiftData/Core Data 避免拉起 SQLite 引擎引发常驻内存膨胀。                               |
| **网络请求**  | 原生 URLSession + async/await                       | 纯标准库实现轻量网络通讯，严禁引入 Alamofire 等冗余第三方网络包。                                                                            |
| **扩展系统**  | 声明式 Codable 契约 + 独立子进程隔离（通道形态见 `docs/PluginSystemDesign.md` 3.2） | 插件逻辑运行于独立子进程（崩溃隔离、调用超时 Fail-Fast 降级），与宿主只传输可序列化数据；**UI 渲染恒在主进程主线程直读，120Hz 渲染树严禁跨进程触碰**。收起后的高频挂起与进程去留见 2.8。         |
| **权限管理**  | Accessibility、ScreenCapture、Finder 自动化三探针        | 统一由 `PermissionManager` 集中检测与引导。辅助功能与访达自动化为当前消费项；屏幕录制仍只是探针。未授权时显式降级并在日志暴露，杜绝隐性失效。插件不自行弹 TCC。 |
| **测试与质量** | Swift Testing + XCTest                            | 基于 Apple 官方全新 Swift Testing 框架，全量覆盖几何测绘、状态机、持久化仓储、权限探针与插件 SPI。                                                    |

### 1.2 核心模块分层

```
CanopyDeck/
├── Sources/CanopyDeck/               # 主应用入口
│   ├── CanopyDeckApp.swift           # 应用生命周期代理、托盘常驻与权限启动引导
│   ├── AppVersion.swift              # 版本号读取（营销版本、构建号与非发布修订均来自打包脚本注入的 Info.plist）
│   ├── LoginItemManager.swift        # 基于 SMAppService 的登录自启动管理
│   └── Settings/                     # 灵动岛内嵌设置面板（双层结构：页面层负责组合，组件层承载视觉契约）
│       ├── SettingsIslandSurface.swift # 面板的插槽填充适配器（与插件实况同构接入，宿主对它一无所知）
│       ├── SettingsPanelView.swift   # 面板壳：导航分组与滚动内容区
│       ├── SettingsTab.swift         # 导航分组枚举
│       ├── SettingsBindings.swift    # 偏好字段的泛型双向绑定工厂
│       ├── Pages/                    # 页面层：偏好 / 插件 / 系统三页
│       └── Components/               # 组件层：卡片容器、行容器、数值步进、权限状态行
├── Sources/CanopyDeckKit/            # 核心领域框架
│   ├── Core/
│   │   ├── Viewport/                 # 常驻吸顶视口、穿透 Hit-Test 与多屏调度 (IslandPanel, IslandWindowCoordinator, IslandHostingView)
│   │   ├── Theme/                    # 纯黑实体底座形变、流体弹簧曲线、平台 Logo 与视觉度量 (IslandBaseShape, FluidSpring, CanopyLogoView)
│   │   ├── Geometry/                 # 屏幕拓扑、刘海硬件几何测量与热区感知 (ScreenManager, NotchGeometry)
│   │   ├── Interaction/              # 悬停意图唯一感知源、全局快捷键、插槽填充者标识与有限状态机 (InteractionMonitor, GlobalHotKeyManager, IslandStateMachine, IslandSurfaceID)
│   │   ├── Layout/                   # 灵动岛布局、视口 Frame 与屏幕坐标系交互矩形的唯一事实源，渲染 / Hit-Test / 悬停感知共同消费 (IslandLayoutEngine, IslandSpatialLayout)
│   │   ├── Permissions/              # 系统权限检测与授权引导 (PermissionManager, PermissionType)
│   │   └── Persistence/              # 用户偏好单一真实来源、持久化与取值边界 (SettingsStore, UserSettings, SettingsLimits)
│   └── Host/                         # 灵动岛宿主视图、插槽通用支持层、插件进程治理与仲裁 (IslandHostView, IslandSurface, IslandSurfaceResolver, PluginLiveSurface, PluginProcessInstance, PluginRegistry, PluginBundleGate, PluginMainPageStack, PluginCommandSurface, PluginToastSurface, FinderTargetResolver, PluginContentView)
├── Sources/CanopyPluginSPI/          # 独立共享插件 SPI 协议库（类型安全层与传输层）
│   ├── CanopyPluginService.swift     # 插件类型安全服务协议（含 displayID 生命周期与 shutdownRequest）
│   ├── CanopyPluginXPCTransport.swift# 底层 @objc 传输层协议
│   ├── PluginXPCTransportBridge.swift# 双向 Codable ↔ Data 桥接与客户端代理
│   ├── PluginPipeTransportBridge.swift # 现行分帧通道（宿主侧与插件侧）
│   ├── PluginEndpointHandoff.swift   # 匿名 endpoint 交接类型；生产拉起不使用，见设计文档 3.2
│   ├── PluginDescriptor.swift        # 静态描述模型与版本号
│   ├── PluginManifest.swift          # 插件元数据与优先级
│   ├── PluginSnapshot.swift          # 动态状态快照与指示器
│   ├── PluginContent.swift           # 声明式 UI 描述内容树与动作
│   ├── PluginCommands.swift          # 命令清单与全局热键描述
│   ├── PreferenceSchema.swift        # 插件偏好声明与字段类型
│   └── PluginHost.swift              # 宿主服务协议
├── Plugins/SysPulse/                 # 样例插件（系统状态读数与波形），经 scripts/build_plugin.sh 打包为 .canopyplugin
├── Plugins/OpenInTerminal/           # 在终端或编辑器打开当前访达目标，或复制路径。随宿主打进 Resources/Plugins
└── Tests/CanopyDeckTests/            # Swift Testing 自动化单元测试套件
    ├── NotchGeometryTests.swift      # 物理刘海居中计算、外接屏 0 宽隐退、热区跨度参数化与几何相等性测试
    ├── IslandStateMachineTests.swift # 紧凑态初始值、手动切换、插槽填充者流转复位与防抖撤销测试
    ├── IslandLayoutEngineTests.swift # 空间拓扑、冷启动隐匿态、紧凑/展开布局、平直屏隐藏归零、视口 Frame 与屏幕坐标系交互矩形合成测试
    ├── IslandSurfaceResolverTests.swift # 插槽填充者登记解析、未登记 Fail-Fast 与动态注销测试
    ├── PluginRegistryTests.swift     # 注册排序、engaged 仲裁、启用停用仲裁、零面孔铁律、热键冲突上报与生命周期引用计数测试
    ├── GlobalHotKeyManagerTests.swift# 全局热键注册、按键事件匹配与冲突检测测试
    ├── SettingsStoreTests.swift      # 偏好默认值、持久化更新重载、schema 演进兼容解码与 Keychain 敏感凭据存取测试
    ├── PermissionManagerTests.swift  # 权限类型枚举、深层路由 URL 与状态判定测试
    └── CanopyPluginSPITests.swift    # 双层 SPI 契约序列化、传输桥接、超时降级与生命周期测试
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

- **严禁在视图层散落声明** **`@AppStorage`**：破坏单一真实来源的多处散落持久化一律禁止；

- **杜绝重型数据库引擎**：严格禁止在轻量配置场景盲目引入 SwiftData / Core Data，杜绝后台拉起 SQLite 引擎与 WAL 上下文造成的常驻内存膨胀与冷启动延迟，坚守轻量常驻基准。

### 2.7 权限前置感知与 Fail-Fast 不变量

- **前置依赖强校验**：全局光标与碰顶监听必须经由 `PermissionManager.checkAccessibility()` 校验。未授权时显式降级并在系统控制台/日志中明确输出警告，严禁假装正常注册监听造成隐性失效；

- **三探针**：辅助功能、屏幕录制、访达自动化。系统设置跳转必须使用标准 URL 路由（`x-apple.systempreferences:com.apple.preference.security?Privacy_*`）。访达自动化由宿主代问：命令路径上未决定才弹框，已经拒绝则只失败，不打开系统设置；设置页里点这一行，拒绝过则打开自动化隐私页。启动时不弹这个框。插件不得自己向访达发 Apple Event，也不得自己弹 TCC；

- **权限说明严禁预支**：`PermissionType.explanation` 必须严格如实描述当前版本的实际用途，严禁为尚未落地的能力编造说辞（例如声称「无感截取菜单栏状态项并 GPU 渲染」而仓库内并无任何屏幕捕获调用）；

- **设置面板只呈现实际消费的权限**：面板权限列表一律取自 `PermissionType.presentedInSettings`（即 `isConsumedByCurrentBuild` 为真者）。无消费点的权限**不得展示、更不得索取授权**——为一个用不到的能力弹系统授权框属欺骗性引导。新增屏幕捕获类能力时须同步翻转该标记，权限行随之自动露出。

### 2.8 插件 SPI 契约与能耗自律不变量

- **UI 在宿主主线程绘制**：插件只提交可序列化的声明式内容树。宿主在主进程主线程把它画进槽位。插件侧没有视图方法。120Hz 渲染树严禁跨进程触碰；

- **生命周期能耗闭环**：收起通知到达后，插件必须挂起为展开页准备的高频计时器与密集计算。宿主空闲态保持 0 CPU。通知的派发次数见下方引用计数条目；

- **进程去留**：退出仅当同时满足两条：该插件没有紧凑指示内容，且全平台展开计数为 0。此时宿主派发 `shutdownRequest`，插件主动退出。展开计数大于 0，或该插件仍有紧凑指示内容时，进程保持运行。有指示内容而岛已收起时，只保留该指示所需的慢更新，节奏由插件自己保持。`isEngaged` 不决定用户看见哪一页，也不单独保留进程。紧凑态怎么画这些指示器见 3.1。快照里的指示内容仍按本条留住进程；

- **展开第一页是启动器**：悬停、点击与托盘切换展开后，实况主槽是命令搜索。搜索为空时，命令列表上方先画常驻摘要卡片，高度不超过 `FluidTheme.Dimension.LAUNCHER_CARD_MAX_HEIGHT`；一开始输入就只留过滤后的命令。一行是一条命令。副标题是插件名，说明非空时接在插件名后面。`.toast` 与 `.silent` 就地执行，留在启动器；`.page` 和「打开插件」写入 `PluginRegistry.openedPluginID`。已打开插件有 `mainContent` 时主槽画它，没有时宿主按命令清单画一页。收起清空打开的插件，下次展开仍是启动器。启动器快捷键的默认值是 `UserSettings.DEFAULT_LAUNCHER_SHORTCUT`，设置里的覆盖存在 `UserSettings.launcherShortcut` 与 `UserSettings.commandShortcutOverrides`。右耳翼只放当前打开插件的命令和返回启动器；启动器的右耳翼只有设置入口。耳翼由宿主绘制，插件不提交耳翼内容树。启动器不是新的插槽填充者，状态机仍只认识已登记的面板；

- **常驻摘要由用户决定**：插件用 `PluginDescriptor.showsLauncherCard` 声明可以出卡片，用快照的 `launcherContent` 提供摘要。谁真正常驻存在 `UserSettings.launcherResidentPluginIDs`。nil 表示还没选过，宿主按优先级取不超过 `SettingsLimits.LAUNCHER_RESIDENT_LIMIT` 个已声明卡片且当前启用的插件；空集合表示一张都不显示。名额已满时不能再打开，也不会挤掉已经常驻的。关掉一个才空出名额。没声明卡片的插件不出现这行开关。启动器可见时只为当前常驻插件拉起进程；打开了命令需要访达目标的插件时，只为那一个刷新路径。读取节奏是 `FluidTheme.Timing.LAUNCHER_CONTEXT_INTERVAL`，收起后停止，再按上面的进程去留决定是否退出。路径仍由宿主解析，插件不得自己向访达发 Apple Event；

- **激活仲裁唯一事实**：`PluginRegistry.activePlugin` 仍是启用且 `isEngaged` 的最高优先级插件，全部无实况时严格返回 nil。它只服务生命周期派发，不挑选展开页。进程内对同一插件 ID 再次 `register` 一律 Fail-Fast。目录扫描同一 ID 只保留先遇到的一份，顺序为内置 `Resources/Plugins`、用户目录、开发目录 `Plugins-Dev`，后来的记日志跳过；

- **多屏生命周期引用计数**：全平台一个展开计数。0→1 派发一次 `onExpand(displayID:)`，1→0 派发一次 `onCollapse(displayID:)`。`displayID` 只标识把计数推过该边界的那块屏，不表示当前展开中的屏集合。拔屏且该屏处于展开态时，由 `IslandWindowCoordinator.reconcilePanels` 补发收起，避免计数泄漏。v1 快照不按屏区分内容；

- **插件逻辑进程隔离与渲染铁律（通道形态见 `docs/PluginSystemDesign.md` 3.2）**：插件逻辑运行于独立子进程（崩溃隔离、调用超时 Fail-Fast 降级）；插件与宿主之间只传输可序列化数据（Codable），**UI 渲染恒在主进程主线程直读**——120Hz 实时渲染树严禁跨进程触碰，这是绝对红线：严禁任何跨进程形式操控渲染树，杜绝通信延迟引发的渲染撕裂与帧断层；未来若引入外部脚本，必须限制为「纯后台异步数据源」。

### 2.9 依赖与网络边界不变量

- **零外部重型依赖（Zero External Dependencies）**：整个框架与应用坚持 100% 纯原生 Apple 官方 SDK 构建，禁止引入第三方外部库；

- **原生网络请求**：若未来涉及更新检测或数据拉取，统一使用原生 `URLSession` + `async/await`，严禁引入 Alamofire 等重型网络包。

### 2.10 灵动岛单一视口闭环不变量（Single Island Viewport Invariant）

- **零独立窗口哲学**：CanopyDeck 坚守零独立原生系统窗口架构；

- **灵动岛全量交互闭环**：平台所有用户界面（包括插件实况、系统偏好设置、权限引导等）强制在灵动岛展开态流体视口内自闭环呈现；

- **严禁创建独立设置窗口**：严禁创建任何形式的独立辅助窗口（如 AppKit 独立设置面板、SwiftUI `Settings` / `WindowGroup` 场景）；

- **面板一律经插槽契约接入**：内嵌设置面板与插件实况同构，经 `IslandSurface` 契约在展开态视口内呈现（详见 2.13）；严禁以「专属视图注入口」等形式为某单一面板另开后门，那会让下一个面板又回到改呈现代码的老路；

- **托盘直通展开态导航**：系统托盘菜单中的设置项直接展开当前显示器的灵动岛并切换至内嵌设置面板，达成沉浸式统一交互（经 `IslandWindowCoordinator.showSurface(_:)` 通用入口实现，调度中心不认识面板身份）。

### 2.11 冷启动流体唤醒与空间拓扑不变量（Fluid Wake-up & Spatial Region Invariant）

- **冷启动首帧硬件死区隐匿**：视口建立首帧，胶囊宽度必须严格钳制为物理刘海硬件宽度（`physicalNotchRect.width`），耳翼完全收拢于不可见硬件死区内，严禁首帧直接跳变为终态宽度导致视觉跳闪——该收敛目标与「紧凑态耳翼收拢」严格同值（见 3.1）；

- **流体弹簧展翅唤醒**：在微延迟（常量见 `FluidTheme.Timing.WAKEUP_ANIMATION_DELAY`）后由流体弹簧（常量见 `FluidTheme.Animation.FLUID_SPRING`）过渡到布局引擎给出的紧凑宽度。实况通道不报告紧凑内容时，这个宽度与物理刘海等宽，不往菜单栏伸出；

- **非对称三区拓扑唯一事实**：胶囊内部所有交互与内容必须严格由 `IslandSpatialLayout` 空间拓扑网格驱动，禁止任何内容与物理刘海硬件死区（`hardwareNotchBounds`）产生重叠；展开态必须 100% 榨干利用刘海左右两翼空间（`leadingWingBounds` 与 `trailingWingBounds`），主视口安全下沉坐落于 `subNotchContentBounds`。

### 2.12 岛体深色外观锁定不变量（Dark Appearance Lock Invariant）

- **窗口外观必须显式锁定深色**：`IslandPanel` 建立时必须声明 `appearance = NSAppearance(named: .darkAqua)`。borderless 透明面板默认继承系统外观，一旦系统处于浅色外观，桥接进岛的 AppKit 系控件（`Picker(.segmented)` 的未选中标签、`Stepper`、`NSTextField` 等）会取到浅色外观下的**深色前景色**，落在 2.3 的吸光纯黑底座上对比度趋近 1.0，文字等同隐形；

- **只锁面板，不锁 App**：严禁改写 `NSApp.appearance`——菜单栏状态项菜单等系统级 UI 仍须随用户外观偏好走，仅灵动岛自身因基底恒黑而固定深色；

- **错配一律在窗口层根治**：若出现前景色与黑底同色的显示异常，修正点恒为本不变量声明的窗口外观，严禁退化成逐个控件手工刷前景色的补丁（同 2.4 精神）。

### 2.13 插槽通用支持层不变量（Generic Slot Support Layer Invariant）

- **三槽位是稳定支持层**：左右两侧耳翼槽（`leadingWingBounds` / `trailingWingBounds`）与刘海下方主槽位（`subNotchContentBounds`）构成灵动岛唯一的通用支持层；槽位几何、展开画幅解析与屏幕坐标系交互矩形一律由 `IslandLayoutEngine` 唯一定义，渲染层、Hit-Test 层与悬停感知层共同消费；

- **一切界面都是消费者**：插件实况、内嵌设置面板以及未来任何界面，一律实现 `IslandSurface` 契约接入槽位；插件实况经宿主内建的 `PluginLiveSurface` 把 `PluginRegistry` 仲裁结果适配为同一契约，设置面板经 `SettingsIslandSurface` 适配。二者地位完全同构；

- **呈现层严禁出现面板身份分支**：`IslandHostView` / `IslandHostingView` / `IslandWindowCoordinator` 以及状态机内部，严禁出现任何具体面板的标识字面量或「若处于某面板则……」的分支。面板标识常量必须由该面板自身所在模块声明（如设置面板标识声明在设置面板目录内）。新增面板只需「实现契约 + 登记」两步，**不得改动任何一行呈现代码**；

- **宿主 chrome 由契约驱动自动注入**：面板切换按钮由宿主依据已登记的 `IslandSwitchableSurface` 统一注入右侧耳翼，按钮的数量与图标完全由登记结果决定，严禁在呈现层硬编码任何具体入口；

- **视觉度量不跨层命名**：岛内面板通用视觉度量统一收敛于 `FluidTheme.Panel`，宿主耳翼面孔与切换 chrome 度量收敛于 `FluidTheme.Chrome`；支持层视图严禁引用任何具体面板专用的度量命名空间；

- **面板身份解析 Fail-Fast**：`IslandSurfaceResolver.surface(for:)` 未命中一律返回 nil，绝不回退到其他面板（同 2.4 精神）。

***

## 3. 视口体系与流体交互准则

### 3.1 多显示器物理适配

- **内建物理刘海屏 (`hasPhysicalNotch == true`)**：

  - 状态栏高度以系统安全区（`safeAreaTop`）实测为准；无安全区数据时兜底 `FluidTheme.Dimension.DEFAULT_STATUS_BAR_HEIGHT`；

  - 顶部保留硬件级平滑耳翼（半径常量见 `FluidTheme.CornerRadius.TOP_EAR`，上限常量见 `FluidTheme.CornerRadius.TOP_EAR_MAX`）；

  - 紧凑态有效宽度唯一由 `IslandLayoutEngine.layout` 定夺，**左右耳翼各自独立伸缩**：每侧跨度 0 或 `FluidTheme.Dimension.EAR_WING_SPAN`，胶囊宽度 = 物理刘海宽 + 左跨度 + 右跨度；两侧全收拢时与物理刘海全等宽（屏上不可见）。该侧收拢判定 = 未完成冷启动唤醒（整体收拢）**或**该侧展示判定为假——展示判定唯一出处为 `IslandSurface.compactWingVisibility(settings:)`（= 总开关 `UserSettings.showWingContent` && 该侧子开关 `showLeadingWingContent` / `showTrailingWingContent` && 该侧存在紧凑内容）。耳翼是紧凑态插件内容的**唯一**落点，无内容可承载的一侧耳翼没有任何存在理由。冷启动隐匿与无内容收拢收敛到同一几何目标，判定唯一定夺于布局引擎入参，**严禁在渲染层或交互层另立同义判定**；

  - **实况通道的紧凑内容**：左耳翼画当前启用插件里优先级最高的一条 `indicatorContent`，右耳翼画其余指示器，数量上限 `FluidTheme.Chrome.INDICATOR_MAX_VISIBLE_COUNT`，放不下的截断。没有指示器的一侧不报告内容，该侧不伸出。设置页耳翼开关只在本屏 `NotchGeometry.hasPhysicalNotch` 为真时可改；

  - **耳翼收拢必须贯通三处同源消费方**：渲染层（`IslandHostView`）、Hit-Test 层（`IslandHostingView.currentIslandBounds`）与悬停感知层（`InteractionMonitor.isCursorInsideIsland`）必须以同一复合判定（`IslandSurface.compactWingVisibility(settings:)`，单一出处）调用同一布局引擎。任一处漏传，都会让某个消费方仍按耳翼延伸态计算，表现为「看不见的耳翼照样能唤起」或反之；因此 `showsLeadingWingContent` / `showsTrailingWingContent` 是**必填入参、不设默认值**，由编译器强制每个调用点显式表态；

  - **耳翼内容的呈现判定只有一处**：`PluginLiveSurface` 的紧凑态耳翼视图**不得**再读一次 `showWingContent` 或左右子开关。收拢时耳翼槽位宽度归零、槽位根本不构建，内容自然不出现；适配器里再加一道同义 guard 即构成同一事实的第二处出处（违反第 0 章）。内容存在性判定（`hasCompactLeadingContent` / `hasCompactTrailingContent`）与展示判定（`compactWingVisibility(settings:)`）职责分离：前者只回答「有没有内容」，后者才消费偏好开关；

  - **耳翼收拢态不构成唤出通路缺口**：收拢时胶囊与物理刘海完全重合（屏上不可见），此刻唯一唤出通路是顶边唤出区（整条顶边、浅阈值）。这**不违反** 3.2 I1——刘海屏的可见目标就是**物理刘海本身**（用户天然知道那个缺口里有东西），与平直屏「屏上无任何可见目标」有本质区别；

  - 耳翼跨度须按「最宽单侧紧凑内容 + 两侧统一留白 + 少量余量」取值，严禁显著宽于内容而在胶囊两端留下大片空黑；

  - **耳翼内容降级策略**：紧凑态与展开态耳翼内容一律由宿主施加容器级单行等比缩放降级（`.lineLimit(1)` + `.minimumScaleFactor(...)`，下限常量见 `FluidTheme.Scale.COMPACT_TEXT_MIN_SCALE` 与 `FluidTheme.Scale.EXPANDED_WING_TEXT_MIN_SCALE`），**杜绝尾部硬截断**；插件名称等可变长文本严禁依赖固定槽位宽度恰好容纳；

  - 展开态下物理刘海两翼空间（统一留白常量见 `FluidTheme.Dimension.WING_CONTENT_PADDING`）对称分配为左翼导航/徽标槽与右翼操作/指示槽，主视口以呼吸间距（常量见 `FluidTheme.Dimension.NOTCH_CONTENT_SPACING`）安全下沉避让；

  - **耳翼留白一致的是「槽位」两侧，不是内容两侧**：槽位到岛体可见外边缘与到物理刘海边缘的两段留白必须**等宽**（各 `WING_CONTENT_PADDING`），且在紧凑/展开两态下**同值恒定**，视觉才统一。度量基准是**可见体边缘**——底座轮廓的主竖边位于 `minX + topEarRadius` / `maxX − topEarRadius`，标称胶囊框与可见轮廓之间恒差一个喇叭弧半径。因此布局必须先经 `FluidTheme.CornerRadius.topEarRadius(hasPhysicalNotch:)` 退让再留白，否则留白会被喇叭弧整段吃掉。喇叭弧半径与耳翼留白各只有一处出处，**严禁在布局、形状、描边、裁剪任一处自行书写** **`hasPhysicalNotch ? TOP_EAR : 0`** **或另立同义常量**，否则判定会各自漂移；

  - **内容在槽内撑满并贴可见外沿，严禁居中**：耳翼空间宝贵，内容须占满槽位、把留白集中到靠刘海一侧；居中会在内容两侧各摊一大块空白，属于浪费空间。槽位几何由 `IslandLayoutEngine` 定夺，槽内排布由支持层（`PluginLiveSurface` / `IslandHostView`）统一施加；插件指示器与耳翼声明只准返回固有尺寸内容，**严禁**在插件内声明槽内对齐或撑满宽度——内层一旦撑满就会吃掉整个槽位，外层排布随即失效。**注意区分两层契约**：需要一致的是槽位的两段留白，而不是内容到两侧的距离（后者随内容宽度变化，强求相等只会逼出居中浪费）。

- **外接平直显示器 (`hasPhysicalNotch == false`)**：

  - 平直屏无硬件死区，折叠常态下 `compactIslandWidth == 0.0` 且 `physicalNotchRect == .zero`；

  - 常态下 100% 隐形且鼠标完全穿透，不制造视觉污染；

  - **唤出通路为纯悬停、屏上不产出任何可见目标**：唤出区启用时，光标进入顶部中央受限唤出区（跨度常量见 `NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN`）即原位平滑唤出展开，光标离开即平滑淡退收起。平直屏属**零占用、零几何耦合**屏——除展开态自身的画幅外，不渲染任何唤出提示物、不留任何常驻或瞬现的贴顶装饰。**严禁**为「让用户看得见」而在平直屏常态造出任何可见形体：那既属工具对空屏的视觉污染，又会把形体的形变/透明度接进底座弹簧动画，在唤出区边界附近表现为反复闪烁；

  - **唤出区是唯一的「能不能唤出」判据，它与是否有可见提示物无关**：唤出区启用时悬停即展开（光标是唯一的悬停意图所有者，见 3.2 I6）；唤出区关闭（`UserSettings.enableExternalHotZone == false`）意味着该屏**有意**不响应顶部唤出，屏上不留半个残影，兜底通路恒为该屏托盘菜单（见 3.2 I1）。

### 3.2 交互防抖、时序与唤出/收起通路不变量

**术语**：本文档统一称屏幕顶部的判定区域为「唤出区」；代码中该区域仍以 `HotZone` 命名（`NotchGeometry.isPointInTopHotZone` / `NotchGeometry.topEdgeHotZoneThreshold`），二者同指一物。

- **I1 唤出通路不得被单个开关取消**：

  - 「悬停唤出」**不是可关闭的总开关**。原「碰顶自动展开」（`UserSettings.enableHoverToExpand`）已随本次交互模型改造删除，并在解码处登记为「已废弃并忽略」（登记处：`UserSettings.DeprecatedCodingKeys`）。它一关，常规唤出通路即失效，而平直屏并无天然可点目标，屏幕随即退化为只能靠托盘菜单救的砖——这正是它不该存在的根本理由。默认行为即「悬停 + 点击」混合通路；平直屏因常态无任何可见目标，实际生效的是其中的**悬停**通路（兜底托盘菜单）；

  - 平直屏唤出区启用时，悬停顶边唤出区即唤出（光标是唯一悬停意图所有者，判定区域见 3.2 I6）。平直屏屏上**不产出可见目标**（见 3.1）——「可见目标」从不构成唤出通路的必要条件，可发现性由「悬停顶边即响应」这一即时反馈承担；**严禁**为了让用户「看得见」而给平直屏常态强加任何可见形体（例如唤出接线），那属于对空屏的视觉污染；

  - 平直屏唤出区（`UserSettings.enableExternalHotZone`）是该屏**全部**顶部唤出通路的总闸，只此一个。**严禁再拆出「只关悬停不关区域」的独立开关**——那正是砖化组合的来源（区域开着、毫无反应、又无可见目标）；

  - 任何设置组合下，本屏都必须至少保留一条可发现的通路；跨屏兜底恒为托盘菜单。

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

  - **应用不在前台时的移动采样**：全局监视器收不到落在未激活面板上的移动。辅助功能已授权时，`InteractionMonitor` 用只听不改的事件钩补这一段 `mouseMoved`；应用已在前台时不与本地监视重复采样。`IslandPanel` 使用 `.nonactivatingPanel`，点击岛体不激活应用。悬停与点击展开不得 `makeKey()`。`canBecomeKey` 仅当本屏已被登记为持键屏时为真。点启动器搜索框、启动器热键、以及设置页录制快捷键才走 `IslandWindowCoordinator.requestKeyboard(on:)`。收起、离开搜索、结束录制时 `resignKeyboard()`。录制中的按键由 `PluginRegistry.consumeShortcutCapture` 处理：Esc 取消录制，不收起岛体；

  - **点击展开后的短窗口**：点击展开后、尚未确认光标在岛内之前，忽略尚未确认的悬停离开。已经确认在岛内的离开仍收起。窗口时长是 `FluidTheme.Timing.CLICK_EXPAND_SETTLE`。同一次点击不得连着展开又收起，间隔是 `FluidTheme.Timing.CLICK_TOGGLE_COALESCE`。

- **唤出区深度按屏形态分立**：光标距离屏幕顶边缘小于等于阈值即判定进入唤出区，阈值唯一出处为 `NotchGeometry.topEdgeHotZoneThreshold(hasPhysicalNotch:externalHotZoneDepth:)`——刘海屏取**固定浅阈值**（紧凑胶囊常态可见可悬停，唤出区仅作补位），平直外接屏取**偏好驱动的深阈值**（常态完全隐退、屏上无任何可见目标，顶边唤出区是唯一唤出通路），其默认值对标估算物理刘海高（`NotchGeometry.ESTIMATED_PHYSICAL_NOTCH_HEIGHT`），并随偏好 `UserSettings.externalHotZoneDepth` 可调；**二者严禁合并为同一常量**，否则外接屏唤出会因判定带过窄而退化成「盲戳一片看不见的极窄区域」；平直屏热区宽度与高度两组参数（`externalHotZoneSpan` / `externalHotZoneDepth`）各自独立可调，最小档位以「等效紧凑胶囊」占地为下限语义（见 `SettingsLimits` 与 0 章单一来源纪律），确保悬停命中带与内建屏一致；

- **悬停意图唯一所有者**：悬停的进入与离开判定**只由** **`InteractionMonitor`** **作出**，判定区域 = 本屏灵动岛胶囊交互矩形（`IslandLayoutEngine.capsuleScreenRect`）∪ 顶边缘唤出区。视图层严禁再自行判定 hover（如 SwiftUI `onHover`）。两个判定源会让各自的可撤销未决定时器互相抵消——视图层刚请求展开，监控层的下一条鼠标事件就把它撤销，表现为「只能点击唤出」。该缺陷属 2.1 单一真实来源被破坏，**是应用层缺陷而非 macOS 机制限制**；

- **移入意图识别防抖**：悬停响应延迟默认值派生自常量 `FluidTheme.Timing.HOVER_EXPAND_DELAY`，运行时以用户设置 `UserSettings.hoverExpandDelayMs` 为准，光标快速划过顶部不触发展开；

- **移出离开缓冲**：离开灵动岛后保留宽限缓冲（默认值派生自常量 `FluidTheme.Timing.COLLAPSE_DELAY`，运行时以 `UserSettings.collapseDelayMs` 为准），防止轻微滑出误收起；光标仍在判定区域内时必须撤销该宽限（`cancelPendingCollapse`）；

- **展开态内容入场次序**：主槽位内容必须被胶囊轮廓裁剪（裁剪形状与底座同取一个 `NotchShape` 轮廓），且入场曲线与胶囊形变**同源并带次序延迟**（常量见 `FluidTheme.Animation.EXPANDED_CONTENT_REVEAL` 与 `FluidTheme.Timing.EXPANDED_CONTENT_REVEAL_DELAY`）。严禁改用比形变更快的曲线（如 `SMOOTH_EASE`），否则内容会在岛体尚未长出时就位并溢出轮廓，呈现为「内容先于灵动岛出现」；

- **冷启动流体唤醒微延迟**：视口就绪到启动展翅动画的等待时长由常量 `FluidTheme.Timing.WAKEUP_ANIMATION_DELAY` 唯一定义；

- **50Hz 节流熔断**：`InteractionMonitor` 对**移动采样**按节流间隔（常量见 `FluidTheme.Timing.MOUSE_THROTTLE_INTERVAL`）熔断，视口底沿（`IslandLayoutEngine.viewportFrame`）之下不做无谓的距离计算，确保空闲时 0 CPU 占用（点击与键盘事件不受节流约束，见 I6）。熔断阈值**必须**取自几何（岛体恒属吸顶常驻视口），**严禁**改用屏幕高度比例：展开面板高度可远超任何比例带，会把面板下半部误判为「移出」而触发收起，使下半屏控件不可操作。

### 3.3 内嵌设置面板结构与偏好治理

- **与插件实况同构接入**：设置面板不享有任何特殊通路，经 `SettingsIslandSurface` 实现 `IslandSurface` 契约接入三个槽位（详见 2.13）；返回按钮等面板自有 chrome 属该面板的槽位内容，不得回流到宿主呈现层；

- **双层结构与职责边界**：页面层（`Settings/Pages`）只负责组合分组卡片与控件，组件层（`Settings/Components`）统一承载卡片容器、行容器、数值步进与权限状态行的视觉契约；页面层严禁自行重写卡片背景、圆角、行距或文字层级；

- **视觉度量唯一出处**：内嵌设置面板的一切字号、透明度、圆角与内距一律引用 `FluidTheme.Panel` 具名常量（该命名空间即「岛内面板通用视觉度量」，支持层的空态引导视图与设置面板共用同一出处）；控件取值边界与步进一律引用 `SettingsLimits` 具名常量。页面层与组件层严禁出现**未具名**的数值字面量；确属单文件独用的行为参数（如重置确认的等待时长）可在该文件内声明为文件级私有具名常量，不必强行收口到公共常量命名空间；

- **偏好 schema 演进纪律（2.4 的唯一边界性例外）**：`UserSettings` 每新增字段，必须同步在逐字段容错解码中登记，使旧版本持久化载荷中缺失的字段回落至各自默认值，确保用户既有偏好不因新增字段而被整体清空。**反向义务同样成立**：每删除一个字段，必须在该处显式登记为「已废弃并忽略」（如 `UserSettings.DeprecatedCodingKeys` 对 `enableHoverToExpand` 的登记），既不留无出处的字段，也不让旧载荷里的多余键造成解码失败——一旦解码失败，整份偏好会被静默清空。该例外的适用边界**严格限于持久化格式的跨版本差异**——它处理的是「数据版本低于代码版本」这一客观事实，而非某处数据异常；严禁以此为由替运行时数据不可解、几何测量失败或架构缺陷开脱，那些场景 2.4 的 Fail-Fast 依旧完全生效；

- **设置项覆盖常量的派生纪律**：任何由偏好驱动的可调量，其默认值必须派生自既有具名常量（如 `UserSettings.externalHotZoneSpan` 派生自 `NotchGeometry.EXTERNAL_CENTER_HOT_ZONE_SPAN`），严禁将常量本身改写为可变字段；

- **插件启用状态归属**：插件启用与停用由 `UserSettings.disabledPluginIDs` 单一持久化，`PluginRegistry` 仅据此过滤激活仲裁；全部插件停用时激活插件 Fail-Fast 返回 nil，宿主以空态引导卡片承载，严禁伪造兜底面孔；

- **重置偏好的视口内闭环**：恢复默认设置须经面板内两段式确认并设超时自动解除，严禁以独立模态窗口承载确认交互（坚守 2.10 单一视口闭环不变量）；

- **禁用必须真实生效并标注适用范围**：不适用于当前环境的偏好项，除整行置灰外必须对控件施加真实 `.disabled`——仅置灰外观而控件仍可操作，等于伪造一个不生效的偏好。凡只在特定屏幕形态下生效的项（如外接平直屏顶部热区及其跨度），须在行内以副说明标注适用范围，适用与否一律由本屏 `NotchGeometry.hasPhysicalNotch` 判定，严禁跨屏借用，几何缺失一律按「不适用」处理而非猜测为适用（坚守 2.1 / 2.4）。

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
  4. 生成产物：`build/CanopyDeck.app`。

- **版本只在发布时动**。`scripts/build_app.sh` 的 `APP_VERSION`（营销版本，写入 `CFBundleShortVersionString`）只在一次可安装交付时修改，并打同名 git 标签（允许 `v` 前缀）。日常提交不改。补丁位用于已发布版本上的缺陷修复，次版本用于一次新的可安装交付，主版本留到对外稳定之后。插件 SPI 的 `apiVersion` 不随 `APP_VERSION` 变动；

- **构建号与营销版本脱钩**。`APP_BUILD_VERSION`（写入 `CFBundleVersion`）是单调递增的整数。每次打出要留存的可安装包时加一，禁止回退，禁止为了对齐次版本而改写；

- **未发布的包必须能被看出来**。HEAD 不是与 `APP_VERSION` 一致的干净标签时，脚本写入 `CanopyDeckSourceRevision`。`AppVersion.fullDescription` 在构建号后附 `dev`；`AppVersion.menuTitle` 仍只显示营销版本。

### 4.4 运行验证

```bash
open build/CanopyDeck.app
```

- 确认后台常驻进程正常启动；

- 确认状态栏出现品牌 Logo 单色模板托盘图标（自适应深浅色外观，来源唯一住处见 `StatusItemIcon`）；

- 确认托盘菜单「设置…」直接展开并切换至灵动岛内嵌设置面板，且时序/热区/登录启动改动即时生效；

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

***

> **致 Agent 协作备忘**：重要改动先给方案（说明涉及文件、改动内容与理由），进入等待状态，获用户明确确认指令后再执行；方案设计坚守 Fail-Fast 原则与单一真实来源，切忌自行揣测假设。


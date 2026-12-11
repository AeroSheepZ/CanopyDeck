import Foundation
import AppKit
import SwiftUI
import Combine

/// 多显示器视口调度中心
@MainActor
public final class IslandWindowCoordinator {
    public static let shared = IslandWindowCoordinator()
    
    /// 按 displayID 隔离的面板字典
    private var panelsByDisplay: [CGDirectDisplayID: IslandPanel] = [:]
    /// 按 displayID 隔离的状态机字典
    private var machinesByDisplay: [CGDirectDisplayID: IslandStateMachine] = [:]
    /// 允许成为 key window 的那块屏。悬停展开不写这里
    private var keyboardDisplayID: CGDirectDisplayID?
    /// 正在拖文件。新出现的岛也要落在拖放影像下面。
    private var acceptingFileDrag = false
    /// 系统分享面板开着。这段时间岛不能盖回去。
    private var presentingShare = false
    /// 紧凑时，这个屏幕坐标要不要由窗口接住拖放。刘海外壳装上。
    var claimsCompactDrag: ((NSPoint) -> Bool)?
    /// 紧凑时放下的文件。返回假表示没人接住。展开后的投放仍由页面自己接。
    var receiveCompactDrop: (([URL]) -> Bool)?
    
    private let screenManager: ScreenManager
    private let interactionMonitor: InteractionMonitor
    
    private var cancellables = Set<AnyCancellable>()
    
    /// 依赖注入构造器（nil 时取全局单例，测试可注入替身；默认实参表达式非隔离域，故在隔离体内解析）
    init(
        screenManager: ScreenManager? = nil,
        interactionMonitor: InteractionMonitor? = nil
    ) {
        self.screenManager = screenManager ?? .shared
        self.interactionMonitor = interactionMonitor ?? .shared
        
        NotificationCenter.default.publisher(for: .canopyGeometryChanged)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reconcilePanels()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .canopyDeckAppearanceDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyAppearancePreference()
            }
            .store(in: &cancellables)
    }

    /// 各屏岛面板保持深色。界面外观变了也不跟着换。不改 `NSApp.appearance`。
    private func applyAppearancePreference() {
        for panel in panelsByDisplay.values {
            panel.appearance = IslandPanel.appearanceLock
        }
    }
    
    /// 获取指定屏幕的状态机
    public func stateMachine(for displayID: CGDirectDisplayID) -> IslandStateMachine? {
        return machinesByDisplay[displayID]
    }
    
    /// 获取当前目标屏幕的 displayID（优先取光标当前所在屏幕，未命中取首屏，Fail-Fast 保证）
    public var currentTargetDisplayID: CGDirectDisplayID {
        let mouseLocation = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSPointInRect(mouseLocation, $0.frame) }) {
            return screen.displayID
        }
        if let primaryID = screenManager.allGeometries.first?.displayID {
            return primaryID
        }
        fatalError("CanopyDeck: 严重底层硬件拓扑异常，当前无法定位任何可用显示器")
    }
    
    /// 展开指定屏幕（或当前光标所在屏幕）的灵动岛并直达指定插槽填充者
    ///
    /// 本调度中心不认识任何具体面板身份：面板标识由调用方（面板自身所在模块）提供。
    public func showSurface(_ id: IslandSurfaceID, on targetDisplayID: CGDirectDisplayID? = nil) {
        let displayID = targetDisplayID ?? currentTargetDisplayID
        guard let machine = machinesByDisplay[displayID] else { return }
        machine.showSurface(id)
    }
    
    /// 获取指定屏幕的视口面板（框架内部使用）
    func panel(for displayID: CGDirectDisplayID) -> IslandPanel? {
        return panelsByDisplay[displayID]
    }

    /// 这块屏当前是否允许成为 key window
    func allowsKey(for displayID: CGDirectDisplayID) -> Bool {
        keyboardDisplayID == displayID
    }

    /// 岛面板点中可编辑文本或网页时调用。会激活应用并让该屏面板成为 key window
    func requestKeyboard(on displayID: CGDirectDisplayID) {
        keyboardDisplayID = displayID
        NSApp.activate()
        panelsByDisplay[displayID]?.makeKey()
    }

    /// 收起、离开搜索或结束录制时交还键盘
    func resignKeyboard() {
        if let displayID = keyboardDisplayID {
            panelsByDisplay[displayID]?.resignKey()
        }
        keyboardDisplayID = nil
    }

    /// 只交还这一块屏持有的键盘。另一块屏正在输入时不动。
    func resignKeyboard(on displayID: CGDirectDisplayID) {
        guard keyboardDisplayID == displayID else { return }
        resignKeyboard()
    }
    
    /// 启动视口管理
    public func start() {
        reconcilePanels()
        interactionMonitor.start()
    }

    /// 刘海外壳停用：先停监听并摘掉登记，等菜单跟踪结束后再关窗口。
    ///
    /// 关刘海发生在状态项菜单的点击里。当场 `close()` 会在这次事件的自动释放池里
    /// 释放仍被系统使用的窗口，池子结束时进程退出。
    public func stop() {
        interactionMonitor.stop()
        resignKeyboard()
        let panels = Array(panelsByDisplay.values)
        panelsByDisplay.removeAll()
        machinesByDisplay.removeAll()
        let shutdown = PanelShutdown(panels)
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue) {
            MainActor.assumeIsolated {
                shutdown.close()
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    /// 在光标所在屏上展开一行轻提示。
    public func showToast() {
        showSurface(.pluginToast)
    }

    /// 当前拓扑里是否有物理刘海屏。平直屏不建岛。
    public var hasNotchScreen: Bool {
        screenManager.allGeometries.contains(where: \.hasPhysicalNotch)
    }

    /// 这块屏有物理刘海时，把暂存架展开到主槽。没有岛就拒绝，调用方改走命令面板。
    /// 主槽本来就是展开的暂存架时，`openedByThisDrag` 为假，离开不收起。
    func presentShelfDrop(at screenPoint: NSPoint) -> ShelfApproach.NotchShelfAdmission {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(screenPoint) }) else {
            return .declined
        }
        let displayID = screen.displayID
        guard let geometry = screenManager.geometry(for: displayID),
              geometry.hasPhysicalNotch,
              let machine = machinesByDisplay[displayID] else {
            return .declined
        }
        let alreadyExpandedShelf = machine.currentState.isExpanded && machine.activeSurfaceID == .shelf
        let admission = ShelfApproach.NotchShelfAdmission.make(
            canPresent: true,
            alreadyExpandedShelf: alreadyExpandedShelf
        )
        machine.holdsShelfDrop = true
        machine.showSurface(.shelf)
        return admission
    }

    /// 文件已经放进暂存架。之后按平常的离开和点击收起，不再被拖放按住。
    func releaseShelfDropHold() {
        for machine in machinesByDisplay.values {
            machine.holdsShelfDrop = false
        }
    }

    /// 放弃的拖放只收这次按住的岛。外壳停用才连已经放下、留在主槽的暂存架一起收。
    nonisolated static func shouldCollapseShelf(
        holdsShelfDrop: Bool,
        surfaceIsShelf: Bool,
        includeSettled: Bool
    ) -> Bool {
        holdsShelfDrop || (includeSettled && surfaceIsShelf)
    }

    /// 拖放离开且没有放下。只收这次按住的暂存架，不收别的屏上已经开着的，也不收提示。
    func collapseShelfDrop(includeSettled: Bool = false) {
        for machine in machinesByDisplay.values where Self.shouldCollapseShelf(
            holdsShelfDrop: machine.holdsShelfDrop,
            surfaceIsShelf: machine.activeSurfaceID == .shelf,
            includeSettled: includeSettled
        ) {
            machine.collapseNow()
        }
    }

    /// 收起所有已经展开的岛。一行提示结束时调用，避免留着空的展开页。
    public func collapseExpandedIslands() {
        for machine in machinesByDisplay.values where machine.currentState.isExpanded {
            machine.collapseExplicitly()
        }
    }

    /// 挡住悬停展开。命令面板接管工具页之后，刘海外壳启动时把它设上。
    public func setHoverExpandSuspended(_ suspended: Bool) {
        for machine in machinesByDisplay.values {
            machine.suspendHoverExpand = suspended
            if suspended {
                machine.cancelPendingExpand()
            }
        }
    }

    /// 是否已有一块刘海处于展开。拖放展开用它判断这次是不是自己打开的。
    public var hasExpandedIsland: Bool {
        machinesByDisplay.values.contains { $0.currentState.isExpanded }
    }

    /// 拖放进行时把岛降到拖放影像下面。松手后由 `endFileDrag` 恢复。分享开着时不动层级。
    func beginFileDrag() {
        acceptingFileDrag = true
        guard !presentingShare else { return }
        applyPanelLevel()
        for panel in panelsByDisplay.values {
            panel.orderFrontRegardless()
        }
    }

    /// 拖放结束。分享还开着就保持低层级。
    func endFileDrag() {
        acceptingFileDrag = false
        guard !presentingShare else { return }
        applyPanelLevel()
    }

    /// 弹出系统分享前把岛降到分享窗口下面。
    func beginSharePresentation() {
        presentingShare = true
        applyPanelLevel()
    }

    /// 分享面板关闭后恢复。拖放还没结束就回到拖放层级。
    func endSharePresentation() {
        presentingShare = false
        applyPanelLevel()
    }

    private func applyPanelLevel() {
        let level: NSWindow.Level
        if presentingShare {
            level = IslandPanel.sharingLevel
        } else if acceptingFileDrag {
            level = IslandPanel.fileDragLevel
        } else {
            level = IslandPanel.restingLevel
        }
        for panel in panelsByDisplay.values {
            panel.level = level
        }
    }

    /// 对账已连接显示器的面板生命周期
    public func reconcilePanels() {
        let notchGeometries = screenManager.allGeometries.filter(\.hasPhysicalNotch)
        let activeIDs = Set(notchGeometries.map(\.displayID))
        
        // 1. 卸载已拔出的显示器面板
        for displayID in Array(panelsByDisplay.keys) {
            if !activeIDs.contains(displayID) {
                // 状态机先于面板卸载：被拔屏若处于展开态，必须补报一次收起——否则全平台展开
                // 引用计数（PluginRegistry.expandedScreenCount）永久泄漏，1→0 永不可达，
                // 插件 onCollapse 永不派发（违反 2.8 能耗闭环），且后续展开 0→1 也不再触发 onExpand。
                // 面板销毁不会推动 SwiftUI onChange，故此处是这条路径的唯一补报点。
                machinesByDisplay.removeValue(forKey: displayID)
                if let panel = panelsByDisplay.removeValue(forKey: displayID) {
                    panel.orderOut(nil)
                    panel.close()
                }
            }
        }
        
        // 2. 只为物理刘海屏创建或更新面板。平直屏不建岛。
        for geom in notchGeometries {
            let displayID = geom.displayID
            let machine = machinesByDisplay[displayID] ?? {
                let m = IslandStateMachine(displayID: displayID)
                machinesByDisplay[displayID] = m
                return m
            }()
            if machine.onClickExpandSettled == nil {
                machine.onClickExpandSettled = {
                    InteractionMonitor.shared.reevaluateHover()
                }
            }
            
            if let existingPanel = panelsByDisplay[displayID] {
                updatePanelFrame(existingPanel, for: geom)
            } else {
                let newPanel = createPanel(for: geom, machine: machine)
                panelsByDisplay[displayID] = newPanel
                newPanel.orderFrontRegardless()
            }
        }
    }
    
    /// 创建单个屏幕的吸顶面板
    private func createPanel(for geometry: NotchGeometry, machine: IslandStateMachine) -> IslandPanel {
        let frame = calculateViewportFrame(for: geometry)
        let panel = IslandPanel(contentRect: frame, displayID: geometry.displayID)
        if presentingShare {
            panel.level = IslandPanel.sharingLevel
        } else if acceptingFileDrag {
            panel.level = IslandPanel.fileDragLevel
        }
        
        let rootView = IslandHostView(displayID: geometry.displayID, stateMachine: machine)
        let hostingView = IslandHostingView(rootView: rootView, displayID: geometry.displayID)
        hostingView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.autoresizingMask = [.width, .height]
        
        panel.contentView = hostingView
        panel.setFrame(frame, display: true)
        panel.appearance = IslandPanel.appearanceLock
        return panel
    }
    
    /// 更新已有面板的尺寸位置
    private func updatePanelFrame(_ panel: IslandPanel, for geometry: NotchGeometry) {
        let frame = calculateViewportFrame(for: geometry)
        panel.setFrame(frame, display: true)
    }
    
    /// 计算吸顶视口的物理 Frame（保持固定充裕空间，内部由 SwiftUI 形变）
    /// 视口 Frame 是布局事实，唯一出处为 IslandLayoutEngine（渲染、Hit-Test 与悬停感知共同消费）
    private func calculateViewportFrame(for geometry: NotchGeometry) -> NSRect {
        return IslandLayoutEngine.viewportFrame(for: geometry)
    }
}

/// 把要关闭的岛面板带出菜单跟踪的事件。close 必须发生在默认 RunLoop 模式。
private final class PanelShutdown: @unchecked Sendable {
    private let panels: [IslandPanel]

    init(_ panels: [IslandPanel]) {
        self.panels = panels
    }

    @MainActor
    func close() {
        for panel in panels {
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
        }
    }
}

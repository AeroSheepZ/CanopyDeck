import Foundation
import AppKit
import SwiftUI
import Observation

/// 专为 CanopyDeck 定制的高精度 Hit-Test 宿主视图
/// 胶囊外的所有透明空白区域一律返回 nil，100% 物理穿透到底层应用（Chrome, Safari 等）
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    
    private let displayID: CGDirectDisplayID
    /// 有效交互矩形缓存：hitTest 是 AppKit 高频调用的热点路径，命中时直接返回缓存，
    /// 避免每次重复解析几何 / 状态机 / 插槽填充者并重算布局。
    /// 缓存失效点只有两类：①任一几何 / 状态 / 偏好可观察依赖变更（观察追踪递归重挂）；
    /// ②视图自身 Frame 或 Bounds 变化（吸顶视口尺寸理论恒稳，仍做防御性失效）。
    private var cachedIslandBounds: NSRect?
    
    init(rootView: Content, displayID: CGDirectDisplayID) {
        self.displayID = displayID
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL, .URL, .string])
        registerBoundsInvalidation()
    }
    
    required init(rootView: Content) {
        fatalError("IslandHostingView 必须经 init(rootView:displayID:) 显式绑定屏幕")
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("不支持从归档解码")
    }
    
    override func setFrameSize(_ newSize: NSSize) {
        cachedIslandBounds = nil
        super.setFrameSize(newSize)
    }
    
    /// 应用不在前台时，第一次点击也要交给岛体。否则这一下只被用来尝试激活，展开手势接不到。
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
    
    override func hitTest(_ point: NSPoint) -> NSView? {
        // 盖住面板的那一块让开。否则投放落在胶囊上会被岛拒绝，到不了暂存架。
        if let screenPoint = screenPoint(fromLocal: point), yieldsToPalette(screenPoint) {
            return nil
        }
        if let screenPoint = screenPoint(fromLocal: point),
           claimsCompactDrag(at: screenPoint),
           !isExpanded {
            return self
        }
        let islandBounds = currentIslandBounds
        guard !islandBounds.isEmpty else {
            return nil
        }
        
        // 严格限制在胶囊有效像素区内，区外 100% 物理穿透底层应用
        guard islandBounds.contains(point) else {
            return nil
        }
        
        return super.hitTest(point)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isExpanded { return super.draggingEntered(sender) }
        return dragOperation(for: sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if isExpanded { return super.draggingUpdated(sender) }
        return dragOperation(for: sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if isExpanded { return super.performDragOperation(sender) }
        let point = convert(sender.draggingLocation, from: nil)
        guard acceptsShelfDrop(at: point) else { return false }
        guard let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty else {
            return false
        }
        return MainActor.assumeIsolated {
            IslandWindowCoordinator.shared.receiveCompactDrop?(urls) ?? false
        }
    }

    /// 紧凑时由窗口接住拖放。展开后交回页面自己的投放区域。
    private func dragOperation(for sender: NSDraggingInfo) -> NSDragOperation {
        if isExpanded { return [] }
        let point = convert(sender.draggingLocation, from: nil)
        return acceptsShelfDrop(at: point) ? .copy : []
    }

    /// 没有接收者时不接拖放。刘海不接文件，顶部正中交给命令面板。
    private func acceptsShelfDrop(at point: NSPoint) -> Bool {
        let armed = MainActor.assumeIsolated {
            IslandWindowCoordinator.shared.receiveCompactDrop != nil
        }
        guard armed else { return false }
        if let screenPoint = screenPoint(fromLocal: point), claimsCompactDrag(at: screenPoint), !isExpanded {
            return true
        }
        return currentIslandBounds.contains(point)
    }

    private func yieldsToPalette(_ screenPoint: NSPoint) -> Bool {
        MainActor.assumeIsolated {
            PaletteOcclusion.hitYields(
                paletteVisible: MessageCenter.shared.paletteVisible,
                frame: MessageCenter.shared.paletteFrame,
                screenPoint: screenPoint
            )
        }
    }

    private func claimsCompactDrag(at screenPoint: NSPoint) -> Bool {
        MainActor.assumeIsolated {
            IslandWindowCoordinator.shared.claimsCompactDrag?(screenPoint) ?? false
        }
    }

    private var isExpanded: Bool {
        IslandWindowCoordinator.shared.stateMachine(for: displayID)?.currentState.isExpanded ?? false
    }

    private func screenPoint(fromLocal point: NSPoint) -> NSPoint? {
        guard let window else { return nil }
        let inWindow = convert(point, to: nil)
        return window.convertToScreen(NSRect(origin: inWindow, size: .zero)).origin
    }
    
    /// 计算当前在本地视图坐标系内的有效灵动岛胶囊区域（布局由 IslandLayoutEngine 统一驱动）
    ///
    /// 展开画幅取自当前插槽填充者契约，命中测试层**不得识别任何具体面板身份**：
    /// 它只需问「当前谁在填充槽位、要多大画幅」，与面板是什么无关。
    private var currentIslandBounds: NSRect {
        if let cached = cachedIslandBounds {
            return cached
        }
        guard let geom = ScreenManager.shared.geometry(for: displayID),
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let surface = IslandSurfaceResolver.shared.surface(for: machine.activeSurfaceID) else {
            cachedIslandBounds = .zero
            return .zero
        }
        
        let wingVisibility = surface.compactWingVisibility(settings: SettingsStore.shared.settings)
        let sneak = MainActor.assumeIsolated {
            MessageSneak.input(
                isExpanded: machine.currentState.isExpanded,
                isAwakened: machine.isAwakened,
                geometry: geom,
                showsLeadingWingContent: wingVisibility.leading,
                showsTrailingWingContent: wingVisibility.trailing
            )
        }
        let layout = IslandLayoutEngine.layout(
            geometry: geom,
            state: machine.currentState,
            expandedSize: surface.preferredExpandedSize,
            isAwakened: machine.isAwakened,
            showsLeadingWingContent: wingVisibility.leading,
            showsTrailingWingContent: wingVisibility.trailing,
            showsPrompt: sneak.shows,
            promptTrailingSpan: sneak.trailingSpan,
            promptExtraHeight: sneak.extraHeight
        )
        // 平直外接屏未展开常态严格归零，100% 物理穿透
        let bounds = layout.interactiveRect(inViewportSize: self.bounds.size)
        cachedIslandBounds = bounds
        return bounds
    }
    
    // MARK: - 缓存失效（@Observable 观察追踪）
    
    /// 注册缓存失效钩子：镜像 `currentIslandBounds` 的全部取值路径，任一可观察依赖变更即清空缓存。
    ///
    /// `withObservationTracking` 是一次性注册——onChange 触发后必须递归重挂，缓存才能持续失效。
    /// apply 闭包在注册当下同步于主线程执行（视图初始化必在主线程），故可用 `assumeIsolated` 直读
    /// 主线程隔离的单例与状态机；onChange 经 `Task { @MainActor }` 切回隔离域。
    private func registerBoundsInvalidation() {
        withObservationTracking {
            MainActor.assumeIsolated { [weak self] in
                self?.trackBoundsDependencies()
            }
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.cachedIslandBounds = nil
                self.registerBoundsInvalidation()
            }
        }
    }
    
    /// 与 `currentIslandBounds` 同源的依赖追踪：在此访问到的 @Observable 属性即缓存依赖集合
    private func trackBoundsDependencies() {
        guard let geom = ScreenManager.shared.geometry(for: displayID),
              let machine = IslandWindowCoordinator.shared.stateMachine(for: displayID),
              let surface = IslandSurfaceResolver.shared.surface(for: machine.activeSurfaceID) else {
            return
        }
        // 几何 / 状态 / 偏好 / 内容存在性 / 激活插件全部可观察依赖（属性读取即注册追踪，结果本身无需使用）
        _ = geom.hasPhysicalNotch
        _ = machine.currentState
        _ = machine.isAwakened
        _ = machine.activeSurfaceID
        _ = surface.preferredExpandedSize
        let settings = SettingsStore.shared.settings
        _ = settings.showWingContent
        _ = settings.showLeadingWingContent
        _ = settings.showTrailingWingContent
        _ = surface.hasCompactLeadingContent
        _ = surface.hasCompactTrailingContent
        MainActor.assumeIsolated {
            _ = MessageCenter.shared.prompts
            _ = MessageCenter.shared.deckVisible
            _ = MessageCenter.shared.paletteVisible
        }
    }
}

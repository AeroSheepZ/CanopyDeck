import SwiftUI
import CanopyDeckKit

enum ToolReorderMetrics {
    static let COORDINATE_SPACE = "tools-reorder"
    static let INDICATOR_HEIGHT: CGFloat = 2
}

private struct ToolRowFramePreferenceKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// 工具页：内置工具的拖拽排序（仅限左侧手柄）、启停、偏好与快捷键。
@MainActor
struct SettingsToolsForm: View {
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var expandedPluginID: String?
    @State private var draggingPluginID: String?
    @State private var insertionIndex: Int?
    @State private var rowFrames: [String: CGRect] = [:]
    @GestureState private var isHandleGestureActive = false

    private var tools: [any CanopyPlugin] {
        _ = settingsStore.settings.pluginOrder
        return kernel.orderedPlugins().filter { !$0.isViewport && !$0.isService }
    }

    var body: some View {
        SettingsPage(title: String(localized: "工具", bundle: .module)) {
            SettingsCard(String(localized: "内置工具", bundle: .module)) {
                SettingsFootnote(text: String(localized: "拖动工具左侧手柄可调整顺序，排在前面的工具在菜单栏面板的切换条里也排在前面。", bundle: .module))
                if tools.isEmpty {
                    SettingsFootnote(text: String(localized: "没有工具", bundle: .module))
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(tools.enumerated()), id: \.element.id) { index, plugin in
                            let isDragging = draggingPluginID == plugin.id
                            let showsTopBar = shouldShowIndicator(at: index, sourceIndex: draggedSourceIndex)
                            let showsBottomBar = index == tools.count - 1
                                && shouldShowIndicator(at: tools.count, sourceIndex: draggedSourceIndex)
                            VStack(alignment: .leading, spacing: 0) {
                                if index > 0 {
                                    SettingsDivider()
                                        .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING / 2)
                                }
                                PluginSettingsCard(
                                    plugin: plugin,
                                    isExpanded: expandedPluginID == plugin.id,
                                    isDragging: isDragging,
                                    canMoveUp: index > 0,
                                    canMoveDown: index < tools.count - 1,
                                    dragHandleGesture: makeDragGesture(for: plugin.id),
                                    toggleExpanded: {
                                        expandedPluginID = expandedPluginID == plugin.id ? nil : plugin.id
                                    }
                                )
                                .padding(.vertical, FluidTheme.Panel.CARD_ROW_SPACING / 2)
                            }
                            .opacity(isDragging ? 0.55 : 1.0)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: ToolRowFramePreferenceKey.self,
                                        value: [plugin.id: proxy.frame(in: .named(ToolReorderMetrics.COORDINATE_SPACE))]
                                    )
                                }
                            }
                            .overlay(alignment: .top) {
                                if showsTopBar {
                                    dropIndicatorBar
                                        .offset(y: index > 0 ? (FluidTheme.Panel.CARD_ROW_SPACING / 2 - 0.5) : -ToolReorderMetrics.INDICATOR_HEIGHT)
                                }
                            }
                            .overlay(alignment: .bottom) {
                                if showsBottomBar {
                                    dropIndicatorBar
                                }
                            }
                        }
                    }
                    .coordinateSpace(name: ToolReorderMetrics.COORDINATE_SPACE)
                    .onPreferenceChange(ToolRowFramePreferenceKey.self) { frames in
                        rowFrames = frames
                    }
                    .onChange(of: isHandleGestureActive) { _, active in
                        if !active {
                            clearDragState()
                        }
                    }
                }
            }
        }
    }

    private var draggedSourceIndex: Int? {
        guard let draggingPluginID else { return nil }
        return tools.firstIndex { $0.id == draggingPluginID }
    }

    private var dropIndicatorBar: some View {
        Capsule()
            .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
            .frame(height: ToolReorderMetrics.INDICATOR_HEIGHT)
            .allowsHitTesting(false)
    }

    private func shouldShowIndicator(at gapIndex: Int, sourceIndex: Int?) -> Bool {
        guard let insertionIndex, let sourceIndex else { return false }
        guard insertionIndex == gapIndex else { return false }
        return gapIndex != sourceIndex && gapIndex != sourceIndex + 1
    }

    private func makeDragGesture(for pluginID: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(ToolReorderMetrics.COORDINATE_SPACE))
            .updating($isHandleGestureActive) { _, state, _ in
                state = true
            }
            .onChanged { value in
                // 拖拽期间不折叠已展开卡片，避免上方行高突变导致坐标系上跳与 rowFrames 失配。
                if draggingPluginID == nil {
                    draggingPluginID = pluginID
                }
                insertionIndex = resolvedInsertionIndex(for: value.location.y)
            }
            .onEnded { value in
                let finalGap = resolvedInsertionIndex(for: value.location.y)
                defer { clearDragState() }
                guard let sourceIndex = tools.firstIndex(where: { $0.id == pluginID }) else { return }
                guard finalGap != sourceIndex && finalGap != sourceIndex + 1 else { return }
                // Kernel.movePlugin 先移除 sourceIndex 再插入目标下标，向下拖拽需减 1 对齐视觉间隙。
                let targetIndex = finalGap > sourceIndex ? finalGap - 1 : finalGap
                kernel.movePlugin(pluginID, toIndex: targetIndex)
            }
    }

    private func resolvedInsertionIndex(for locationY: CGFloat) -> Int {
        for (index, plugin) in tools.enumerated() {
            if let frame = rowFrames[plugin.id], locationY < frame.midY {
                return index
            }
        }
        return tools.count
    }

    private func clearDragState() {
        draggingPluginID = nil
        insertionIndex = nil
    }
}

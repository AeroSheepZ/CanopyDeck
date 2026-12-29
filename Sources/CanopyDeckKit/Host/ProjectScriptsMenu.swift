import AppKit
import CanopyToolWire
import SwiftUI

/// 退出记录（异常退出与已完成）原因与日志行高亮辅助，供 L2 与 L3 共享唯一文案口径。
enum ServicePresentationHelper {
    static func exitReasonBadge(_ exit: ExitedServiceRecord) -> String {
        switch exit.exitReason {
        case .completed:
            return String(localized: "已完成 · \(exit.durationSeconds)s", bundle: .module)
        case .exitedNonZero:
            return "exit \(exit.exitCode ?? -1)"
        case .signaled:
            return "sig \(exit.signal ?? -1)"
        case .exitedUnknown:
            return String(localized: "已退出", bundle: .module)
        }
    }

    static func isErrorLogLine(_ line: String) -> Bool {
        let lowered = line.lowercased()
        return lowered.contains("error")
            || lowered.contains("fail")
            || lowered.contains("exception")
            || lowered.contains("panic")
            || lowered.contains("traceback")
            || lowered.contains("fatal")
    }

    /// 先按 UTF-8 字节上限截取前缀再交由 `TerminalTextSanitizer` 统一净化（含未闭合 CSI/OSC/ST 残片），避免扫描 256KB 单行。
    static func boundedDisplayLine(_ line: String) -> String {
        let limit = FluidTheme.Dimension.SERVICES_LOG_DISPLAY_LINE_MAX_CHARS
        let preSliceByteLimit = limit * 8
        let preSliced: String
        let wasTruncated: Bool
        if line.utf8.count > preSliceByteLimit {
            let utf8 = line.utf8
            var count = 0
            var end = utf8.startIndex
            for scalar in line.unicodeScalars {
                let bytes = scalar.utf8.count
                if count + bytes > preSliceByteLimit { break }
                count += bytes
                end = utf8.index(end, offsetBy: bytes)
            }
            preSliced = String(decoding: utf8[utf8.startIndex..<end], as: UTF8.self)
            wasTruncated = true
        } else {
            preSliced = line
            wasTruncated = false
        }
        let clean = TerminalTextSanitizer.sanitize(preSliced, collapseNewlines: true)
        if clean.count <= limit {
            return wasTruncated ? clean + "…" : clean
        }
        return String(clean.prefix(limit)) + "…"
    }
}

extension ProjectScriptCategory {
    var title: String {
        switch self {
        case .dev: return String(localized: "开发命令", bundle: .module)
        case .build: return String(localized: "打包命令", bundle: .module)
        case .check: return String(localized: "检查与测试", bundle: .module)
        case .general: return String(localized: "通用命令", bundle: .module)
        }
    }

    func sectionTitle(count: Int) -> String {
        switch self {
        case .dev: return String(localized: "开发命令 (\(count))", bundle: .module)
        case .build: return String(localized: "打包命令 (\(count))", bundle: .module)
        case .check: return String(localized: "检查与测试 (\(count))", bundle: .module)
        case .general: return String(localized: "通用命令 (\(count))", bundle: .module)
        }
    }
}

/// 统一带悬停底色与短延迟气泡提示的图标按钮，禁用态外层仍响应悬停以说明原因，避免 macOS 原生 `.help()` 延迟过长或禁用态静默。
struct HoverIconButton: View {
    enum TooltipPlacement {
        case below
        case above
        case leading
    }

    let systemName: String
    let help: String
    var spinning: Bool = false
    var disabled: Bool = false
    var active: Bool = false
    var iconFontSize: CGFloat = FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE
    var frameSize: CGFloat = FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE
    var filledBackground: Bool = false
    var tooltipPlacement: TooltipPlacement = .below
    var tooltipAlignment: HorizontalAlignment = .trailing
    let action: () -> Void

    @State private var isHovering = false
    @State private var showTooltip = false
    @State private var hoverTask: Task<Void, Never>?

    private var overlayAlignment: Alignment {
        switch (tooltipPlacement, tooltipAlignment) {
        case (.leading, _): return .trailing
        case (.below, .leading): return .topLeading
        case (.below, .trailing): return .topTrailing
        case (.below, _): return .top
        case (.above, .leading): return .bottomLeading
        case (.above, .trailing): return .bottomTrailing
        case (.above, _): return .bottom
        }
    }

    private var tooltipOffsetX: CGFloat {
        tooltipPlacement == .leading ? -(frameSize + FluidTheme.Dimension.TOOLTIP_OFFSET_Y) : 0
    }

    private var tooltipOffsetY: CGFloat {
        switch tooltipPlacement {
        case .leading: return 0
        case .below: return frameSize + FluidTheme.Dimension.TOOLTIP_OFFSET_Y
        case .above: return -(frameSize + FluidTheme.Dimension.TOOLTIP_OFFSET_Y)
        }
    }

    private var backgroundFill: Color {
        if filledBackground {
            return (isHovering && !disabled) ? FluidTheme.Surface.selected : FluidTheme.Surface.card
        }
        return (isHovering && !disabled) ? FluidTheme.Surface.action : .clear
    }

    private var foregroundColor: Color {
        if disabled { return FluidTheme.Ink.disabled }
        if active || isHovering { return FluidTheme.Ink.primary }
        return FluidTheme.Ink.secondary
    }

    var body: some View {
        Button(action: action) {
            ActiveSymbol(systemName: systemName, active: spinning)
                .font(.system(size: iconFontSize, weight: .medium))
                .foregroundStyle(foregroundColor)
                .frame(width: frameSize, height: frameSize)
                .background(
                    RoundedRectangle(
                        cornerRadius: filledBackground ? FluidTheme.Panel.CONTROL_CORNER_RADIUS : FluidTheme.Panel.INPUT_CORNER_RADIUS,
                        style: .continuous
                    )
                    .fill(backgroundFill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(disabled)
        .accessibilityLabel(help)
        .onHover { hovering in
            hoverTask?.cancel()
            isHovering = hovering
            if hovering && !help.isEmpty {
                hoverTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: FluidTheme.Dimension.TOOLTIP_HOVER_DELAY_NS)
                    guard !Task.isCancelled, isHovering else { return }
                    showTooltip = true
                }
            } else {
                showTooltip = false
            }
        }
        .onDisappear {
            hoverTask?.cancel()
            hoverTask = nil
            isHovering = false
            showTooltip = false
        }
        .overlay(alignment: overlayAlignment) {
            if showTooltip && !help.isEmpty {
                Text(help)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: FluidTheme.Dimension.TOOLTIP_MAX_WIDTH)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, FluidTheme.Dimension.TOOLTIP_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Dimension.TOOLTIP_VERTICAL_PADDING)
                    .background(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                            .fill(FluidTheme.ColorPalette.BACKGROUND)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: FluidTheme.Panel.ROW_DIVIDER_HEIGHT)
                    )
                    .offset(x: tooltipOffsetX, y: tooltipOffsetY)
                    .allowsHitTesting(false)
                    .zIndex(50)
            }
        }
    }
}

/// 项目行下方原位展开的启动命令下拉框：按开发/打包/检查/通用分组平铺，右键可设为默认命令。
struct ProjectScriptsDropdownPanel: View {
    let project: ProjectSummary
    let runningServices: [ManagedService]
    var viewModel: ServicesViewModel
    var settingsStore: SettingsStore
    var onSelect: () -> Void = {}

    private var defaultScript: String? {
        ProjectScriptClassifier.defaultScript(
            for: project,
            preferredByProject: settingsStore.settings.lastScriptByProject
        )
    }

    var body: some View {
        let runningByScript = Dictionary(
            runningServices.map { ($0.script, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let groups = ProjectScriptClassifier.grouped(for: project)
        let showHeaders = groups.count > 1

        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.SECTION_SPACING) {
                ForEach(groups, id: \.category) { group in
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        if showHeaders {
                            Text(group.category.title)
                                .font(.system(size: FluidTheme.Dimension.SERVICES_BADGE_FONT_SIZE, weight: .semibold))
                                .foregroundStyle(FluidTheme.Ink.caption)
                        }
                        FlowChipLayout(
                            horizontalSpacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING,
                            verticalSpacing: FluidTheme.Dimension.SERVICES_SCRIPT_SPACING
                        ) {
                            ForEach(group.scripts, id: \.self) { script in
                                ProjectDropdownScriptChip(
                                    project: project,
                                    script: script,
                                    running: runningByScript[script],
                                    isDefault: script == defaultScript,
                                    viewModel: viewModel,
                                    onSelect: onSelect
                                )
                            }
                        }
                    }
                }
            }
            .padding(FluidTheme.Dimension.SERVICES_DROPDOWN_PADDING + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .fill(FluidTheme.Canvas.page)
            )
            .overlay(
                RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                    .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
            )
        }
    }
}

private struct ProjectDropdownScriptChip: View {
    let project: ProjectSummary
    let script: String
    let running: ManagedService?
    let isDefault: Bool
    var viewModel: ServicesViewModel
    var onSelect: () -> Void
    @State private var isHovering = false

    var body: some View {
        let isStarting = viewModel.isStarting(projectID: project.id, script: script)
        let isBusy = running.map { viewModel.isServiceBusy($0) } ?? false
        let isDisabled = isStarting || isBusy
        let fill: Color = {
            if running != nil || isDefault {
                return (isHovering && !isDisabled) ? FluidTheme.ColorPalette.RUNNING.opacity(0.24) : FluidTheme.Surface.sageTint
            }
            return (isHovering && !isDisabled) ? FluidTheme.Surface.actionHover : FluidTheme.Surface.card
        }()
        return Button {
            if let running {
                viewModel.restartService(running)
            } else {
                viewModel.startService(project: project, script: script)
            }
            onSelect()
        } label: {
            HStack(spacing: FluidTheme.Chrome.WING_COMPACT_STATUS_SPACING) {
                if running != nil {
                    Circle()
                        .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                        .frame(width: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_SMALL_DOT_SIZE)
                    ActiveSymbol(systemName: "arrow.triangle.2.circlepath", active: isBusy)
                        .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE, weight: .semibold))
                } else {
                    ActiveSymbol(systemName: "play.fill", active: isStarting)
                        .font(.system(size: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE))
                }
                Text(script)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: (isDefault || running != nil) ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: FluidTheme.Dimension.SERVICES_SCRIPT_MAX_WIDTH, alignment: .leading)
                if isDefault && running == nil {
                    Circle()
                        .fill(FluidTheme.ColorPalette.RUNNING_STRONG)
                        .frame(width: FluidTheme.Dimension.SERVICES_DEFAULT_DOT_SIZE, height: FluidTheme.Dimension.SERVICES_DEFAULT_DOT_SIZE)
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(isDisabled ? FluidTheme.Ink.disabled : FluidTheme.Ink.primary)
            .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING + 1)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .disabled(isDisabled)
        .onHover { isHovering = $0 }
        .accessibilityLabel(isDefault ? String(localized: "\(script)（默认）", bundle: .module) : script)
        .help(running != nil
            ? String(localized: "重启 \(script)（右键可设为默认命令）", bundle: .module)
            : String(localized: "\(script)（右键可设为默认命令）", bundle: .module))
        .contextMenu {
            Button(running != nil
                ? String(localized: "重启", bundle: .module)
                : String(localized: "启动", bundle: .module)) {
                if let running {
                    viewModel.restartService(running)
                } else {
                    viewModel.startService(project: project, script: script)
                }
                onSelect()
            }
            .disabled(isDisabled)
            Button(String(localized: "设为默认命令", bundle: .module)) {
                viewModel.setDefaultScript(script, for: project)
            }
        }
    }
}

/// 与「正在运行」行对齐的紧凑右侧命令操作组：默认命令徽章 + 展开箭头 + 启动/重启图标按钮。
struct ProjectCompactRunControls: View {
    let project: ProjectSummary
    let runningServices: [ManagedService]
    var viewModel: ServicesViewModel
    var settingsStore: SettingsStore
    let isExpanded: Bool
    let onToggleExpand: () -> Void
    var onSelect: () -> Void = {}
    var tooltipPlacement: HoverIconButton.TooltipPlacement = .below

    @State private var isScriptHovering = false

    private var primaryScript: String? {
        ProjectScriptClassifier.defaultScript(
            for: project,
            preferredByProject: settingsStore.settings.lastScriptByProject
        )
    }

    var body: some View {
        let script = primaryScript
        let isStarting = script.map { viewModel.isStarting(projectID: project.id, script: $0) } ?? false
        let runningPrimary = script.flatMap { name in runningServices.first { $0.script == name } }
        let busy = runningPrimary.map { viewModel.isServiceBusy($0) } ?? false
        let primaryDisabled = isStarting || busy

        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            if let script {
                Button {
                    if let runningPrimary {
                        viewModel.restartService(runningPrimary)
                    } else {
                        viewModel.startService(project: project, script: script)
                    }
                    onSelect()
                } label: {
                    Text(script)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: FluidTheme.Dimension.SERVICES_DEFAULT_SCRIPT_MAX_WIDTH)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(primaryDisabled ? FluidTheme.Ink.disabled : FluidTheme.Ink.primary)
                        .padding(.horizontal, FluidTheme.Panel.ACTION_HORIZONTAL_PADDING)
                        .padding(.vertical, FluidTheme.Panel.ACTION_VERTICAL_PADDING)
                        .background(
                            RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous)
                                .fill(
                                    runningPrimary != nil
                                        ? ((isScriptHovering && !primaryDisabled) ? FluidTheme.ColorPalette.RUNNING.opacity(0.24) : FluidTheme.Surface.sageTint)
                                        : ((isScriptHovering && !primaryDisabled) ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
                                )
                        )
                }
                .buttonStyle(PressButtonStyle())
                .disabled(primaryDisabled)
                .onHover { isScriptHovering = $0 }
                .accessibilityLabel(runningPrimary != nil
                    ? String(localized: "重启 \(script)", bundle: .module)
                    : String(localized: "\(script)（默认）", bundle: .module))
                .help(runningPrimary != nil
                    ? String(localized: "重启 \(script)（右键可设为默认命令）", bundle: .module)
                    : String(localized: "\(script)（右键可设为默认命令）", bundle: .module))
                .contextMenu {
                    Button(runningPrimary != nil
                        ? String(localized: "重启", bundle: .module)
                        : String(localized: "启动", bundle: .module)) {
                        if let runningPrimary {
                            viewModel.restartService(runningPrimary)
                        } else {
                            viewModel.startService(project: project, script: script)
                        }
                        onSelect()
                    }
                    .disabled(primaryDisabled)
                    Button(String(localized: "设为默认命令", bundle: .module)) {
                        viewModel.setDefaultScript(script, for: project)
                    }
                }
            }

            if !project.scripts.isEmpty {
                HoverIconButton(
                    systemName: isExpanded ? "chevron.up" : "chevron.down",
                    help: isExpanded ? String(localized: "收起命令", bundle: .module) : String(localized: "展开命令", bundle: .module),
                    active: isExpanded,
                    iconFontSize: FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE,
                    frameSize: FluidTheme.Dimension.SERVICES_INLINE_ICON_SIZE - 2,
                    tooltipPlacement: tooltipPlacement,
                    action: onToggleExpand
                )
            }

            if let script {
                HoverIconButton(
                    systemName: runningPrimary != nil ? "arrow.triangle.2.circlepath" : "play.fill",
                    help: runningPrimary != nil ? String(localized: "重启 \(script)", bundle: .module) : script,
                    spinning: isStarting || busy,
                    disabled: primaryDisabled,
                    iconFontSize: runningPrimary != nil ? FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE : FluidTheme.Dimension.SERVICES_PLAY_ICON_FONT_SIZE + 1,
                    tooltipPlacement: tooltipPlacement
                ) {
                    if let runningPrimary {
                        viewModel.restartService(runningPrimary)
                    } else {
                        viewModel.startService(project: project, script: script)
                    }
                    onSelect()
                }
            }
        }
    }
}

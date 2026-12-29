import AppKit
import CanopyToolWire
import Darwin
import SwiftUI

/// 自定义开发服务的校验与持久化逻辑（与弹窗视图解耦，便于复用与单测）。
@MainActor
public enum CustomServiceEditorLogic {
    public enum SaveOutcome: Equatable, Sendable {
        case saved(CustomServiceSpec)
        case failure(String)
    }

    public enum DeleteOutcome: Equatable, Sendable {
        case deleted
        case notFound
        case blockedRunning(String)
    }

    public static func errorMessage(for error: CustomServiceSpec.ValidationError) -> String {
        switch error {
        case .invalidID, .duplicateID:
            return String(localized: "服务标识无效或冲突", bundle: .module)
        case .emptyName:
            return String(localized: "请输入服务名称", bundle: .module)
        case .invalidName:
            return String(localized: "服务名称过长或包含非法控制字符", bundle: .module)
        case .reservedNamePrefix:
            return String(localized: "服务名称不能以 custom: 开头", bundle: .module)
        case .emptyDirectory:
            return String(localized: "请选择工作目录", bundle: .module)
        case .relativeDirectory:
            return String(localized: "工作目录必须是绝对路径", bundle: .module)
        case .invalidDirectory:
            return String(localized: "工作目录无效（不能为根目录、过长或包含非法字符）", bundle: .module)
        case .emptyCommand:
            return String(localized: "请输入前台启动命令", bundle: .module)
        case .invalidCommand:
            return String(localized: "启动命令过长或包含非法字符", bundle: .module)
        case .duplicateName:
            return String(localized: "已存在同名自定义服务", bundle: .module)
        case .tooManyServices:
            return String(localized: "自定义服务数量已达上限", bundle: .module)
        }
    }

    public static func save(
        editingID: String?,
        name: String,
        workingDirectory rawDir: String,
        command: String,
        runningServices: [ManagedService] = [],
        settingsStore: SettingsStore = .shared
    ) -> SaveOutcome {
        if let editingID, runningServices.contains(where: { $0.customServiceID == editingID }) {
            return .failure(String(localized: "请先停止该服务再编辑", bundle: .module))
        }
        let validatedDir: String
        switch CustomServiceSpec.validateDirectoryText(rawDir) {
        case .failure(let error):
            return .failure(errorMessage(for: error))
        case .success(let dir):
            validatedDir = dir
        }
        let canonicalDir = SafeSymlink.canonicalPath(validatedDir)
        if case .failure(let error) = CustomServiceSpec.validateDirectoryText(canonicalDir) {
            return .failure(errorMessage(for: error))
        }
        var statBuf = stat()
        guard lstat(canonicalDir, &statBuf) == 0,
              (statBuf.st_mode & S_IFMT) == S_IFDIR else {
            return .failure(String(localized: "工作目录不存在或不是有效目录", bundle: .module))
        }

        let existing = settingsStore.settings.customServices
        switch CustomServiceSpec.validateFields(
            id: editingID,
            name: name,
            workingDirectory: canonicalDir,
            command: command,
            existing: existing
        ) {
        case .failure(let error):
            return .failure(errorMessage(for: error))
        case .success(let spec):
            settingsStore.update { settings in
                if let index = settings.customServices.firstIndex(where: { $0.id == spec.id }) {
                    settings.customServices[index] = spec
                } else {
                    settings.customServices.append(spec)
                }
            }
            return .saved(spec)
        }
    }

    public static func delete(
        _ spec: CustomServiceSpec,
        runningServices: [ManagedService],
        isStarting: Bool = false,
        settingsStore: SettingsStore = .shared
    ) -> DeleteOutcome {
        if isStarting || runningServices.contains(where: { $0.customServiceID == spec.id }) {
            return .blockedRunning(String(localized: "请先停止该服务再删除", bundle: .module))
        }
        settingsStore.update { settings in
            settings.customServices.removeAll { $0.id == spec.id }
            settings.pinnedProjectIDs.removeAll { $0 == spec.projectID }
            settings.lastScriptByProject.removeValue(forKey: spec.projectID)
        }
        return .deleted
    }

    public static func deleteByIndex(
        at index: Int,
        specID: String,
        runningServices: [ManagedService],
        settingsStore: SettingsStore = .shared
    ) -> DeleteOutcome {
        if runningServices.contains(where: { $0.customServiceID == specID }) {
            return .blockedRunning(String(localized: "请先停止该服务再删除", bundle: .module))
        }
        var removed = false
        let projectID = "\(CustomServiceSpec.ID_PREFIX)\(specID)"
        settingsStore.update { settings in
            guard settings.customServices.indices.contains(index),
                  settings.customServices[index].id == specID else { return }
            settings.customServices.remove(at: index)
            if !settings.customServices.contains(where: { $0.id == specID }) {
                settings.pinnedProjectIDs.removeAll { $0 == projectID }
                settings.lastScriptByProject.removeValue(forKey: projectID)
            }
            removed = true
        }
        return removed ? .deleted : .notFound
    }
}

/// 限高的自定义开发服务新增/编辑弹窗。
struct CustomServiceEditorSheet: View {
    let editingSpec: CustomServiceSpec?
    let runningServices: [ManagedService]
    let settingsStore: SettingsStore
    let onDismiss: () -> Void
    let onSaved: (CustomServiceSpec) -> Void

    @State private var name: String
    @State private var workingDirectory: String
    @State private var command: String
    @State private var errorMessage: String?

    init(
        editingSpec: CustomServiceSpec? = nil,
        runningServices: [ManagedService] = [],
        settingsStore: SettingsStore = .shared,
        onDismiss: @escaping () -> Void,
        onSaved: @escaping (CustomServiceSpec) -> Void
    ) {
        self.editingSpec = editingSpec
        self.runningServices = runningServices
        self.settingsStore = settingsStore
        self.onDismiss = onDismiss
        self.onSaved = onSaved
        _name = State(initialValue: editingSpec?.name ?? "")
        _workingDirectory = State(initialValue: editingSpec?.workingDirectory ?? "")
        _command = State(initialValue: editingSpec?.command ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING + 2) {
            Text(
                editingSpec == nil
                    ? String(localized: "添加自定义服务", bundle: .module)
                    : String(localized: "编辑自定义服务", bundle: .module)
            )
            .font(FluidTheme.Typography.heading(size: FluidTheme.Panel.PAGE_TITLE_FONT_SIZE - 4, weight: .medium))
            .foregroundStyle(FluidTheme.Ink.primary)

            ViewThatFits(in: .vertical) {
                formFields
                ScrollView(.vertical, showsIndicators: true) {
                    formFields
                }
            }

            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Spacer(minLength: 0)
                SheetPillButton(title: String(localized: "取消", bundle: .module), isProminent: false, action: onDismiss)
                    .keyboardShortcut(.cancelAction)
                SheetPillButton(title: String(localized: "保存", bundle: .module), isProminent: true, action: commit)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(FluidTheme.Panel.CARD_PADDING + 4)
        .frame(width: FluidTheme.Dimension.CUSTOM_SERVICE_SHEET_WIDTH)
        .frame(maxHeight: FluidTheme.Dimension.CUSTOM_SERVICE_SHEET_MAX_HEIGHT)
        .organicPaperCanvas()
    }

    private var formFields: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text("名称", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                TextField(
                    "",
                    text: $name,
                    prompt: Text("例如：API 服务", bundle: .module)
                )
                .textFieldStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.primary)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                .background(FluidTheme.Canvas.page)
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                        .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                )
            }

            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text("工作目录", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    TextField(
                        "",
                        text: $workingDirectory,
                        prompt: Text("/path/to/project", bundle: .module)
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                    .background(FluidTheme.Canvas.page)
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                            .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                    )
                    SheetPillButton(title: String(localized: "选择…", bundle: .module), isProminent: false, compact: true) {
                        ServiceDirectoryPicker.chooseDirectoryAsync { path in
                            if let path {
                                workingDirectory = SafeSymlink.canonicalPath(path)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text("启动命令（前台运行，勿内联密钥）", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Ink.secondary)
                TextField(
                    "",
                    text: $command,
                    prompt: Text("例如：uv run uvicorn app:app --reload", bundle: .module)
                )
                .textFieldStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, design: .monospaced))
                .foregroundStyle(FluidTheme.Ink.primary)
                .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                .background(FluidTheme.Canvas.page)
                .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: FluidTheme.Panel.CONTROL_CORNER_RADIUS, style: .continuous)
                        .strokeBorder(FluidTheme.Surface.inputBorder, lineWidth: 1)
                )
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func commit() {
        switch CustomServiceEditorLogic.save(
            editingID: editingSpec?.id,
            name: name,
            workingDirectory: workingDirectory,
            command: command,
            runningServices: runningServices,
            settingsStore: settingsStore
        ) {
        case .saved(let spec):
            errorMessage = nil
            onSaved(spec)
        case .failure(let message):
            errorMessage = message
        }
    }
}

private struct SheetPillButton: View {
    let title: String
    let isProminent: Bool
    var compact: Bool = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                .foregroundStyle(isProminent ? FluidTheme.ColorPalette.ON_BARK : FluidTheme.Ink.primary)
                .padding(.horizontal, compact ? FluidTheme.Panel.INPUT_HORIZONTAL_PADDING + 2 : FluidTheme.Panel.CARD_PADDING + 2)
                .padding(.vertical, compact ? FluidTheme.Panel.INPUT_VERTICAL_PADDING : FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING + 1)
                .background(
                    Capsule().fill(
                        isProminent
                            ? (isHovering ? FluidTheme.ColorPalette.BARK.opacity(0.90) : FluidTheme.ColorPalette.BARK)
                            : (isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(PressButtonStyle())
        .onHover { isHovering = $0 }
    }
}

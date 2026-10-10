import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CanopyDeckKit
import CanopyPluginSPI

/// 插件设置页：已装载、插件索引、侧载。命令、快捷键与偏好都由平台按描述符统一绘制。
@MainActor
struct PluginSettingsPage: View {
    var pluginRegistry: PluginRegistry
    var settingsStore: SettingsStore
    /// 当前打开的插件。空则停在列表。
    @State private var openedPluginID: String?
    @State private var installSession: PluginPageInstallSession

    init(pluginRegistry: PluginRegistry = .shared, settingsStore: SettingsStore = .shared) {
        self.pluginRegistry = pluginRegistry
        self.settingsStore = settingsStore
        _openedPluginID = State(initialValue: nil)
        _installSession = State(initialValue: PluginPageInstallSession.live(
            registry: pluginRegistry,
            settingsStore: settingsStore
        ))
    }
    
    private var openedPlugin: PluginProcessInstance? {
        guard let openedPluginID else { return nil }
        return pluginRegistry.xpcPlugins.first { $0.id == openedPluginID }
    }
    
    var body: some View {
        Group {
            if let instance = openedPlugin {
                pluginDetail(instance)
            } else {
                pluginList
            }
        }
        .task {
            installSession.noteLoaded(pluginRegistry.packagesForInstallSession())
            await installSession.reloadIndex()
        }
        .onChange(of: loadedIdentityKey) { _, _ in
            installSession.noteLoaded(pluginRegistry.packagesForInstallSession())
        }
    }

    private var loadedIdentityKey: String {
        pluginRegistry.xpcPlugins.map(\.id).joined(separator: "\n")
    }
    
    // MARK: - 列表
    
    private var pluginList: some View {
        VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            launcherShortcutCard
            hotKeyConflictsCard
            ForEach(installSession.blockOrder, id: \.self) { block in
                switch block {
                case .loaded:
                    registeredPluginsCard
                case .index:
                    indexCard
                case .sideload:
                    sideloadCard
                }
            }
        }
    }
    
    private var launcherShortcutCard: some View {
        SettingsCard("启动器") {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Text("搜索命令")
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    Text("展开后在主槽搜索。点快捷键后按下新的组合，Esc 取消。")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                shortcutCaptureButton(
                    shortcut: settingsStore.settings.launcherShortcut,
                    isCapturing: pluginRegistry.shortcutCapture == .launcher
                ) {
                    pluginRegistry.beginShortcutCapture(.launcher)
                }
                if settingsStore.settings.launcherShortcut != UserSettings.DEFAULT_LAUNCHER_SHORTCUT {
                    Button("默认") {
                        pluginRegistry.resetLauncherShortcut()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
            }
        }
    }

    private func shortcutCaptureButton(
        shortcut: String?,
        isCapturing: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if isCapturing {
                Text("请按下快捷键")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                    .foregroundStyle(FluidTheme.Panel.ACCENT_COLOR)
            } else {
                shortcutLabel(shortcut)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 快捷键冲突警示卡片 (Spec 5.3 裁决支持)
    
    @ViewBuilder
    private var hotKeyConflictsCard: some View {
        if !pluginRegistry.hotKeyConflicts.isEmpty {
            SettingsCard("快捷键冲突提醒") {
                ForEach(Array(pluginRegistry.hotKeyConflicts.enumerated()), id: \.offset) { index, conflict in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                            .foregroundColor(.orange)

                        let copy = conflict.presentedCopy { pluginID in
                            pluginRegistry.plugin(forID: pluginID)?.manifest?.name ?? pluginID
                        }
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                            Text(copy.title)
                                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                                .foregroundColor(.white)
                            Text(copy.detail)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                        }
                        Spacer()
                    }
                }
            }
        }
    }
    
    // MARK: - 已装载
    
    private var registeredPluginsCard: some View {
        SettingsCard("已装载") {
            let plugins = pluginRegistry.xpcPlugins
            
            if plugins.isEmpty {
                Text("暂无插件")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ForEach(Array(plugins.enumerated()), id: \.element.id) { index, instance in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    pluginRow(for: instance)
                }
            }
        }
    }
    
    /// 列表行：点开关只改启用，点其余区域进入该插件详情。
    private func pluginRow(for instance: PluginProcessInstance) -> some View {
        let manifest = manifest(of: instance)
        let shortcuts = declaredShortcuts(of: instance)
        
        return HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Button {
                openedPluginID = instance.id
            } label: {
                HStack(alignment: .top, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    pluginIcon(instance, manifest: manifest)
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        Text(manifest?.name ?? instance.id)
                            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                            .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                            .lineLimit(1)
                        if let description = manifest?.description, !description.isEmpty {
                            Text(description)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                                .lineLimit(1)
                        }
                        if instance.isDegraded {
                            Text(instance.statusDescription(isEnabled: pluginRegistry.isEnabled(pluginID: instance.id)))
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundColor(FluidTheme.Panel.STATUS_WARNING_COLOR)
                                .lineLimit(1)
                        }
                        if !shortcuts.isEmpty {
                            shortcutGroups(shortcuts)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .semibold))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // 纯文字按钮默认只认字形。行内空白会漏给岛体的收起手势。
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            
            Toggle("", isOn: enabledBinding(forPluginID: instance.id))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(instance.isDegraded)
        }
    }

    // MARK: - 插件索引

    @ViewBuilder
    private var indexCard: some View {
        SettingsCard("插件索引") {
            switch installSession.indexBlock {
            case .unread, .loading:
                EmptyView()
            case .failed:
                Text("索引没有读到")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    .frame(maxWidth: .infinity, alignment: .leading)
            case .records(let rows):
                if !rows.isEmpty {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            SettingsRowDivider()
                        }
                        indexRow(row)
                    }
                }
            }
            if installSession.indexBlock != .unread {
                SettingsActionButton(installSession.indexBlock == .failed ? "重试" : "重读") {
                    Task { await installSession.reloadIndex() }
                }
                .disabled(installSession.indexBlock == .loading)
            }
        }
    }

    private func indexRow(_ row: PluginPageInstallSession.IndexRow) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Text(row.name)
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                        .lineLimit(1)
                    if !row.description.isEmpty {
                        Text(row.description)
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                            .lineLimit(1)
                    }
                    Text(row.version)
                        .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let title = indexActionTitle(row.action) {
                    SettingsActionButton(title) {
                        Task { await installSession.install(recordID: row.id) }
                    }
                    .disabled(row.operation == .inProgress)
                }
            }
            if row.operation == .inProgress {
                statusLine("正在下载")
            }
            if row.operation == .failedDirectoryUnchanged {
                directoryUnchangedNotice()
            }
        }
    }

    private func indexActionTitle(_ action: PluginPageInstallSession.RowAction) -> String? {
        switch action {
        case .install:
            return "安装"
        case .replace:
            return "替换"
        case .none:
            return nil
        }
    }

    // MARK: - 侧载

    private var sideloadCard: some View {
        SettingsCard("侧载") {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                SettingsActionButton("选择插件包") {
                    chooseSideloadPackage()
                }
                .disabled(!installSession.sideloadAcceptsInput)

                TextField("https://", text: sideloadAddressBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                    .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
                    .cornerRadius(FluidTheme.Panel.INPUT_CORNER_RADIUS)
                    .disabled(!installSession.sideloadAcceptsInput)

                SettingsActionButton("安装") {
                    Task { await installSession.sideloadAddress() }
                }
                .disabled(!installSession.sideloadAcceptsInput)

                if installSession.sideloadOperation == .inProgress {
                    statusLine("正在处理")
                }
                if installSession.sideloadOperation == .failedDirectoryUnchanged {
                    directoryUnchangedNotice()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sideloadAddressBinding: Binding<String> {
        Binding(
            get: { installSession.sideloadAddress },
            set: { installSession.sideloadAddress = $0 }
        )
    }

    /// 系统文件对话框，只选择插件包。不另开 CanopyDeck 窗口，也不把宿主激活成前台应用。
    private func chooseSideloadPackage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.level = .modalPanel
        if let pluginType = UTType(filenameExtension: "canopyplugin") {
            panel.allowedContentTypes = [pluginType]
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                await installSession.sideloadFile(at: url)
            }
        }
    }

    private func uninstallRow(pluginID: String, operation: PluginPageInstallSession.Operation) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            SettingsActionButton("卸载") {
                Task {
                    await installSession.uninstall(pluginID: pluginID)
                    if installSession.detail(for: pluginID) == nil {
                        openedPluginID = nil
                    }
                }
            }
            .disabled(operation == .inProgress)
            if operation == .failedDirectoryUnchanged {
                directoryUnchangedNotice()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusLine(_ text: String) -> some View {
        Text(text)
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
    }

    private func directoryUnchangedNotice() -> some View {
        Text("用户插件目录没有改动")
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
            .foregroundColor(FluidTheme.Panel.STATUS_WARNING_COLOR)
    }
    
    // MARK: - 详情
    
    private func pluginDetail(_ instance: PluginProcessInstance) -> some View {
        let manifest = manifest(of: instance)
        let commands = instance.descriptor?.commands ?? []
        let fields = instance.descriptor?.preferenceSchema.fields ?? []
        let isEnabled = pluginRegistry.isEnabled(pluginID: instance.id)
        
        return VStack(spacing: FluidTheme.Panel.SECTION_GAP) {
            Button {
                openedPluginID = nil
            } label: {
                HStack(spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                    Image(systemName: "chevron.left")
                    Text("插件")
                }
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, weight: .medium))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            SettingsCard(manifest?.name ?? instance.id) {
                HStack(alignment: .top, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                    pluginIcon(instance, manifest: manifest)
                    VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                        if let description = manifest?.description, !description.isEmpty {
                            Text(description)
                                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                        }
                        Text(instance.statusDescription(isEnabled: isEnabled))
                            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                            .foregroundColor(
                                instance.isDegraded
                                    ? FluidTheme.Panel.STATUS_WARNING_COLOR
                                    : .white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY)
                            )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Toggle("", isOn: enabledBinding(forPluginID: instance.id))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(instance.isDegraded)
                }
                if instance.descriptor?.showsLauncherCard == true {
                    SettingsRowDivider()
                    SettingsToggleRow(
                        label: "在启动器常驻",
                        hint: pluginRegistry.launcherResidentHint(for: instance.id),
                        isEnabled: isEnabled && !instance.isDegraded && pluginRegistry.canEditLauncherResident(instance.id),
                        isOn: Binding(
                            get: { pluginRegistry.isLauncherResident(instance.id) },
                            set: { pluginRegistry.setLauncherResident($0, pluginID: instance.id) }
                        )
                    )
                }
                if let detail = installSession.detail(for: instance.id), detail.offersUninstall {
                    SettingsRowDivider()
                    uninstallRow(pluginID: instance.id, operation: detail.operation)
                }
            }
            
            SettingsCard("命令") {
                if commands.isEmpty {
                    Text("未声明命令")
                        .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                        .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                        if index > 0 {
                            SettingsRowDivider()
                        }
                        commandRow(command, pluginID: instance.id)
                    }
                }
            }
            
            if !fields.isEmpty, let descriptor = instance.descriptor {
                preferenceCard(for: instance, descriptor: descriptor)
            }
        }
    }
    
    private func commandRow(_ command: PluginCommand, pluginID: String) -> some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Image(systemName: command.iconSystemName)
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                    .foregroundColor(FluidTheme.Panel.ACCENT_COLOR)
                Text(command.name)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                    .lineLimit(1)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                shortcutCaptureButton(
                    shortcut: pluginRegistry.effectiveShortcut(pluginID: pluginID, command: command),
                    isCapturing: pluginRegistry.shortcutCapture == .command(pluginID: pluginID, commandID: command.id)
                ) {
                    pluginRegistry.beginShortcutCapture(.command(pluginID: pluginID, commandID: command.id))
                }
                if pluginRegistry.hasShortcutOverride(pluginID: pluginID, commandID: command.id) {
                    Button("默认") {
                        pluginRegistry.clearShortcutOverride(pluginID: pluginID, commandID: command.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
                }
            }
            if !command.description.isEmpty {
                Text(command.description)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
            }
            if let issue = commandIssue(pluginID: pluginID, command: command) {
                Text(issue)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundColor(FluidTheme.Panel.STATUS_WARNING_COLOR)
            }
        }
    }
    
    // MARK: - 插件偏好自动生成表单
    
    private func preferenceCard(for instance: PluginProcessInstance, descriptor: PluginDescriptor) -> some View {
        let isEnabled = pluginRegistry.isEnabled(pluginID: instance.id)
        let fields = descriptor.preferenceSchema.fields
        
        return SettingsCard("偏好") {
            ForEach(Array(fields.enumerated()), id: \.offset) { index, field in
                if index > 0 {
                    SettingsRowDivider()
                }
                fieldRow(forPluginID: instance.id, field: field, isPluginEnabled: isEnabled)
            }
        }
    }
    
    @ViewBuilder
    private func fieldRow(forPluginID pluginID: String, field: PreferenceField, isPluginEnabled: Bool) -> some View {
        let id = field.id
        let label = field.label
        
        switch field {
        case .toggle(_, _, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: defaultValue,
                extract: { if case .bool(let v) = $0 { return v }; return nil },
                wrap: { .bool($0) }
            )
            SettingsToggleRow(label: label, isEnabled: isPluginEnabled, isOn: binding)
            
        case .stepper(_, _, let min, let max, let step, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: Int(defaultValue),
                extract: { if case .number(let v) = $0 { return Int(v) }; return nil },
                wrap: { .number(Double($0)) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                SettingsStepper(
                    value: binding,
                    range: Int(min)...Int(max),
                    step: Swift.max(1, Int(step)),
                    unit: "",
                    isEnabled: isPluginEnabled
                )
            }
            
        case .text(_, _, let placeholder, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: defaultValue,
                extract: { if case .text(let v) = $0 { return v }; return nil },
                wrap: { .text($0) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                TextField(placeholder, text: binding)
                    .pluginInputFieldStyle(isEnabled: isPluginEnabled)
            }
            
        case .secure(_, _, let placeholder):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: "",
                extract: { if case .secure(let v) = $0 { return v }; return nil },
                wrap: { .secure($0) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                SecureField(placeholder, text: binding)
                    .pluginInputFieldStyle(isEnabled: isPluginEnabled)
            }
            
        case .picker(_, _, let options, let defaultValue):
            let binding = preferenceBinding(
                pluginID: pluginID, fieldID: id, default: defaultValue,
                extract: { if case .selection(let v) = $0 { return v }; return nil },
                wrap: { .selection($0) }
            )
            SettingsRow(label, isEnabled: isPluginEnabled) {
                Picker("", selection: binding) {
                    ForEach(options, id: \.value) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .disabled(!isPluginEnabled)
            }
        }
    }
    
    private func manifest(of instance: PluginProcessInstance) -> PluginManifest? {
        instance.manifest ?? instance.descriptor?.manifest
    }
    
    private func pluginIcon(_ instance: PluginProcessInstance, manifest: PluginManifest?) -> some View {
        Image(systemName: manifest?.iconSystemName ?? "puzzlepiece.extension")
            .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
            .foregroundColor(instance.isDegraded ? FluidTheme.Panel.STATUS_WARNING_COLOR : FluidTheme.Panel.ACCENT_COLOR)
    }
    
    private func declaredShortcuts(of instance: PluginProcessInstance) -> [String] {
        (instance.descriptor?.commands ?? []).compactMap { command in
            guard let shortcut = pluginRegistry.effectiveShortcut(pluginID: instance.id, command: command),
                  !shortcut.isEmpty else {
                return nil
            }
            return shortcut
        }
    }
    
    private func shortcutGroups(_ shortcuts: [String]) -> some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            ForEach(Array(shortcuts.enumerated()), id: \.offset) { _, shortcut in
                shortcutLabel(shortcut)
            }
        }
    }
    
    @ViewBuilder
    private func shortcutLabel(_ shortcut: String?) -> some View {
        if let shortcut, !shortcut.isEmpty, let symbols = GlobalHotKey(shortcut: shortcut)?.keycapSymbols {
            SettingsShortcutKeys(symbols: symbols)
        } else if let shortcut, !shortcut.isEmpty {
            SettingsShortcutKeys(symbols: [shortcut])
        } else {
            Text("无")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_TERTIARY_OPACITY))
        }
    }
    
    /// 这条命令的快捷键没有注册成功时，返回要标在行上的原因。
    private func commandIssue(pluginID: String, command: PluginCommand) -> String? {
        guard let shortcut = pluginRegistry.effectiveShortcut(pluginID: pluginID, command: command),
              !shortcut.isEmpty else {
            return nil
        }
        let normalized = GlobalHotKey(shortcut: shortcut)?.rawRepresentation ?? shortcut
        for conflict in pluginRegistry.hotKeyConflicts {
            let matches: Bool
            switch conflict {
            case .conflict(let raw, let existingID):
                matches = (raw == shortcut || raw == normalized) && existingID != pluginID
            case .invalidFormat(let raw), .systemRegistrationFailed(let raw):
                matches = raw == shortcut || raw == normalized
            }
            guard matches else { continue }
            return conflict.presentedCopy { id in
                pluginRegistry.plugin(forID: id)?.manifest?.name ?? id
            }.detail
        }
        return nil
    }
    
    private func preferenceBinding<T>(
        pluginID: String,
        fieldID: String,
        default defaultVal: T,
        extract: @escaping (PluginPreferenceValue) -> T?,
        wrap: @escaping (T) -> PluginPreferenceValue
    ) -> Binding<T> {
        let prefs = settingsStore.pluginPreferences(for: pluginID)
        return Binding(
            get: {
                if let val = prefs[fieldID], let extracted = extract(val) {
                    return extracted
                }
                return defaultVal
            },
            set: { newValue in
                pluginRegistry.updatePluginPreference(pluginID: pluginID, fieldID: fieldID, value: wrap(newValue))
            }
        )
    }
    
    private func enabledBinding(forPluginID pluginID: String) -> Binding<Bool> {
        Binding(
            get: { pluginRegistry.isEnabled(pluginID: pluginID) },
            set: { pluginRegistry.setEnabled($0, forPluginID: pluginID) }
        )
    }
}

/// 插件输入框统一视觉修饰器（抽取复用，消除重复样式代码）
private struct PluginInputFieldModifier: ViewModifier {
    let isEnabled: Bool
    
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
            .foregroundColor(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(Color.white.opacity(FluidTheme.Panel.ACTION_BACKGROUND_OPACITY))
            .cornerRadius(FluidTheme.Panel.INPUT_CORNER_RADIUS)
            .frame(width: FluidTheme.Panel.INPUT_FIELD_WIDTH)
            .disabled(!isEnabled)
    }
}

private extension View {
    func pluginInputFieldStyle(isEnabled: Bool) -> some View {
        modifier(PluginInputFieldModifier(isEnabled: isEnabled))
    }
}

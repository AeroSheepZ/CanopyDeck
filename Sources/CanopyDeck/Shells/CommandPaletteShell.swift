import AppKit
import CanopyDeckKit
import SwiftUI

/// 命令面板外壳。快捷键把它叫出来，刘海关掉之后命令仍然在这里。
@MainActor
final class CommandPaletteShell: CanopyPlugin {
    let id = ShellID.commands
    let displayName = "命令面板"
    private let model = CommandPaletteModel()
    private var panel: NSPanel?
    private var running = false

    func activate(_ kernel: Kernel) {
        running = true
        kernel.addResultHandler(id: id) { [weak self] _, _, _ in
            self?.model.resultNonce += 1
        }
        kernel.onSettingsSaved = { [weak self] in
            self?.registerHotKey()
        }
        registerHotKey()
    }

    func deactivate() {
        running = false
        Kernel.shared.removeResultHandler(id: id)
        GlobalHotKeyManager.shared.unregisterCommands(forPluginID: id)
        panel?.orderOut(nil)
        panel = nil
    }

    private func registerHotKey() {
        GlobalHotKeyManager.shared.unregisterCommands(forPluginID: id)
        guard running else { return }
        let shortcut = SettingsStore.shared.settings.launcherShortcut
        do {
            try GlobalHotKeyManager.shared.register(
                shortcut: shortcut,
                pluginID: id,
                commandID: "show"
            ) { [weak self] in
                Task { @MainActor in
                    self?.toggle()
                }
            }
        } catch {
            Kernel.shared.log("命令面板快捷键未注册 \(shortcut)")
        }
    }

    private func toggle() {
        if panel?.isVisible == true {
            panel?.orderOut(nil)
            return
        }
        show()
    }

    private func show() {
        if panel == nil {
            let host = NSHostingView(rootView: CommandPaletteView(model: model))
            let width = FluidTheme.Dimension.LAUNCHER_EXPANDED_WIDTH
            let height = FluidTheme.Dimension.LAUNCHER_EXPANDED_HEIGHT
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = "命令"
            panel.titlebarAppearsTransparent = true
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.backgroundColor = .black
            panel.contentView = host
            panel.isMovableByWindowBackground = true
            self.panel = panel
        }
        panel?.center()
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

@MainActor
@Observable
final class CommandPaletteModel {
    var query = ""
    var selectedPanelID: String?
    /// 结果到达时加一，让已经打开的窗口刷新条目。
    var resultNonce = 0
    var kernel: Kernel { .shared }

    var matches: [CommandContribution] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return kernel.commands }
        return kernel.commands.filter { $0.title.localizedCaseInsensitiveContains(text) }
    }

    func run(_ command: CommandContribution) {
        let id = command.id
        Task { await Kernel.shared.performCommand(id) }
    }
}

private struct CommandPaletteView: View {
    @Bindable var model: CommandPaletteModel

    var body: some View {
        let _ = model.resultNonce
        let _ = model.kernel.resultGeneration
        let items = model.kernel.activeResultCommandID.map { model.kernel.items(for: $0) } ?? []
        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            TextField("命令", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                .foregroundStyle(.white)
                .padding(FluidTheme.Panel.CARD_PADDING)
            ScrollView {
                VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                    ForEach(model.matches, id: \.id) { command in
                        Button {
                            model.run(command)
                        } label: {
                            HStack {
                                Image(systemName: command.systemImage)
                                Text(command.title)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(model.kernel.panels) { entry in
                        Button {
                            model.selectedPanelID = entry.id
                        } label: {
                            HStack {
                                Image(systemName: entry.systemImage)
                                Text(entry.title)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                        }
                        .buttonStyle(.plain)
                    }
                    if !model.kernel.lastResultMessage.isEmpty {
                        VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                            if !model.kernel.lastResultTitle.isEmpty {
                                Text(model.kernel.lastResultTitle)
                                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_SECONDARY_OPACITY))
                            }
                            Text(model.kernel.lastResultMessage)
                                .foregroundStyle(model.kernel.lastResultIsFailure ? FluidTheme.ColorPalette.ACCENT : .white)
                                .lineLimit(2)
                        }
                    }
                    ForEach(items) { item in
                        ResultItemRow(item: item)
                    }
                    if let panelID = model.selectedPanelID {
                        PanelContentView(kernel: model.kernel, panelID: panelID)
                    }
                }
                .padding(FluidTheme.Panel.CARD_PADDING)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.black)
    }
}


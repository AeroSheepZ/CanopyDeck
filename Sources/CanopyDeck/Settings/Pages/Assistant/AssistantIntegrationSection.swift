import AppKit
import CanopyDeckKit
import SwiftUI

/// 助手页「集成」分段：只保留精简三行运行时组件，直接拷贝给 Magpie 等统一工具托管。
@MainActor
struct AssistantIntegrationSection: View {
    var model: AssistantSettingsModel

    var body: some View {
        SettingsCard(String(localized: "运行时组件", bundle: .module)) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                SettingsFootnote(text: String(localized: "随应用分发的 CLI、MCP 与内置 SKILL.md，可直接填入 Magpie 等统一工具托管；不改动 shell 启动文件。", bundle: .module))
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                SettingsActionButton(String(localized: "刷新", bundle: .module)) {
                    model.refreshState(probeShell: true)
                }
            }
            if let note = model.note {
                AssistantNoteBanner(text: note.text, isFailure: note.isFailure)
            }
            cliRow
            if !model.localBinOnPATH {
                pathHintRow
            }
            SettingsDivider()
            mcpRow
            SettingsDivider()
            skillRow
        }
    }

    private var cliRow: some View {
        let badge = cliBadge(model.cliStatus)
        let linkURL = AssistantCLILinker.defaultLinkURL()
        let revealURL = (model.cliStatus == .conflict || model.cliStatus == .linked || model.cliStatus == .dangling)
            ? model.existingRevealURL(for: linkURL)
            : nil
        let canCopyCLI = model.isCLIReadyForCopy && model.cliStatus != .appTranslocated
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("canopy")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                if model.cliStatus == .notLinked {
                    SettingsActionButton(String(localized: "安装", bundle: .module), isProminent: true) {
                        model.linkCLI()
                    }
                } else if model.cliStatus == .dangling {
                    SettingsActionButton(String(localized: "修复", bundle: .module), isProminent: true) {
                        model.linkCLI()
                    }
                } else if model.cliStatus == .linked {
                    SettingsActionButton(String(localized: "卸载", bundle: .module)) {
                        model.unlinkCLI()
                    }
                }
                if revealURL != nil || canCopyCLI {
                    Menu {
                        if let revealURL {
                            Button(String(localized: "打开目录", bundle: .module)) {
                                NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                            }
                        }
                        if canCopyCLI {
                            Button(String(localized: "拷贝路径", bundle: .module)) {
                                model.copyNote(model.cliPath, note: String(localized: "已拷贝 CLI 路径", bundle: .module))
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(FluidTheme.Ink.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(String(localized: "更多操作", bundle: .module))
                }
            }
            Text(cliRowDetail)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: model.cliStatus == .conflict || model.cliStatus == .appTranslocated || model.cliStatus == .missingExecutable ? .default : .monospaced))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var cliRowDetail: String {
        switch model.cliStatus {
        case .conflict:
            return String(localized: "检测到 ~/.local/bin/canopy 指向其他程序或无法访问，未自动覆盖", bundle: .module)
        case .appTranslocated:
            return String(localized: "请先将 CanopyDeck 移入「应用程序」后再安装", bundle: .module)
        case .missingExecutable:
            return String(localized: "未找到随应用分发的 canopy 可执行文件，请使用完整应用包运行", bundle: .module)
        default:
            return PathDisplay.compact(AssistantCLILinker.defaultLinkURL().path)
        }
    }

    private var pathHintRow: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            Text(String(localized: "~/.local/bin 尚未加入登录 PATH", bundle: .module))
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                .foregroundStyle(FluidTheme.Ink.error)
            Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
            SettingsActionButton(String(localized: "拷贝 export", bundle: .module)) {
                model.copyNote(
                    AssistantCLILinker.PATH_EXPORT_COMMAND,
                    note: String(localized: "已拷贝 PATH 导出命令", bundle: .module)
                )
            }
        }
    }

    private var mcpRow: some View {
        let translocated = model.cliStatus == .appTranslocated || model.isMCPTranslocated
        let badge: (label: String, color: Color) = translocated
            ? (String(localized: "临时目录", bundle: .module), FluidTheme.Ink.error)
            : (model.isMCPReadyForCopy
                ? (String(localized: "可用", bundle: .module), FluidTheme.Ink.success)
                : (String(localized: "缺失", bundle: .module), FluidTheme.Ink.error))
        let detailText: String = {
            if translocated {
                return String(localized: "请先将 CanopyDeck 移入「应用程序」后再使用", bundle: .module)
            }
            if !model.isMCPReadyForCopy {
                return String(localized: "未找到随应用分发的 CanopyMCP 可执行文件", bundle: .module)
            }
            return model.mcpPath
        }()
        let showsMonospacedPath = !translocated && model.isMCPReadyForCopy
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("CanopyMCP")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                if model.isMCPReadyForCopy && !translocated {
                    SettingsActionButton(String(localized: "拷贝路径", bundle: .module)) {
                        model.copyNote(model.mcpPath, note: String(localized: "已拷贝 MCP 路径", bundle: .module))
                    }
                    SettingsActionButton(String(localized: "拷贝 JSON", bundle: .module)) {
                        model.copyMCPConfig()
                    }
                }
            }
            Text(detailText)
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: showsMonospacedPath ? .monospaced : .default))
                .foregroundStyle(FluidTheme.Ink.caption)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private var skillRow: some View {
        let badge: (label: String, color: Color) = model.isSkillTranslocated
            ? (String(localized: "临时目录", bundle: .module), FluidTheme.Ink.error)
            : (model.skillFileURL != nil
                ? (String(localized: "已内置", bundle: .module), FluidTheme.Ink.success)
                : (String(localized: "缺失", bundle: .module), FluidTheme.Ink.error))
        return VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                Text("SKILL.md")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .semibold, design: .monospaced))
                    .foregroundStyle(FluidTheme.Ink.primary)
                AssistantStatusPill(label: badge.label, color: badge.color)
                Spacer(minLength: FluidTheme.Panel.ROW_HORIZONTAL_SPACING)
                if let fileURL = model.skillFileURL, !model.isSkillTranslocated {
                    SettingsActionButton(String(localized: "打开目录", bundle: .module)) {
                        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    }
                    SettingsActionButton(String(localized: "拷贝路径", bundle: .module)) {
                        model.copyNote(fileURL.path, note: String(localized: "已拷贝 SKILL.md 路径", bundle: .module))
                    }
                }
            }
            Text(
                model.isSkillTranslocated
                    ? String(localized: "请先将 CanopyDeck 移入「应用程序」后再使用", bundle: .module)
                    : (model.skillFileURL.map { PathDisplay.compact($0.path) } ?? String(localized: "当前未从包含内置 SKILL.md 的应用包运行", bundle: .module))
            )
            .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE, design: (model.skillFileURL != nil && !model.isSkillTranslocated) ? .monospaced : .default))
            .foregroundStyle(FluidTheme.Ink.caption)
            .lineLimit(2)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
    }

    private func cliBadge(_ status: AssistantCLILinker.LinkStatus) -> (label: String, color: Color) {
        switch status {
        case .linked:
            return (String(localized: "已链接", bundle: .module), FluidTheme.Ink.success)
        case .dangling:
            return (String(localized: "失效", bundle: .module), FluidTheme.Ink.error)
        case .conflict:
            return (String(localized: "冲突", bundle: .module), FluidTheme.Ink.error)
        case .missingExecutable:
            return (String(localized: "缺失", bundle: .module), FluidTheme.Ink.error)
        case .appTranslocated:
            return (String(localized: "临时目录", bundle: .module), FluidTheme.Ink.error)
        case .notLinked:
            return (String(localized: "未链接", bundle: .module), FluidTheme.Ink.caption)
        }
    }
}

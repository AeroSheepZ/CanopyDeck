import CanopyDeckKit
import SwiftUI

/// 外部工具的安装和更新共用这一份进行中状态。同一时间只跑一件。
@MainActor
@Observable
final class ExternalToolActivity {
    var installing = false
    /// 这次安装提交的地址，用来标出正在安装的那一行。
    var installingRepository: String?
    var updatingID: String?
    /// 发现页上的安装结果，以及从地址框发起的更新结果。
    var notice: String?
    /// 工具行上最近一次更新的结果。
    var rowNoteID: String?
    var rowNote: String?

    var busy: Bool { installing || updatingID != nil }

    func install(_ repository: String) {
        let trimmed = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        installing = true
        installingRepository = trimmed
        notice = String(localized: "正在安装…", bundle: .module)
        rowNoteID = nil
        rowNote = nil
        Task {
            do {
                let tool = try await RemoteToolInstaller.shared.install(repository: trimmed)
                notice = String(localized: "\(tool.name) 已安装，已出现在「已安装」里。", bundle: .module)
            } catch {
                notice = error.localizedDescription
            }
            installing = false
            installingRepository = nil
        }
    }

    func installs(_ repository: String) -> Bool {
        guard installing, let installingRepository else { return false }
        return installingRepository.compare(repository, options: .caseInsensitive) == .orderedSame
    }

    func update(_ tool: InstalledExternalTool, noteOnCard: Bool) {
        guard !busy else { return }
        updatingID = tool.id
        if noteOnCard {
            notice = String(localized: "正在更新…", bundle: .module)
            rowNoteID = nil
            rowNote = nil
        } else {
            rowNoteID = tool.id
            rowNote = String(localized: "正在更新…", bundle: .module)
        }
        let repository = tool.repository
        let previousID = tool.id
        let previousName = tool.name
        Task {
            let text: String
            var notedID = previousID
            do {
                if let updated = try await RemoteToolInstaller.shared.update(repository: repository) {
                    text = String(localized: "\(updated.name) 已更新", bundle: .module)
                    notedID = updated.id
                } else {
                    text = String(localized: "\(previousName) 已是最新", bundle: .module)
                }
            } catch {
                text = error.localizedDescription
            }
            if noteOnCard {
                notice = text
            } else {
                rowNoteID = notedID
                rowNote = text
            }
            updatingID = nil
        }
    }
}

/// 插件页的「发现」。公开仓库按行安装，按地址安装在这一段最后。
/// 切到发现才创建，因此只在这时获取列表。
@MainActor
struct ExternalToolInstallSection: View {
    var activity: ExternalToolActivity
    var settingsStore = SettingsStore.shared
    @State private var repositoryText = ""
    @State private var query = ""
    @State private var listings: [RemoteToolListing] = []
    @State private var listError: String?
    @State private var loadingList = true
    @State private var didLoadList = false

    private static let SUMMARY_LIMIT = 80

    var body: some View {
        VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
            SettingsFootnote(text: String(localized: "作者自己打了 \(RemoteToolInstaller.TOPIC) 标签的仓库，未经审阅。只安装你信任的。", bundle: .module))
            filterRow
            if listError != nil, !listings.isEmpty, !loadingList {
                SettingsFootnote(text: String(localized: "无法连接 GitHub，下面是之前获取的列表。", bundle: .module))
            }
            listBody
            if let notice = activity.notice {
                SettingsFootnote(text: notice)
            }
            SettingsInsetLabel(String(localized: "已有想装的？", bundle: .module))
            addressRow
        }
        .task {
            await reload(force: false)
        }
    }

    private var filterRow: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            SettingsPlainField(placeholder: String(localized: "按名称、作者或简介筛选", bundle: .module), text: $query)
            Button {
                Task { await reload(force: true) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE, weight: .semibold))
                    .foregroundStyle(loadingList ? FluidTheme.Ink.disabled : FluidTheme.Ink.secondary)
                    .frame(
                        minWidth: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE + FluidTheme.Panel.ACTION_HORIZONTAL_PADDING * 2,
                        minHeight: FluidTheme.Panel.ROW_LABEL_FONT_SIZE + FluidTheme.Panel.INPUT_VERTICAL_PADDING * 2
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressButtonStyle())
            .disabled(loadingList)
            .accessibilityLabel(String(localized: "重新获取", bundle: .module))
        }
    }

    @ViewBuilder
    private var listBody: some View {
        if listings.isEmpty, loadingList {
            SettingsFootnote(text: String(localized: "正在向 GitHub 获取插件列表。", bundle: .module))
        } else if listings.isEmpty, let listError {
            HStack(alignment: .center, spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                SettingsFootnote(text: failureLine(listError))
                    .frame(maxWidth: .infinity, alignment: .leading)
                SettingsActionButton(String(localized: "重试", bundle: .module)) {
                    Task { await reload(force: true) }
                }
                .disabled(loadingList)
            }
        } else if listings.isEmpty, didLoadList {
            SettingsFootnote(text: String(localized: "没有找到打了这个标签的仓库。下面仍可以按地址安装。", bundle: .module))
        } else if filteredListings.isEmpty {
            SettingsFootnote(text: String(localized: "没有符合的插件", bundle: .module))
        } else {
            ForEach(filteredListings) { listing in
                listingRow(listing)
            }
        }
    }

    private var addressRow: some View {
        HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
            SettingsPlainField(
                placeholder: String(localized: "owner/repo，或 GitHub 仓库链接", bundle: .module),
                text: $repositoryText,
                isEnabled: !activity.busy
            )
            SettingsActionButton(addressTitle, isProminent: addressIsProminent) {
                if let tool = addressedTool {
                    activity.update(tool, noteOnCard: true)
                } else {
                    activity.install(repositoryText)
                }
            }
            .disabled(addressDisabled)
        }
    }

    private func listingRow(_ listing: RemoteToolListing) -> some View {
        SettingsRow(listing.name, hint: rowHint(listing)) {
            if isInstalled(listing.repository) {
                Text("已安装", bundle: .module)
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
            } else {
                SettingsActionButton(activity.installs(listing.repository) ? String(localized: "正在安装", bundle: .module) : String(localized: "安装", bundle: .module)) {
                    activity.install(listing.repository)
                }
                .disabled(activity.busy)
            }
        }
    }

    private var trimmedRepository: String {
        repositoryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var addressedTool: InstalledExternalTool? {
        RemoteToolInstaller.shared.installedTool(matching: repositoryText)
    }

    private var addressTitle: String {
        if let tool = addressedTool {
            return activity.updatingID == tool.id ? String(localized: "正在更新", bundle: .module) : String(localized: "更新", bundle: .module)
        }
        if activity.installs(trimmedRepository) { return String(localized: "正在安装", bundle: .module) }
        return String(localized: "安装", bundle: .module)
    }

    private var addressIsProminent: Bool {
        addressedTool != nil || !trimmedRepository.isEmpty
    }

    private var addressDisabled: Bool {
        activity.busy || (addressedTool == nil && trimmedRepository.isEmpty)
    }

    private var filteredListings: [RemoteToolListing] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return listings }
        return listings.filter { listing in
            [listing.name, listing.owner, listing.repository, listing.summary]
                .joined(separator: " ")
                .localizedStandardContains(needle)
        }
    }

    private func rowHint(_ listing: RemoteToolListing) -> String {
        let flat = listing.summary
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = flat.count > Self.SUMMARY_LIMIT ? String(flat.prefix(Self.SUMMARY_LIMIT)) : flat
        if clipped.isEmpty { return listing.owner }
        return "\(listing.owner) · \(clipped)"
    }

    private func isInstalled(_ repository: String) -> Bool {
        settingsStore.settings.installedExternalTools.contains {
            $0.repository.compare(repository, options: .caseInsensitive) == .orderedSame
        }
    }

    /// 错误本身已经说明是 GitHub 时不再套一层「无法连接」。
    private func failureLine(_ error: String) -> String {
        if error.contains("GitHub") { return error }
        return String(localized: "无法连接 GitHub：\(error)", bundle: .module)
    }

    private func reload(force: Bool) async {
        loadingList = true
        do {
            listings = try await RemoteToolInstaller.shared.listings(force: force)
            listError = nil
        } catch {
            listError = error.localizedDescription
        }
        loadingList = false
        didLoadList = true
    }
}

/// 有安装记录，但已安装列表里没有对应的外部工具行。
@MainActor
struct StrandedExternalTools: View {
    var activity: ExternalToolActivity
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared

    var body: some View {
        if !stranded.isEmpty {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.CARD_ROW_SPACING) {
                SettingsInsetLabel(String(localized: "没出现在列表里", bundle: .module))
                SettingsFootnote(text: String(localized: "安装记录还在，可以卸载。", bundle: .module))
                ForEach(stranded) { tool in
                    strandedRow(tool)
                }
            }
        }
    }

    private func strandedRow(_ tool: InstalledExternalTool) -> some View {
        let prefix = String(tool.commit.prefix(InstalledExternalTool.COMMIT_PREFIX_LENGTH))
        return SettingsRow(tool.name, hint: "\(tool.repository) \(prefix)") {
            SettingsActionButton(String(localized: "卸载", bundle: .module)) {
                kernel.uninstallExternal(id: tool.id)
            }
            .disabled(activity.busy)
        }
    }

    private var stranded: [InstalledExternalTool] {
        settingsStore.settings.installedExternalTools.filter { tool in
            guard let plugin = kernel.plugins.first(where: { $0.id == tool.id }) as? ExternalToolPlugin else {
                return true
            }
            return !plugin.isRepositoryInstall
        }
    }
}

/// 发现页里的纯文本输入。筛选和地址共用这一套。
private struct SettingsPlainField: View {
    let placeholder: String
    @Binding var text: String
    var isEnabled = true

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .autocorrectionDisabled(true)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
            .foregroundStyle(FluidTheme.Ink.primary)
            .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
            .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
            .background(FluidTheme.Surface.card)
            .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(!isEnabled)
    }
}

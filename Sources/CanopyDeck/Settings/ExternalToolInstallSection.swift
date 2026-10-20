import CanopyDeckKit
import SwiftUI

/// 外部工具的安装和更新共用这一份进行中状态。同一时间只跑一件。
@MainActor
@Observable
final class ExternalToolActivity {
    var installing = false
    var updatingID: String?
    /// 顶部卡片上的安装结果，以及从地址框发起的更新结果。
    var notice: String?
    /// 工具行上最近一次更新的结果。
    var rowNoteID: String?
    var rowNote: String?

    var busy: Bool { installing || updatingID != nil }

    func install(_ repository: String) {
        let trimmed = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        installing = true
        notice = "正在安装…"
        rowNoteID = nil
        rowNote = nil
        Task {
            do {
                let tool = try await RemoteToolInstaller.shared.install(repository: trimmed)
                notice = "已安装 \(tool.name)。外部插件。"
            } catch {
                notice = error.localizedDescription
            }
            installing = false
        }
    }

    func update(_ tool: InstalledExternalTool, noteOnCard: Bool) {
        guard !busy else { return }
        updatingID = tool.id
        if noteOnCard {
            notice = "正在更新…"
            rowNoteID = nil
            rowNote = nil
        } else {
            rowNoteID = tool.id
            rowNote = "正在更新…"
        }
        let repository = tool.repository
        let previousID = tool.id
        Task {
            let text: String
            var notedID = previousID
            do {
                if let updated = try await RemoteToolInstaller.shared.update(repository: repository) {
                    text = "已更新 \(updated.name)。外部插件。"
                    notedID = updated.id
                } else {
                    text = "已是最新。"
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

/// 插件页顶部。只发现并安装还没装上的外部工具。更新和卸载在工具行上。
/// 安装记录还在、但没有对应的外部工具行时，这里留卸载。
@MainActor
struct ExternalToolInstallSection: View {
    var activity: ExternalToolActivity
    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var repositoryText = ""
    @State private var listings: [RemoteToolListing] = []
    @State private var listError: String?
    @State private var loadingList = false
    @State private var didLoadList = false

    private static let SUMMARY_LIMIT = 80

    var body: some View {
        SettingsCard("添加外部工具") {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text("仓库")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                Text("写成 owner/repo，或贴 GitHub 仓库链接。点安装才会下载。")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                TextField("owner/repo", text: $repositoryText)
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.primary)
                    .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
                    .padding(.vertical, FluidTheme.Panel.INPUT_VERTICAL_PADDING)
                    .background(Color.white.opacity(FluidTheme.Panel.CARD_BACKGROUND_OPACITY))
                    .clipShape(RoundedRectangle(cornerRadius: FluidTheme.Panel.INPUT_CORNER_RADIUS, style: .continuous))
                    .disabled(activity.busy)
            }
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                if let tool = addressedTool {
                    SettingsActionButton(activity.updatingID == tool.id ? "正在更新" : "更新", isProminent: true) {
                        activity.update(tool, noteOnCard: true)
                    }
                    .disabled(activity.busy)
                } else {
                    SettingsActionButton("安装", isProminent: true) {
                        activity.install(repositoryText)
                    }
                    .disabled(activity.busy || trimmedRepository.isEmpty)
                }
                SettingsActionButton(loadingList ? "正在刷新" : "刷新") {
                    Task { await reload(force: true) }
                }
                .disabled(loadingList)
                Spacer(minLength: 0)
            }
            if let notice = activity.notice {
                SettingsFootnote(text: notice)
            }
            if visibleListings.isEmpty {
                SettingsFootnote(text: emptyListText)
            } else {
                ForEach(visibleListings) { listing in
                    listingRow(listing)
                }
                if let listError {
                    SettingsFootnote(text: listError)
                }
            }
            if !stranded.isEmpty {
                SettingsInsetLabel("未能装上")
                ForEach(stranded) { tool in
                    strandedRow(tool)
                }
            }
        }
        .task {
            await reload(force: false)
        }
    }

    private func listingRow(_ listing: RemoteToolListing) -> some View {
        SettingsRow(listing.repository, hint: rowHint(listing)) {
            SettingsActionButton("安装") {
                activity.install(listing.repository)
            }
            .disabled(activity.busy)
        }
    }

    private func strandedRow(_ tool: InstalledExternalTool) -> some View {
        let prefix = String(tool.commit.prefix(InstalledExternalTool.COMMIT_PREFIX_LENGTH))
        return SettingsRow(tool.name, hint: "\(tool.repository) \(prefix)") {
            SettingsActionButton("卸载") {
                kernel.uninstallExternal(id: tool.id)
            }
            .disabled(activity.busy)
        }
    }

    private var trimmedRepository: String {
        repositoryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var addressedTool: InstalledExternalTool? {
        RemoteToolInstaller.shared.installedTool(matching: repositoryText)
    }

    private var visibleListings: [RemoteToolListing] {
        listings.filter { !isInstalled($0.repository) }
    }

    /// 有安装记录，但工具列表里没有对应的外部工具行。
    private var stranded: [InstalledExternalTool] {
        settingsStore.settings.installedExternalTools.filter { tool in
            guard let plugin = kernel.plugins.first(where: { $0.id == tool.id }) as? ExternalToolPlugin else {
                return true
            }
            return !plugin.isRepositoryInstall
        }
    }

    private var emptyListText: String {
        if let listError { return listError }
        if didLoadList {
            if listings.isEmpty { return "没有找到带这个标签的公开仓库。填写地址仍可安装。" }
            return "这些公开仓库已经在下面的工具列表里。"
        }
        return "正在查找公开仓库。"
    }

    private func rowHint(_ listing: RemoteToolListing) -> String {
        let flat = listing.summary.replacingOccurrences(of: "\n", with: " ")
        let clipped = flat.count > Self.SUMMARY_LIMIT ? String(flat.prefix(Self.SUMMARY_LIMIT)) : flat
        if clipped.isEmpty { return "外部插件" }
        return "\(clipped) 外部插件"
    }

    private func isInstalled(_ repository: String) -> Bool {
        settingsStore.settings.installedExternalTools.contains {
            $0.repository.compare(repository, options: .caseInsensitive) == .orderedSame
        }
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

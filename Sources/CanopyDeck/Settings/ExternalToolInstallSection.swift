import CanopyDeckKit
import SwiftUI

/// 插件页上的外部工具。搜索只发现，点安装才下载。更新和卸载也在这里，不放在已安装的工具行上。
@MainActor
struct ExternalToolInstallSection: View {
    private static let SUMMARY_LIMIT = 80

    var kernel = Kernel.shared
    var settingsStore = SettingsStore.shared
    @State private var repositoryText = ""
    @State private var listings: [RemoteToolListing] = []
    @State private var listError: String?
    @State private var notice: String?
    @State private var installing = false
    @State private var updatingID: String?
    @State private var loadingList = false
    @State private var didLoadList = false

    var body: some View {
        SettingsCard("外部工具") {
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
                    .disabled(busy)
            }
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                SettingsActionButton("安装", isProminent: true) {
                    install(repositoryText)
                }
                .disabled(busy || repositoryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                SettingsActionButton(loadingList ? "正在刷新" : "刷新") {
                    Task { await reload(force: true) }
                }
                .disabled(loadingList)
                Spacer(minLength: 0)
            }
            if let notice {
                SettingsFootnote(text: notice)
            }
            if listings.isEmpty {
                SettingsFootnote(text: emptyListText)
            } else {
                ForEach(listings) { listing in
                    listingRow(listing)
                }
                if let listError {
                    SettingsFootnote(text: listError)
                }
            }
            if !installed.isEmpty {
                SettingsInsetLabel("已安装")
                ForEach(installed) { tool in
                    installedRow(tool)
                }
            }
        }
        .task {
            await reload(force: false)
        }
    }

    private func listingRow(_ listing: RemoteToolListing) -> some View {
        let installed = isInstalled(listing)
        return SettingsRow(listing.repository, hint: rowHint(listing)) {
            SettingsActionButton(installed ? "已安装" : "安装") {
                install(listing.repository)
            }
            .disabled(busy || installed)
        }
    }

    private var emptyListText: String {
        if let listError { return listError }
        if didLoadList { return "没有找到带这个标签的公开仓库。填写地址仍可安装。" }
        return "正在查找公开仓库。"
    }

    private func rowHint(_ listing: RemoteToolListing) -> String {
        let flat = listing.summary.replacingOccurrences(of: "\n", with: " ")
        let clipped = flat.count > Self.SUMMARY_LIMIT ? String(flat.prefix(Self.SUMMARY_LIMIT)) : flat
        if clipped.isEmpty { return "外部插件" }
        return "\(clipped) 外部插件"
    }

    private var busy: Bool {
        installing || updatingID != nil
    }

    private var installed: [InstalledExternalTool] {
        settingsStore.settings.installedExternalTools
    }

    private func installedRow(_ tool: InstalledExternalTool) -> some View {
        let prefix = String(tool.commit.prefix(InstalledExternalTool.COMMIT_PREFIX_LENGTH))
        let updating = updatingID == tool.id
        return SettingsRow(tool.name, hint: "\(tool.repository) \(prefix)") {
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                SettingsActionButton(updating ? "正在更新" : "更新") {
                    update(tool)
                }
                .disabled(busy)
                SettingsActionButton("卸载") {
                    kernel.uninstallExternal(id: tool.id)
                }
                .disabled(busy)
            }
        }
    }

    private func update(_ tool: InstalledExternalTool) {
        guard updatingID == nil, !installing else { return }
        updatingID = tool.id
        notice = "正在更新…"
        let repository = tool.repository
        Task {
            do {
                if let updated = try await RemoteToolInstaller.shared.update(repository: repository) {
                    notice = "已更新 \(updated.name)。外部插件。"
                } else {
                    notice = "已是最新。"
                }
            } catch {
                notice = error.localizedDescription
            }
            updatingID = nil
        }
    }

    private func isInstalled(_ listing: RemoteToolListing) -> Bool {
        settingsStore.settings.installedExternalTools.contains {
            $0.repository.compare(listing.repository, options: .caseInsensitive) == .orderedSame
        }
    }

    private func install(_ repository: String) {
        let trimmed = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !busy else { return }
        installing = true
        notice = "正在安装…"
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

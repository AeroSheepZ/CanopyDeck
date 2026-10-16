import CanopyDeckKit
import SwiftUI

/// 插件页上的外部工具安装。搜索只发现，点安装才下载。
@MainActor
struct ExternalToolInstallSection: View {
    private static let SUMMARY_LIMIT = 80

    var settingsStore = SettingsStore.shared
    @State private var repositoryText = ""
    @State private var listings: [RemoteToolListing] = []
    @State private var listError: String?
    @State private var notice: String?
    @State private var installing = false
    @State private var loadingList = false
    @State private var didLoadList = false

    var body: some View {
        SettingsCard("外部工具") {
            VStack(alignment: .leading, spacing: FluidTheme.Panel.ROW_LABEL_SUB_SPACING) {
                Text("仓库")
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_PRIMARY_OPACITY))
                Text("写成 owner/repo，或贴 GitHub 仓库链接。点安装才会下载。")
                    .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE))
                    .foregroundStyle(.white.opacity(FluidTheme.Panel.TEXT_DISABLED_OPACITY))
                TextField("owner/repo", text: $repositoryText)
                    .textFieldStyle(.plain)
                    .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE))
                    .foregroundStyle(.white)
                    .disabled(installing)
            }
            HStack(spacing: FluidTheme.Panel.ROW_HORIZONTAL_SPACING) {
                SettingsActionButton("安装", isProminent: true) {
                    install(repositoryText)
                }
                .disabled(installing || repositoryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
            .disabled(installing || installed)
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
        if clipped.isEmpty { return "未经审核" }
        return "\(clipped) 未经审核"
    }

    private func isInstalled(_ listing: RemoteToolListing) -> Bool {
        settingsStore.settings.installedExternalTools.contains {
            $0.repository.compare(listing.repository, options: .caseInsensitive) == .orderedSame
        }
    }

    private func install(_ repository: String) {
        let trimmed = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !installing else { return }
        installing = true
        notice = "正在安装…"
        Task {
            do {
                let tool = try await RemoteToolInstaller.shared.install(repository: trimmed)
                notice = "已安装 \(tool.name)。未经审核。"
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

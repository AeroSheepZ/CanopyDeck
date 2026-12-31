import AppKit
import CanopyDeckKit
import CanopyToolWire
import SwiftUI
import UniformTypeIdentifiers

/// 缓存复制并缩放后的独立应用图标副本，禁止原地修改 `NSWorkspace.icon(forFile:)` 共享实例。
@MainActor
private enum AppIconCache {
    static let ICON_POINT_SIZE: CGFloat = 16
    private static let MAX_ENTRIES = 64
    private static var cache: [String: NSImage] = [:]
    private static var order: [String] = []

    static func icon(for url: URL) -> NSImage {
        let key = url.path
        if let existing = cache[key] {
            return existing
        }
        let raw = NSWorkspace.shared.icon(forFile: key)
        let copy = (raw.copy() as? NSImage) ?? NSImage(size: NSSize(width: ICON_POINT_SIZE, height: ICON_POINT_SIZE))
        copy.size = NSSize(width: ICON_POINT_SIZE, height: ICON_POINT_SIZE)
        cache[key] = copy
        order.append(key)
        if order.count > MAX_ENTRIES {
            let evicted = order.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        return copy
    }
}

/// 通用页动态应用选择行：仅展示本机已安装候选应用，支持通过文件选择器补充任意 `.app`（含重复 ID 与未索引包）。
@MainActor
struct InstalledAppPickerRow: View {
    private struct MenuEntry: Identifiable {
        let token: String
        let app: DiscoveredApp
        let icon: NSImage
        var id: String { token }
    }

    let label: String
    let pluginID: String
    let fieldID: String
    let discoveredApps: [DiscoveredApp]
    let defaultSelection: String
    let showsDivider: Bool
    let onDidSelectCustomApp: () -> Void
    var settingsStore = SettingsStore.shared

    @State private var menuEntries: [MenuEntry] = []
    @State private var resolvedSelectedApp: DiscoveredApp?
    @State private var effectiveSelectedToken = ""
    @State private var hoverResetCount = 0

    private var selectedToken: String {
        if case .selection(let value) = settingsStore.pluginPreferences(for: pluginID)[fieldID],
           InstalledAppDiscovery.isValidSelectionToken(value) {
            return value
        }
        return defaultSelection
    }

    private var currentTitle: String {
        if let current = resolvedSelectedApp {
            return current.name
        }
        let displayKey = selectedToken.hasPrefix("/")
            ? URL(fileURLWithPath: selectedToken).deletingPathExtension().lastPathComponent
            : selectedToken
        return String(localized: "\(displayKey)（未安装）", bundle: .module)
    }

    private var selectionBinding: Binding<String> {
        Binding(
            get: { effectiveSelectedToken.isEmpty ? selectedToken : effectiveSelectedToken },
            set: { newToken in
                hoverResetCount &+= 1
                settingsStore.setPluginPreference(
                    value: .selection(newToken),
                    forPluginID: pluginID,
                    fieldID: fieldID
                )
                // 回读真源重建状态，避免损坏备份写锁期间 UI 乐观展示未保存值。
                rebuildMenuState()
            }
        )
    }

    var body: some View {
        SettingsRow(label, showsDivider: showsDivider) {
            Menu {
                Picker("", selection: selectionBinding) {
                    ForEach(menuEntries) { entry in
                        Label {
                            Text(entry.app.name)
                        } icon: {
                            Image(nsImage: entry.icon)
                        }
                        .tag(entry.token)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Button(String(localized: "选择其他应用…", bundle: .module)) {
                    hoverResetCount &+= 1
                    pickCustomApplication()
                }
            } label: {
                InstalledAppPickerLabel(
                    title: currentTitle,
                    icon: resolvedSelectedApp.map { AppIconCache.icon(for: $0.url) },
                    isMissing: resolvedSelectedApp == nil,
                    hoverResetCount: hoverResetCount
                )
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)
        }
        .onAppear {
            rebuildMenuState()
        }
        .onChange(of: discoveredApps) { _, _ in
            rebuildMenuState()
        }
        .onChange(of: selectedToken) { _, _ in
            rebuildMenuState()
        }
    }

    private func rebuildMenuState() {
        var entries: [MenuEntry] = discoveredApps.map { candidate in
            MenuEntry(
                token: InstalledAppDiscovery.selectionToken(for: candidate),
                app: candidate,
                icon: AppIconCache.icon(for: candidate.url)
            )
        }
        let token = selectedToken
        let resolved: DiscoveredApp?
        let activeToken: String
        if let existing = entries.first(where: { $0.token == token }) {
            resolved = existing.app
            activeToken = existing.token
        } else if let dynamic = InstalledAppDiscovery.resolveSelection(token) {
            if let sameApp = entries.first(where: { $0.app.url == dynamic.url }) {
                resolved = sameApp.app
                activeToken = sameApp.token
            } else {
                let dynamicEntry = MenuEntry(
                    token: token,
                    app: dynamic,
                    icon: AppIconCache.icon(for: dynamic.url)
                )
                entries.append(dynamicEntry)
                entries.sort {
                    $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending
                }
                resolved = dynamic
                activeToken = token
            }
        } else {
            resolved = nil
            activeToken = token
        }
        menuEntries = entries
        resolvedSelectedApp = resolved
        effectiveSelectedToken = activeToken
    }

    private func pickCustomApplication() {
        hoverResetCount &+= 1
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        guard panel.runModal() == .OK,
              let url = panel.url,
              let chosen = InstalledAppDiscovery.app(at: url, requireStandardRoot: false) else {
            return
        }
        let token = InstalledAppDiscovery.selectionToken(for: chosen)
        settingsStore.setPluginPreference(
            value: .selection(token),
            forPluginID: pluginID,
            fieldID: fieldID
        )
        rebuildMenuState()
        onDidSelectCustomApp()
    }
}

/// 隔离悬停态的自定义菜单按钮标签，避免鼠标划过时重算整份 `Menu` 列表。
private struct InstalledAppPickerLabel: View {
    let title: String
    let icon: NSImage?
    let isMissing: Bool
    let hoverResetCount: Int
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: FluidTheme.Panel.KEYCAP_SPACING + 2) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: AppIconCache.ICON_POINT_SIZE, height: AppIconCache.ICON_POINT_SIZE)
            } else {
                Image(systemName: "app.dashed")
                    .font(.system(size: FluidTheme.Panel.PLUGIN_ICON_FONT_SIZE))
                    .foregroundStyle(FluidTheme.Ink.caption)
                    .frame(width: AppIconCache.ICON_POINT_SIZE, height: AppIconCache.ICON_POINT_SIZE)
            }
            Text(title)
                .font(.system(size: FluidTheme.Panel.ROW_VALUE_FONT_SIZE, weight: .medium))
                .foregroundStyle(isMissing ? FluidTheme.Ink.error : FluidTheme.Ink.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: FluidTheme.Panel.INPUT_FIELD_WIDTH, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: FluidTheme.Panel.ROW_HINT_FONT_SIZE - 1, weight: .semibold))
                .foregroundStyle(FluidTheme.Ink.caption)
        }
        .padding(.horizontal, FluidTheme.Panel.INPUT_HORIZONTAL_PADDING)
        .padding(.vertical, FluidTheme.Panel.ACTION_CHIP_VERTICAL_PADDING + 1)
        .background(
            Capsule().fill(isHovering ? FluidTheme.Surface.actionHover : FluidTheme.Surface.action)
        )
        .contentShape(Capsule())
        .onHover { isHovering = $0 }
        .onChange(of: hoverResetCount) { _, _ in
            isHovering = false
        }
    }
}

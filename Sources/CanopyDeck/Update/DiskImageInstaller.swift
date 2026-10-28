import AppKit
import CanopyDeckKit
import Foundation
import SwiftUI

/// 从磁盘映像或「下载」、桌面里的散装应用拷进「应用程序」，再收走来源。
@MainActor
enum DiskImageInstaller {
    private static let installedName = "CanopyDeck.app"
    private static let applicationsPath = "/Applications/CanopyDeck.app"

    enum Relocation {
        case diskImage(sourceApp: URL, imagePath: URL)
        case looseCopy(URL)
    }

    static func isInstalled(_ bundle: URL) -> Bool {
        let path = bundle.standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications")
            .appendingPathComponent(installedName)
            .standardizedFileURL.path
        return path == applicationsPath || path == home
    }

    /// 启动参数里的收尾：弹出映像并丢掉 DMG，或丢掉桌面和「下载」里的旧副本。
    static func finishLaunchArguments() {
        let arguments = CommandLine.arguments
        if let path = value(AppLaunchArgument.finishInstall, in: arguments) {
            ejectAndTrash(imagePath: path)
        }
        if let path = value(AppLaunchArgument.trashSource, in: arguments) {
            trashLooseCopy(URL(fileURLWithPath: path))
        }
    }

    /// 当前进程在 AppTranslocation，且「应用程序」已有同版本副本时，从正式路径重开并结束转位进程。
    /// 返回真表示调用方必须停住（已安排重开，或重开失败已告警并退出），禁止继续用转位副本跑内核。
    @discardableResult
    static func relaunchFromApplicationsIfTranslocated() -> Bool {
        let bundle = Bundle.main.bundleURL
        guard isTranslocated(bundle) else { return false }
        let destination = URL(fileURLWithPath: applicationsPath)
        guard FileManager.default.fileExists(atPath: infoPlist(destination)),
              versionsMatch(destination) else {
            return false
        }
        do {
            try AppRelaunch.spawn(app: destination, arguments: [])
            NSApp.terminate(nil)
            return true
        } catch {
            alert(String(localized: "无法从「应用程序」重新打开，请到「应用程序」里打开 CanopyDeck。", bundle: .module))
            NSApp.terminate(nil)
            return true
        }
    }

    static func blockedMessage() -> String? {
        let bundle = Bundle.main.bundleURL
        if isInstalled(bundle) { return nil }
        // 转位且应用程序里已有副本：交给 relaunchFromApplicationsIfTranslocated，不把用户赶回 DMG。
        if isTranslocated(bundle),
           FileManager.default.fileExists(atPath: infoPlist(URL(fileURLWithPath: applicationsPath))),
           versionsMatch(URL(fileURLWithPath: applicationsPath)) {
            return nil
        }
        guard isTranslocated(bundle) || isDiskImage(bundle) else { return nil }
        switch mountedMatches().count {
        case 0:
            return String(localized: "安装包已经弹出，请重新打开 DMG 后再安装。", bundle: .module)
        case 1:
            return nil
        default:
            return String(localized: "有多份安装映像，请只保留一份后再打开。", bundle: .module)
        }
    }

    static func relocation() -> Relocation? {
        let bundle = Bundle.main.bundleURL
        if isInstalled(bundle) { return nil }
        let matches = mountedMatches()
        if matches.count == 1, let mounted = matches.first {
            return .diskImage(sourceApp: mounted.app, imagePath: mounted.image)
        }
        if matches.isEmpty, isLooseCopy(bundle) {
            return .looseCopy(bundle)
        }
        return nil
    }

    /// 先说明会装进「应用程序」并收走来源。取消则退出，不从映像里把应用跑起来。
    /// 同意后拷贝。成功则重新打开新副本并退出。拷贝失败时返回 false，调用方继续启动。
    /// 取消和成功都返回 true，调用方据此停住，不再把内核拉起来。
    @discardableResult
    static func installAndRelaunch(_ relocation: Relocation) -> Bool {
        guard confirmInstall(relocation) else {
            NSApp.terminate(nil)
            return true
        }
        let panel = installingPanel()
        let destination = URL(fileURLWithPath: applicationsPath)
        let source: URL
        let arguments: [String]
        switch relocation {
        case .diskImage(let sourceApp, let imagePath):
            source = sourceApp
            arguments = [AppLaunchArgument.finishInstall, imagePath.path]
        case .looseCopy(let bundle):
            source = bundle
            arguments = [AppLaunchArgument.trashSource, bundle.path]
        }
        // 拷贝堵住主线程。先空出这一帧，无边框提示才来得及画上。
        RunLoop.current.run(
            until: Date().addingTimeInterval(InstallingPanelMetrics.PAINT_TURN)
        )
        do {
            try copyApp(from: source, to: destination)
            try AppRelaunch.spawn(app: destination, arguments: arguments)
        } catch {
            panel.close()
            alert(error.localizedDescription)
            AppActivation.apply()
            return false
        }
        panel.close()
        NSApp.terminate(nil)
        return true
    }

    /// 先激活再 `runModal` 时，对话框会被打回普通层级，映像窗口盖在上面。
    /// 保持菜单栏策略，进模态循环后再抬到状态栏层。
    private static func confirmInstall(_ relocation: Relocation) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "安装 CanopyDeck", bundle: .module)
        alert.informativeText = confirmMessage(relocation)
        alert.addButton(withTitle: String(localized: "安装", bundle: .module))
        let cancel = alert.addButton(withTitle: String(localized: "取消", bundle: .module))
        cancel.keyEquivalent = "\u{1b}"
        orderAboveDiskImage(alert.window)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func confirmMessage(_ relocation: Relocation) -> String {
        let cleanup: String
        switch relocation {
        case .diskImage:
            cleanup = String(localized: "装好后会推出这张映像，并把安装包放进废纸篓。", bundle: .module)
        case .looseCopy:
            cleanup = String(localized: "装好后会把这份应用放进废纸篓。", bundle: .module)
        }
        var message = String(localized: "将把它放进「应用程序」。\(cleanup)", bundle: .module)
        if !SettingsStore.shared.settings.hasFinishedPermissionOnboarding {
            message += String(localized: "装好后会打开设置，引导允许辅助功能和访达。", bundle: .module)
        }
        return message
    }

    static func alert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "CanopyDeck"
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "好", bundle: .module))
        orderAboveDiskImage(alert.window)
        alert.runModal()
    }

    /// `runModal` 开始后才会定层级。提前设置会被打回普通窗口。
    private static func orderAboveDiskImage(_ window: NSWindow) {
        DispatchQueue.main.async {
            window.level = .statusBar
            window.orderFrontRegardless()
        }
    }

    /// 先拷到临时目录并确认包完整，再换上。换不上时把旧包放回原处。
    private static func copyApp(from source: URL, to destination: URL) throws {
        guard destination.standardizedFileURL.path == applicationsPath else {
            throw AppUpdateFailure(String(localized: "无法安装到应用程序文件夹", bundle: .module))
        }
        let fileManager = FileManager.default
        let stagingRoot = fileManager.temporaryDirectory
            .appendingPathComponent("canopydeck-install", isDirectory: true)
        let staged = stagingRoot.appendingPathComponent(installedName)
        do {
            if fileManager.fileExists(atPath: stagingRoot.path) {
                try fileManager.removeItem(at: stagingRoot)
            }
            try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            let copied = try AppCommand.run("/usr/bin/ditto", [source.path, staged.path])
            guard copied.status == 0, fileManager.fileExists(atPath: infoPlist(staged)) else {
                throw AppUpdateFailure(String(localized: "无法安装到应用程序文件夹", bundle: .module))
            }
        } catch {
            try? fileManager.removeItem(at: stagingRoot)
            throw AppUpdateFailure(String(localized: "无法安装到应用程序文件夹", bundle: .module))
        }
        let swapped = replaceBundle(at: destination, with: staged)
        try? fileManager.removeItem(at: stagingRoot)
        guard swapped, fileManager.fileExists(atPath: infoPlist(destination)) else {
            throw AppUpdateFailure(String(localized: "无法安装到应用程序文件夹", bundle: .module))
        }
    }

    /// 普通权限换不上时再请求管理员权限。失败会把旧包放回。
    /// 换包成功后一律剥隔离属性（DMG 安装与应用内更新共用，避免只修一条路径）。
    static func replaceBundle(at destination: URL, with staged: URL) -> Bool {
        let swapped = swapInstalledApp(staged: staged, destination: destination, privileged: false)
            || swapInstalledApp(staged: staged, destination: destination, privileged: true)
        guard swapped else { return false }
        // ditto / 下载解压会带上下载隔离属性；不剥掉时仍可能被判「已损坏」或反复转位。
        clearQuarantineTree(at: destination)
        return true
    }

    /// 去掉包上的 com.apple.quarantine，减轻 Gatekeeper「已损坏」与 AppTranslocation 循环。
    private static func clearQuarantineTree(at root: URL) {
        let attribute = "com.apple.quarantine"
        func clear(_ url: URL) {
            url.path.withCString { path in
                attribute.withCString { name in
                    _ = removexattr(path, name, 0)
                }
            }
        }
        clear(root)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }
        for case let item as URL in enumerator {
            clear(item)
        }
    }

    /// 旧包先挪到旁边。新包就位并确认 Info.plist 之后才丢掉旧包；否则放回去。
    private static func swapInstalledApp(staged: URL, destination: URL, privileged: Bool) -> Bool {
        let aside = staged.deletingLastPathComponent().appendingPathComponent("old.app")
        let stagedPath = shellQuote(staged.path)
        let destinationPath = shellQuote(destination.path)
        let asidePath = shellQuote(aside.path)
        let script = """
        if [ -e \(destinationPath) ]; then
          rm -rf \(asidePath)
          mv \(destinationPath) \(asidePath) || exit 1
        fi
        if mv \(stagedPath) \(destinationPath) && [ -f \(destinationPath)/Contents/Info.plist ]; then
          rm -rf \(asidePath)
          exit 0
        fi
        rm -rf \(destinationPath)
        if ditto \(stagedPath) \(destinationPath) && [ -f \(destinationPath)/Contents/Info.plist ]; then
          rm -rf \(asidePath)
          exit 0
        fi
        rm -rf \(destinationPath)
        if [ -e \(asidePath) ]; then
          mv \(asidePath) \(destinationPath) || exit 1
        fi
        exit 1
        """
        let result: (status: Int32, output: String, error: String)?
        if privileged {
            let prompt = appleQuote(String(localized: "CanopyDeck 需要管理员权限才能写入「应用程序」。", bundle: .module))
            let apple = "do shell script \(appleQuote(script)) with prompt \(prompt) with administrator privileges"
            result = try? AppCommand.run("/usr/bin/osascript", ["-e", apple])
        } else {
            result = try? AppCommand.run("/bin/sh", ["-c", script])
        }
        return result?.status == 0 && FileManager.default.fileExists(atPath: infoPlist(destination))
    }

    private static func infoPlist(_ app: URL) -> String {
        app.appendingPathComponent("Contents/Info.plist").path
    }

    private static func ejectAndTrash(imagePath: String) {
        let image = URL(fileURLWithPath: imagePath).standardizedFileURL
        guard isCurrentInstallImage(image) else { return }
        for mount in mountPoints(of: image) {
            _ = try? AppCommand.run("/usr/bin/hdiutil", ["detach", "-force", mount])
        }
        trash(image)
    }

    /// 启动参数里的路径必须是仍挂载、且里面这份应用版本与当前进程一致的 DMG。
    private static func isCurrentInstallImage(_ image: URL) -> Bool {
        guard image.pathExtension.compare("dmg", options: .caseInsensitive) == .orderedSame else { return false }
        return mountedMatches().contains { $0.image.standardizedFileURL == image }
    }

    private static func trashLooseCopy(_ bundle: URL) {
        guard isLooseCopy(bundle), bundle.lastPathComponent == installedName else { return }
        trash(bundle)
    }

    /// 自己移进废纸篓。`trashItem` 会通过访达同步等待，启动时既可能弹自动化授权，也会把后面的引导卡住。
    private static func trash(_ url: URL) {
        let fileManager = FileManager.default
        guard let trash = try? fileManager.url(
            for: .trashDirectory,
            in: .userDomainMask,
            appropriateFor: url,
            create: true
        ) else { return }
        let destination = uniqueTrashURL(trash, for: url)
        do {
            try fileManager.moveItem(at: url, to: destination)
        } catch {
            do {
                try fileManager.copyItem(at: url, to: destination)
            } catch {
                return
            }
            try? fileManager.removeItem(at: url)
        }
    }

    private static func uniqueTrashURL(_ trash: URL, for url: URL) -> URL {
        let fileManager = FileManager.default
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var candidate = trash.appendingPathComponent(url.lastPathComponent)
        var index = 2
        while fileManager.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = trash.appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    private static func mountedMatches() -> [(app: URL, image: URL)] {
        guard let images = try? mountedImages() else { return [] }
        let matches = images.compactMap { image -> (app: URL, image: URL)? in
            for mount in image.mountPoints {
                let app = URL(fileURLWithPath: mount).appendingPathComponent(installedName)
                guard versionsMatch(app) else { continue }
                return (app, URL(fileURLWithPath: image.imagePath))
            }
            return nil
        }
        return matches
    }

    private static func versionsMatch(_ app: URL) -> Bool {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plist) else { return false }
        let short = dict["CFBundleShortVersionString"] as? String
        let build = dict["CFBundleVersion"] as? String
        return short == AppVersion.short && build == AppVersion.build
    }

    private static func mountedImages() throws -> [(imagePath: String, mountPoints: [String])] {
        let result = try AppCommand.run("/usr/bin/hdiutil", ["info", "-plist"])
        guard result.status == 0, let data = result.output.data(using: .utf8) else { return [] }
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = root["images"] as? [[String: Any]] else {
            return []
        }
        return images.compactMap { image in
            guard let path = image["image-path"] as? String else { return nil }
            let entities = image["system-entities"] as? [[String: Any]] ?? []
            let mounts = entities.compactMap { $0["mount-point"] as? String }
            return (path, mounts)
        }
    }

    /// 同一路径可能出现两段记录，先出现的那段没有挂载点。要找真正挂着的那一段。
    private static func mountPoints(of image: URL) -> [String] {
        guard let images = try? mountedImages() else { return [] }
        let target = image.standardizedFileURL
        return images.flatMap { entry -> [String] in
            guard URL(fileURLWithPath: entry.imagePath).standardizedFileURL == target else { return [] }
            return entry.mountPoints
        }
    }

    private static func isDiskImage(_ bundle: URL) -> Bool {
        bundle.standardizedFileURL.path.hasPrefix("/Volumes/")
    }

    private static func isTranslocated(_ bundle: URL) -> Bool {
        bundle.standardizedFileURL.path.contains("/AppTranslocation/")
    }

    private static func isLooseCopy(_ bundle: URL) -> Bool {
        let parent = bundle.deletingLastPathComponent().standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads").standardizedFileURL
        let desktop = home.appendingPathComponent("Desktop").standardizedFileURL
        return parent == downloads || parent == desktop
    }

    private static func value(_ name: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func installingPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: InstallingPanelMetrics.WIDTH,
                height: InstallingPanelMetrics.HEIGHT
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        let host = NSHostingView(rootView: InstallingPanelView())
        host.frame = NSRect(x: 0, y: 0, width: InstallingPanelMetrics.WIDTH, height: InstallingPanelMetrics.HEIGHT)
        host.wantsLayer = true
        host.layer?.cornerRadius = FluidTheme.Panel.CARD_CORNER_RADIUS
        host.layer?.masksToBounds = true
        panel.contentView = host
        panel.setContentSize(host.frame.size)
        panel.center()
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
        return panel
    }

    private static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private enum InstallingPanelMetrics {
        static let WIDTH: CGFloat = 300
        static let HEIGHT: CGFloat = 72
        /// 拷贝开始前让出的时间。短于一帧时，无边框提示来不及画出来。
        static let PAINT_TURN: TimeInterval = 1.0 / 30.0
    }

    private static func appleQuote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// 映像里的应用拷进「应用程序」时的那一块。无边框，跟映像底图同一套黑。
private struct InstallingPanelView: View {
    var body: some View {
        Text("正在安装到应用程序文件夹", bundle: .module)
            .font(.system(size: FluidTheme.Panel.ROW_LABEL_FONT_SIZE, weight: .medium))
            .foregroundStyle(FluidTheme.Ink.primary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(FluidTheme.Canvas.page)
    }
}

import AppKit
import CanopyDeckKit
import Observation
import SwiftUI

/// 助手设置页的状态与 CLI 软链控制器，供精简后的集成页与权限页共享。
@MainActor
@Observable
final class AssistantSettingsModel {
    var cliStatus: AssistantCLILinker.LinkStatus = .notLinked
    var localBinOnPATH = true
    var probedLoginPATH: String?
    var bundledSkillDir: URL?
    var skillFileURL: URL?
    var note: (text: String, isFailure: Bool)?
    /// 提升至控制器层，避免切换「集成 / 权限」分段时丢失展开状态。
    var expandedPermissionPluginIDs: Set<String> = []

    @ObservationIgnored private var probeGeneration = 0
    @ObservationIgnored private var hasFinishedInitialShellProbe = false

    var cliPath: String {
        executablePath(named: "canopy")
    }

    var mcpPath: String {
        executablePath(named: "CanopyMCP")
    }

    var isMCPReadyForCopy: Bool {
        AssistantCLILinker.isUsableExecutable(at: mcpPath)
    }

    var isCLIReadyForCopy: Bool {
        AssistantCLILinker.isUsableExecutable(at: cliPath)
    }

    var isMCPTranslocated: Bool {
        AssistantCLILinker.isAppTranslocated(mcpPath)
    }

    var isSkillTranslocated: Bool {
        cliStatus == .appTranslocated
            || (bundledSkillDir.map { AssistantCLILinker.isAppTranslocated($0.path) } ?? false)
    }

    func refreshState(probeShell: Bool = false) {
        cliStatus = AssistantCLILinker.status(cliPath: cliPath)
        let immediatePATHMatch = AssistantCLILinker.isLocalBinOnPATH(additionalPATH: probedLoginPATH)
        if immediatePATHMatch || !probeShell || hasFinishedInitialShellProbe {
            localBinOnPATH = immediatePATHMatch
        }
        bundledSkillDir = AssistantCLILinker.resolveBundledSkillDirectory()
        skillFileURL = AssistantCLILinker.resolveBundledSkillFileURL()
        if probeShell {
            probeGeneration += 1
            let generation = probeGeneration
            Task { @MainActor [weak self] in
                let probed = await Task.detached(priority: .utility) {
                    AssistantCLILinker.probeLoginShellPATH()
                }.value
                // 忽略已过期探测；瞬态 nil 不覆盖此前已成功探测到的登录 PATH，但首次探测完成需落回真实结果。
                guard let self, generation == self.probeGeneration else { return }
                self.hasFinishedInitialShellProbe = true
                if let probed {
                    self.probedLoginPATH = probed
                }
                self.localBinOnPATH = AssistantCLILinker.isLocalBinOnPATH(additionalPATH: self.probedLoginPATH)
            }
        }
    }

    /// 优先选中链接或文件本身（含悬空软链）；不存在时退回已存在的父目录。
    func existingRevealURL(for url: URL) -> URL? {
        if (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil {
            return url
        }
        let parent = url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) {
            return parent
        }
        return nil
    }

    func copyNote(_ value: String, note message: String) {
        PasteboardHelper.copy(value)
        note = (message, false)
    }

    func copyMCPConfig() {
        guard isMCPReadyForCopy, let text = AssistantCLILinker.mcpConfigJSON(mcpPath: mcpPath) else {
            note = (String(localized: "生成 MCP 配置失败", bundle: .module), true)
            return
        }
        copyNote(text, note: String(localized: "已拷贝 MCP JSON 配置", bundle: .module))
    }

    func linkCLI() {
        switch AssistantCLILinker.linkCLI(cliPath: cliPath) {
        case .success(let outcome):
            switch outcome {
            case .created, .alreadyLinked:
                note = (String(localized: "已链接至 ~/.local/bin/canopy", bundle: .module), false)
            case .repairedDangling:
                note = (String(localized: "已修复失效软链并链接至 ~/.local/bin/canopy", bundle: .module), false)
            }
        case .failure(let error):
            note = (error.localizedDescription, true)
        }
        refreshState()
    }

    func unlinkCLI() {
        switch AssistantCLILinker.uninstallCLI(cliPath: cliPath) {
        case .success:
            note = (String(localized: "已卸载 ~/.local/bin/canopy", bundle: .module), false)
        case .failure(let error):
            note = (error.localizedDescription, true)
        }
        refreshState()
    }

    private func executablePath(named name: String) -> String {
        Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent(name)
            .path ?? ""
    }
}

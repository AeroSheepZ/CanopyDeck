import Foundation

/// 已经装到本机的外部工具。下次启动按这份记录再拉起，不重新下载。
public struct InstalledExternalTool: Codable, Equatable, Sendable, Identifiable {
    /// 设置里展示提交时保留的前缀长度。
    public static let COMMIT_PREFIX_LENGTH = 7

    /// `owner/repo`，用仓库接口返回的规范名。
    public var repository: String
    /// 安装时钉住的提交。
    public var commit: String
    public var id: String
    public var name: String
    /// Release 资源文件名，也是落盘后的文件名。
    public var executable: String
    /// `PermissionType` 的原始值。平台只对当前版本真正用到的项弹框。
    public var permissions: [String]
    public var serviceDependencies: [String]
    /// 为真时，第一条状态到来之前，常驻短指标不改用后面已经先到的状态。
    public var publishesStatus: Bool

    public init(
        repository: String,
        commit: String,
        id: String,
        name: String,
        executable: String,
        permissions: [String],
        serviceDependencies: [String],
        publishesStatus: Bool
    ) {
        self.repository = repository
        self.commit = commit
        self.id = id
        self.name = name
        self.executable = executable
        self.permissions = permissions
        self.serviceDependencies = serviceDependencies
        self.publishesStatus = publishesStatus
    }
}

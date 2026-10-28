import Foundation

/// 访达路径服务。工具按内核的访达钩子取用，不自己发 Apple Event。
@MainActor
final class FinderServicePlugin: CanopyPlugin {
    let id = "com.canopydeck.service.finder"
    let displayName = String(localized: "访达", bundle: .module)
    let isService = true

    func activate(_ kernel: Kernel) {
        kernel.hooks.finder = {
            do {
                let paths = try await FinderTargetResolver.resolve()
                return FinderContext(paths: paths, failure: nil)
            } catch let failure as FinderTargetResolver.Failure {
                return FinderContext(paths: [], failure: failure.message)
            } catch {
                return FinderContext(paths: [], failure: String(localized: "无法读取访达", bundle: .module))
            }
        }
    }

    func deactivate() {
        Kernel.shared.hooks.finder = nil
    }
}

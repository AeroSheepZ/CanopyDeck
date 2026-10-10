import Foundation

/// 访达路径服务。工具按内核上的闭包取用，不自己发 Apple Event。
@MainActor
final class FinderServicePlugin: CanopyPlugin {
    let id = "com.canopydeck.service.finder"
    let displayName = "访达"
    let isService = true

    func activate(_ kernel: Kernel) {
        kernel.resolveFinderTargets = {
            do {
                let paths = try await FinderTargetResolver.resolve()
                return FinderContext(paths: paths, failure: nil)
            } catch let failure as FinderTargetResolver.Failure {
                return FinderContext(paths: [], failure: failure.message)
            } catch {
                return FinderContext(paths: [], failure: "无法读取访达")
            }
        }
    }

    func deactivate() {
        Kernel.shared.resolveFinderTargets = nil
    }
}

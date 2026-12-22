import CoreGraphics
import Foundation

/// 拖拽摇晃检测器：水平或垂直任一轴在时间窗内达到指定方向反转次数即判定为摇晃。
public struct DragShakeDetector: Sendable {
    /// 单段有效位移阈值（点），低于该值视为微抖忽略。
    public static let MIN_SEGMENT_DISTANCE: CGFloat = 16.0
    /// 统计方向反转的时间窗口（秒），轻晃一下即可命中，同时避免慢速改向误触。
    public static let WINDOW_SECONDS: TimeInterval = 0.85
    /// 触发所需的方向反转次数（如右→左→右为 2 次）。
    public static let REQUIRED_REVERSALS = 2

    private struct AxisState: Sendable {
        var anchor: CGFloat?
        var direction = 0
        var reversals: [TimeInterval] = []

        mutating func reset() {
            anchor = nil
            direction = 0
            reversals.removeAll()
        }

        mutating func feed(value: CGFloat, at time: TimeInterval) -> Bool {
            guard let anchor else {
                self.anchor = value
                return false
            }
            let delta = value - anchor
            if abs(delta) >= DragShakeDetector.MIN_SEGMENT_DISTANCE {
                let nextDirection = delta > 0 ? 1 : -1
                if direction != 0, nextDirection != direction {
                    reversals.append(time)
                }
                direction = nextDirection
                self.anchor = value
            } else if (direction > 0 && value > anchor) || (direction < 0 && value < anchor) {
                // 朝同方向继续推进时更新极值锚点，确保后续反向位移从真实拐点起算。
                self.anchor = value
            }
            reversals.removeAll { time - $0 > DragShakeDetector.WINDOW_SECONDS }
            return reversals.count >= DragShakeDetector.REQUIRED_REVERSALS
        }
    }

    private var horizontal = AxisState()
    private var vertical = AxisState()

    public init() {}

    public mutating func reset() {
        horizontal.reset()
        vertical.reset()
    }

    /// 输入当前光标坐标与单调时间戳，若刚满足摇晃条件则返回 true 并重置。
    public mutating func feed(point: CGPoint, at time: TimeInterval) -> Bool {
        let hitX = horizontal.feed(value: point.x, at: time)
        let hitY = vertical.feed(value: point.y, at: time)
        guard hitX || hitY else { return false }
        reset()
        return true
    }
}

import CoreGraphics
import Testing
@testable import CanopyDeckKit

@Suite("暂存架拖拽摇晃检测")
struct ShelfShakeTests {
    @Test("直线拖拽和微抖不会误触发")
    func straightAndJitterDoNotTrigger() {
        var detector = DragShakeDetector()
        for step in 0..<20 {
            let point = CGPoint(x: Double(step * 40), y: 200)
            let hit = detector.feed(point: point, at: Double(step) * 0.04)
            #expect(!hit)
        }
        detector.reset()
        for step in 0..<10 {
            let x = step.isMultiple(of: 2) ? 100.0 : 108.0
            let hit = detector.feed(point: CGPoint(x: x, y: 200), at: Double(step) * 0.05)
            #expect(!hit)
        }
    }

    @Test("时间窗内往返轻晃两次折返即触发")
    func quickHorizontalShakeTriggers() {
        var detector = DragShakeDetector()
        let samples: [(CGFloat, Double)] = [
            (100, 0.00),
            (126, 0.08),
            (100, 0.16),
            (128, 0.24)
        ]
        var triggered = false
        for (x, t) in samples {
            if detector.feed(point: CGPoint(x: x, y: 200), at: t) {
                triggered = true
            }
        }
        #expect(triggered)
    }

    @Test("自然幅度的左右往返在窗口内即可触发")
    func naturalShakeTriggers() {
        var detector = DragShakeDetector()
        let samples: [(CGFloat, CGFloat, Double)] = [
            (625, 370, 4.24),
            (672, 409, 4.40),
            (797, 523, 4.52),
            (808, 548, 4.64),
            (673, 613, 4.80),
            (574, 624, 4.92),
            (498, 614, 5.04),
            (650, 646, 5.20),
            (1101, 635, 5.36),
            (803, 244, 5.52)
        ]
        var triggeredAt: Double?
        for (x, y, t) in samples {
            if detector.feed(point: CGPoint(x: x, y: y), at: t) {
                triggeredAt = t
                break
            }
        }
        #expect(triggeredAt == 5.20)
    }

    @Test("超时后的旧反转不会累积触发")
    func staleReversalsExpire() {
        var detector = DragShakeDetector()
        let samples: [(CGFloat, Double)] = [
            (100, 0.0),
            (140, 0.1),
            (90, 0.2),
            (140, 1.5)
        ]
        for (x, t) in samples {
            let hit = detector.feed(point: CGPoint(x: x, y: 100), at: t)
            #expect(!hit)
        }
    }
}

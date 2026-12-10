import AppKit
import Testing
@testable import CanopyDeckKit

@Suite("命令面板回归")
struct PaletteRegressionTests {
    @Test("面板盖住的点让开，没开或在框外不让")
    func occlusionYieldsOnlyInsideVisibleFrame() {
        let frame = NSRect(x: 100, y: 700, width: 440, height: 360)
        let inside = NSPoint(x: 200, y: 900)
        let outside = NSPoint(x: 20, y: 20)
        #expect(PaletteOcclusion.hitYields(paletteVisible: true, frame: frame, screenPoint: inside))
        #expect(!PaletteOcclusion.hitYields(paletteVisible: true, frame: frame, screenPoint: outside))
        #expect(!PaletteOcclusion.hitYields(paletteVisible: false, frame: frame, screenPoint: inside))
        #expect(!PaletteOcclusion.hitYields(paletteVisible: true, frame: nil, screenPoint: inside))
    }

    @Test("自己关上时先结束会话，结束会话再进来不会收第二次")
    @MainActor
    func closeCancelsSessionBeforeHideAndIgnoresReentry() {
        let gate = PaletteCloseGate()
        var order: [String] = []
        gate.perform(cancelSession: {
            order.append("cancel")
            gate.perform(cancelSession: { order.append("cancel-again") }, hide: { order.append("hide-again") })
        }, hide: {
            order.append("hide")
        })
        #expect(order == ["cancel", "hide"])
    }

    @Test("指标关掉后状态项还在，点图标仍算面板内，关面板仍要结束会话")
    func metricOffKeepsStatusItemLink() {
        #expect(StatusItemPaletteLink.clickOnItemIsInside(itemPresent: true))
        #expect(StatusItemPaletteLink.mustEndSessionOnClose(itemPresent: true))
        #expect(!StatusItemPaletteLink.clickOnItemIsInside(itemPresent: false))
        #expect(!StatusItemPaletteLink.mustEndSessionOnClose(itemPresent: false))
    }
}

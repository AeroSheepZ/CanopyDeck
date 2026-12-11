import Testing
@testable import CanopyDeckKit

@Suite("暂存架拖放认领")
struct ShelfApproachTests {
    @Test("已经展开的刘海暂存架不再认领关闭，这次新打开的才认领")
    func alreadyOpenShelfDoesNotClaimClose() {
        let already = ShelfApproach.NotchShelfAdmission.make(canPresent: true, alreadyExpandedShelf: true)
        let freshly = ShelfApproach.NotchShelfAdmission.make(canPresent: true, alreadyExpandedShelf: false)
        let declined = ShelfApproach.NotchShelfAdmission.make(canPresent: false, alreadyExpandedShelf: false)

        #expect(already.accepted)
        #expect(!already.openedByThisDrag)
        #expect(freshly.accepted)
        #expect(freshly.openedByThisDrag)
        #expect(!declined.accepted)

        #expect(!ShelfApproach.claimsNotchShelfClose(already))
        #expect(ShelfApproach.claimsNotchShelfClose(freshly))
        #expect(!ShelfApproach.claimsNotchShelfClose(declined))
    }

    @Test("没放下时，认领了就收起，只按住已经开着的只放开按住")
    func dragEndReleasesHoldWhenShelfWasAlreadyOpen() {
        #expect(ShelfApproach.notchDragEnd(
            claimedClose: false,
            notchHeld: true,
            dropped: false,
            sharePresented: false
        ) == .releaseHold)
        #expect(ShelfApproach.notchDragEnd(
            claimedClose: true,
            notchHeld: true,
            dropped: false,
            sharePresented: false
        ) == .collapse)
        #expect(ShelfApproach.notchDragEnd(
            claimedClose: true,
            notchHeld: true,
            dropped: true,
            sharePresented: false
        ) == .leaveIt)
        #expect(ShelfApproach.notchDragEnd(
            claimedClose: false,
            notchHeld: false,
            dropped: false,
            sharePresented: false
        ) == .leaveIt)
    }

    @Test("放弃的拖放不收别的屏上已经放下的暂存架，停用外壳才收")
    func abandonedDragDoesNotCollapseSettledShelf() {
        #expect(!IslandWindowCoordinator.shouldCollapseShelf(
            holdsShelfDrop: false,
            surfaceIsShelf: true,
            includeSettled: false
        ))
        #expect(IslandWindowCoordinator.shouldCollapseShelf(
            holdsShelfDrop: true,
            surfaceIsShelf: true,
            includeSettled: false
        ))
        #expect(IslandWindowCoordinator.shouldCollapseShelf(
            holdsShelfDrop: false,
            surfaceIsShelf: true,
            includeSettled: true
        ))
    }
}

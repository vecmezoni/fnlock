import XCTest
@testable import FnLock

final class FnLockTests: XCTestCase {
    func testApplyingCapsLockDisablePreservesOtherMappingsAndRestoresPrevious() {
        let tildeSwap = KeyMapping(src: 0x7_0000_0064, dst: 0x7_0000_0035)
        let capsToEscape = KeyMapping(src: KeyMapping.capsLock, dst: 0x7_0000_0029)

        let (updated, previous) = KeyMapping.applyingCapsLockDisable(to: [tildeSwap, capsToEscape])
        XCTAssertEqual(previous, capsToEscape)
        XCTAssertEqual(updated, [tildeSwap, .disableCapsLock])

        let extra = KeyMapping(src: 0x7_0000_00E6, dst: 0x7_0000_00E4)
        let restored = KeyMapping.restoringCapsLock(in: updated + [extra], previous: previous)
        XCTAssertEqual(restored, [tildeSwap, extra, capsToEscape])
    }

    func testRestoringCapsLockLeavesEmptyWhenNoneExisted() {
        let (updated, previous) = KeyMapping.applyingCapsLockDisable(to: [])
        XCTAssertNil(previous)
        XCTAssertEqual(updated, [.disableCapsLock])
        XCTAssertTrue(KeyMapping.restoringCapsLock(in: updated, previous: previous).isEmpty)
    }

    func testReapplyingCapsLockDisableIsIdempotent() {
        let (first, previous) = KeyMapping.applyingCapsLockDisable(to: [])
        let (second, _) = KeyMapping.applyingCapsLockDisable(to: first)
        XCTAssertEqual(second, [.disableCapsLock])
        XCTAssertTrue(KeyMapping.restoringCapsLock(in: second, previous: previous).isEmpty)
    }
}

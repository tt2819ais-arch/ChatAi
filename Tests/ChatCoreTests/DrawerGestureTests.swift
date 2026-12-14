import XCTest
@testable import ChatCore

final class DrawerGestureTests: XCTestCase {
    func testOnlyHorizontalDragAtLeftEdgeOpensHistory() {
        XCTAssertTrue(DrawerGesturePolicy.shouldOpen(from: 8, dx: 70, dy: 9, predictedX: 75))
        XCTAssertFalse(DrawerGesturePolicy.shouldOpen(from: 65, dx: 72, dy: 1, predictedX: 110))
        XCTAssertFalse(DrawerGesturePolicy.shouldOpen(from: 9, dx: 45, dy: 65, predictedX: 140))
        XCTAssertFalse(DrawerGesturePolicy.shouldOpen(from: 9, dx: -80, dy: 2, predictedX: -120))
    }

    func testFlickAndThreshold() {
        XCTAssertTrue(DrawerGesturePolicy.shouldOpen(from: 22, dx: 36, dy: 4, predictedX: 142))
        XCTAssertFalse(DrawerGesturePolicy.shouldOpen(from: 22, dx: 20, dy: 4, predictedX: 142))
        XCTAssertFalse(DrawerGesturePolicy.shouldOpen(from: 22, dx: 36, dy: 4, predictedX: 60))
    }

    func testOnlyHorizontalLeftSwipeCloses() {
        XCTAssertTrue(DrawerGesturePolicy.shouldClose(dx: -65, dy: 7, predictedX: -85))
        XCTAssertTrue(DrawerGesturePolicy.shouldClose(dx: -35, dy: 2, predictedX: -130))
        XCTAssertFalse(DrawerGesturePolicy.shouldClose(dx: -34, dy: 50, predictedX: -155))
        XCTAssertFalse(DrawerGesturePolicy.shouldClose(dx: 70, dy: 2, predictedX: 100))
    }
}


import CoreGraphics
import Foundation
import Testing
@testable import Deskling

struct PetPlacementTests {
    @Test
    func remembersPlacementAndHandlesDisconnectedDisplays() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let primary = CGRect(x: 0, y: 40, width: 1200, height: 800)
        let left = CGRect(x: -1200, y: 0, width: 1200, height: 900)
        let size = CGSize(width: 300, height: 270)
        let store = PetPositionStore(defaults: defaults)
        #expect(store.restoredOrigin(in: [primary], windowSize: size) == CGPoint(x: 876, y: 64))
        let saved = CGPoint(x: -750.5, y: 600)
        store.save(saved)
        let reopened = PetPositionStore(defaults: try #require(UserDefaults(suiteName: suite)))
        #expect(reopened.restoredOrigin(in: [primary, left], windowSize: size) == saved)
        #expect(reopened.restoredOrigin(in: [primary], windowSize: size) == CGPoint(x: 0, y: 570))
        #expect(reopened.restoredOrigin(in: [], windowSize: size) == nil)
        #expect(reopened.restoredOrigin(in: [primary, left], windowSize: size) == saved)
    }

    @Test
    func positionsWindowAtBottomTrailingWithDefaultMargin() {
        let visibleFrame = CGRect(x: 0, y: 40, width: 1_920, height: 1_040)
        let windowSize = CGSize(width: 180, height: 190)

        let origin = PetPlacement.bottomTrailingOrigin(
            in: visibleFrame,
            windowSize: windowSize
        )

        #expect(origin == CGPoint(x: 1_716, y: 64))
    }

    @Test
    func respectsDisplaysWithOffsetCoordinates() {
        let visibleFrame = CGRect(x: -1_280, y: 23, width: 1_280, height: 777)
        let windowSize = CGSize(width: 180, height: 190)

        let origin = PetPlacement.bottomTrailingOrigin(
            in: visibleFrame,
            windowSize: windowSize,
            margin: 16
        )

        #expect(origin == CGPoint(x: -196, y: 39))
    }

    @Test
    func clampsDraggedPositionToTheVisibleScreenArea() {
        let visibleFrame = CGRect(x: -1_280, y: 23, width: 1_280, height: 777)
        let windowSize = CGSize(width: 300, height: 270)

        #expect(
            PetPlacement.clampedOrigin(
                CGPoint(x: -1_500, y: -200),
                windowSize: windowSize,
                in: visibleFrame
            ) == CGPoint(x: -1_280, y: 23)
        )
        #expect(
            PetPlacement.clampedOrigin(
                CGPoint(x: 100, y: 900),
                windowSize: windowSize,
                in: visibleFrame
            ) == CGPoint(x: -300, y: 530)
        )
    }

    @Test
    func leavesAnInBoundsDraggedPositionUnchanged() {
        let origin = CGPoint(x: 420, y: 280)

        #expect(
            PetPlacement.clampedOrigin(
                origin,
                windowSize: CGSize(width: 300, height: 270),
                in: CGRect(x: 0, y: 40, width: 1_920, height: 1_040)
            ) == origin
        )
    }

    @Test
    func positionsChatAboveAPetNearTheBottom() {
        let position = ChatBubblePlacement.position(
            anchorFrame: CGRect(x: 820, y: 40, width: 180, height: 190),
            bubbleSize: CGSize(width: 380, height: 260),
            in: CGRect(x: 0, y: 0, width: 1_200, height: 800)
        )

        #expect(position.edge == .above)
        #expect(position.origin == CGPoint(x: 720, y: 240))
    }

    @Test
    func positionsChatBelowAPetNearTheTop() {
        let position = ChatBubblePlacement.position(
            anchorFrame: CGRect(x: 500, y: 600, width: 180, height: 190),
            bubbleSize: CGSize(width: 380, height: 260),
            in: CGRect(x: 0, y: 0, width: 1_200, height: 800)
        )

        #expect(position.edge == .below)
        #expect(position.origin == CGPoint(x: 400, y: 330))
    }

    @Test
    func positionsChatAboveAPetInTheMiddleAndClampsAtHorizontalEdges() {
        let visibleFrame = CGRect(x: 0, y: 0, width: 1_200, height: 800)
        let bubbleSize = CGSize(width: 380, height: 260)

        let leftPosition = ChatBubblePlacement.position(
            anchorFrame: CGRect(x: 40, y: 300, width: 180, height: 190),
            bubbleSize: bubbleSize,
            in: visibleFrame
        )
        let rightPosition = ChatBubblePlacement.position(
            anchorFrame: CGRect(x: 980, y: 300, width: 180, height: 190),
            bubbleSize: bubbleSize,
            in: visibleFrame
        )

        #expect(leftPosition.edge == .above)
        #expect(leftPosition.origin == CGPoint(x: 0, y: 500))
        #expect(rightPosition.edge == .above)
        #expect(rightPosition.origin == CGPoint(x: 820, y: 500))
    }

    @Test
    func clampsChatInsideAnOffsetVisibleFrameWhenNoCandidateFits() {
        let visibleFrame = CGRect(x: -1_280, y: 23, width: 1_280, height: 777)
        let bubbleSize = CGSize(width: 1_100, height: 700)
        let position = ChatBubblePlacement.position(
            anchorFrame: CGRect(x: -200, y: 80, width: 180, height: 190),
            bubbleSize: bubbleSize,
            in: visibleFrame
        )

        #expect(visibleFrame.contains(CGRect(origin: position.origin, size: bubbleSize)))
    }
}

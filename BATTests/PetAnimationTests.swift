import Foundation
import Testing
@testable import Deskling

struct PetAnimationTests {
    @Test
    func jumpMovesTheFeetThroughAnArcAndSettlesAtTheSameSize() {
        let takeoff = PaintedBATPose.takeoff
        let flight = PaintedBATPose.flightTime
        let crouch = PaintedBATPose.jump(at: takeoff / 2)
        #expect(crouch.lift == 0)
        #expect(crouch.compression > 0)

        let rising = PaintedBATPose.jump(at: takeoff + flight * 0.25)
        let apex = PaintedBATPose.jump(at: takeoff + flight * 0.5)
        let falling = PaintedBATPose.jump(at: takeoff + flight * 0.75)
        #expect(apex.lift == PaintedBATPose.apex)
        #expect(rising.lift > 0 && rising.lift < apex.lift)
        #expect(abs(falling.lift - rising.lift) < 0.001)
        #expect(rising.compression == 0 && apex.compression == 0 && falling.compression == 0)
        #expect(apex.rightWing < crouch.rightWing)
        let impact = PaintedBATPose.jump(at: takeoff + flight + 0.06)
        #expect(impact.lift == 0 && impact.compression > 0)
        let settled = PaintedBATPose.jump(at: PaintedBATPose.jumpDuration + 1)
        #expect(settled.lift == 0 && settled.compression == 0)
    }

    @Test
    func openPetsCompatibleAtlasLayoutIsComplete() {
        let descriptors = PetAnimationState.allCases.map(\.descriptor)

        #expect(descriptors.map(\.row) == Array(0...8))
        #expect(descriptors.map(\.frameCount) == [6, 8, 8, 4, 5, 8, 6, 6, 6])
        #expect(descriptors.map(\.frameCount).reduce(0, +) == 57)
    }

    @Test
    func frameSelectionStaysInsideAnimationBounds() {
        let animation = PetAnimationState.waving.descriptor

        for index in 0..<animation.frameCount {
            let date = Date(
                timeIntervalSinceReferenceDate: (Double(index) + 0.25) * animation.frameDuration
            )
            #expect(animation.frame(at: date) == index)
        }
    }

    @Test
    func demoLabelsDescribeEveryAnimationState() {
        #expect(Set(PetAnimationState.allCases.map(\.displayName)).count == 9)
        #expect(PetAnimationState.waiting.displayName == "Listening")
        #expect(PetAnimationState.running.displayName == "Speaking")
        #expect(PetAnimationState.review.displayName == "Thinking")
    }

    @Test
    func appearanceAndDisappearanceAreExactTimeReversals() {
        let startedAt = Date(timeIntervalSinceReferenceDate: 1_000)
        let show = PetAppearanceTransition(
            startProgress: 0,
            endProgress: 1,
            startedAt: startedAt
        )
        let hide = PetAppearanceTransition(
            startProgress: 1,
            endProgress: 0,
            startedAt: startedAt
        )

        for sample in 0...20 {
            let elapsed = show.duration * Double(sample) / 20
            let showProgress = show.progress(at: startedAt.addingTimeInterval(elapsed))
            let reverseHideProgress = hide.progress(
                at: startedAt.addingTimeInterval(hide.duration - elapsed)
            )

            #expect(abs(showProgress - reverseHideProgress) < 0.000_001)
        }
    }

    @Test
    func magicalVortexConcealsOnlyDuringTransformation() {
        let hidden = PetAppearanceVisualState(progress: 0)
        let midpoint = PetAppearanceVisualState(progress: 0.5)
        let visible = PetAppearanceVisualState(progress: 1)

        #expect(hidden.petOpacity == 0)
        #expect(hidden.vortexOpacity == 0)
        #expect(midpoint.vortexOpacity == 1)
        #expect(midpoint.vortexScale > 1)
        #expect(visible.petOpacity == 1)
        #expect(visible.vortexOpacity == 0)
    }

    @Test
    func interruptedTransitionKeepsConstantAnimationSpeed() {
        let transition = PetAppearanceTransition(
            startProgress: 0.25,
            endProgress: 1,
            startedAt: .now
        )

        #expect(abs(transition.duration - (PetAppearanceTransition.fullDuration * 0.75)) < 0.000_001)
    }
}

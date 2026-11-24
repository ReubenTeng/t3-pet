import Foundation
import Testing
@testable import T3PetCore

struct AnimationClockTests {
    @Test func loopsAtTheEnd() {
        #expect(AnimationClock.frameIndex(elapsed: 0, fps: 4, count: 4, loop: true) == 0)
        #expect(AnimationClock.frameIndex(elapsed: 0.26, fps: 4, count: 4, loop: true) == 1)
        #expect(AnimationClock.frameIndex(elapsed: 1, fps: 4, count: 4, loop: true) == 0)
    }

    @Test func holdsTheLastFrame() {
        #expect(AnimationClock.frameIndex(elapsed: 5, fps: 4, count: 4, loop: false) == 3)
        #expect(AnimationClock.frameIndex(elapsed: 5, fps: 4, count: 1, loop: true) == 0)
    }
}

import Foundation
import Testing
@testable import T3PetCore

struct PlacementTests {
    let main = CGRect(x: 0, y: 0, width: 800, height: 600)
    let second = CGRect(x: -640, y: 0, width: 640, height: 480)
    let size = CGSize(width: 64, height: 64)

    @Test func keepsSavedPositionOnAnotherScreen() {
        let saved = CGPoint(x: -120, y: 100)
        #expect(Placement.clampedOrigin(saved: saved, petSize: size, screens: [main, second], main: main) == saved)
    }

    @Test func resetsMissingOrPartialPosition() {
        for saved in [nil, CGPoint(x: -120, y: 100), CGPoint(x: 780, y: 100)] {
            #expect(Placement.clampedOrigin(saved: saved, petSize: size, screens: [main], main: main) == CGPoint(x: 712, y: 24))
        }
    }
}

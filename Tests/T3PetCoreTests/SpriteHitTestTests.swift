import Foundation
import Testing
import T3PetCore

struct SpriteHitTestTests {
    @Test func mirroringSwapsSpriteColumnsButNotRows() {
        let pixels = Data([
            0, 0, 0, 25, 0, 0, 0, 26, 0, 0, 0, 0,
            0, 0, 0, 255, 0, 0, 0, 0, 0, 0, 0, 0,
        ])

        func hits(_ point: CGPoint, mirrored: Bool) -> Bool {
            SpriteHitTest.contains(point, pixels: pixels, width: 2, height: 2, stride: 12, mirrored: mirrored)
        }

        let topLeft = CGPoint(x: 0.25, y: 0.75)
        let topRight = CGPoint(x: 0.75, y: 0.75)
        let bottomLeft = CGPoint(x: 0.25, y: 0.25)
        #expect(!hits(topLeft, mirrored: false))
        #expect(hits(topLeft, mirrored: true))
        #expect(hits(topRight, mirrored: false))
        #expect(!hits(topRight, mirrored: true))
        #expect(hits(bottomLeft, mirrored: false))
        #expect(!hits(bottomLeft, mirrored: true))
    }
}

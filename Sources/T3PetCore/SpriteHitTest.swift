import Foundation

package enum SpriteHitTest {
    package static func contains(_ normalized: CGPoint, pixels: Data, width: Int, height: Int,
                                 stride: Int, mirrored: Bool) -> Bool {
        let index = min(width - 1, Int(normalized.x * CGFloat(width)))
        let column = mirrored ? width - 1 - index : index
        let row = max(0, height - 1 - Int(normalized.y * CGFloat(height)))
        return pixels[row * stride + column * 4 + 3] >= 26
    }
}

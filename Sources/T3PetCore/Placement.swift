import Foundation

public enum Placement {
    public static func clampedOrigin(saved: CGPoint?, petSize: CGSize, screens: [CGRect], main: CGRect) -> CGPoint {
        if let saved, screens.contains(where: { $0.contains(CGRect(origin: saved, size: petSize)) }) {
            return saved
        }
        return CGPoint(x: max(main.minX, main.maxX - petSize.width - 24),
                       y: min(main.minY + 24, max(main.minY, main.maxY - petSize.height)))
    }
}

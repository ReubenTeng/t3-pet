import Foundation

public enum Placement {
    public static func clampedOrigin(_ origin: CGPoint, petSize: CGSize, in bounds: CGRect) -> CGPoint {
        CGPoint(x: max(bounds.minX, min(origin.x, bounds.maxX - petSize.width)),
                y: max(bounds.minY, min(origin.y, bounds.maxY - petSize.height)))
    }

    public static func clampedOrigin(saved: CGPoint?, petSize: CGSize, screens: [CGRect], main: CGRect) -> CGPoint {
        if let saved, screens.contains(where: { $0.contains(CGRect(origin: saved, size: petSize)) }) {
            return saved
        }
        return CGPoint(x: max(main.minX, main.maxX - petSize.width - 24),
                       y: min(main.minY + 24, max(main.minY, main.maxY - petSize.height)))
    }
}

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

    public static func clipped(frame: CGRect, in display: CGRect) -> (panel: CGRect, content: CGRect)? {
        let visible = frame.intersection(display)
        guard !visible.isEmpty else { return nil }
        let minX = max(display.minX, floor(visible.minX))
        let maxX = min(display.maxX, ceil(visible.maxX))
        let minY = max(display.minY, floor(visible.minY))
        let maxY = min(display.maxY, ceil(visible.maxY))
        let panel = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        guard !panel.isEmpty else { return nil }
        let content = CGRect(x: frame.minX - panel.minX, y: frame.minY - panel.minY,
                             width: frame.width, height: frame.height)
        return (panel, content)
    }
}

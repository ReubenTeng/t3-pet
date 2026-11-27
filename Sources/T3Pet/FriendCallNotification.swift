import Foundation
import T3PetCore

struct FriendCallNotification {
    static let name = Notification.Name("dev.t3pet.T3Pet.callFriend")
    private var nextCallAt = -TimeInterval.infinity

    struct Request: Sendable {
        let scene: FriendScene?

        init?(_ notification: Notification) {
            guard notification.name == FriendCallNotification.name, notification.userInfo?.isEmpty ?? true else { return nil }
            guard let object = notification.object else {
                scene = nil
                return
            }
            guard let name = object as? String, name.utf8.prefix(33).count <= 32 else { return nil }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            switch trimmed.lowercased() {
            case "", "random", "surprise": scene = nil
            default:
                guard let parsed = FriendScene.parse(trimmed) else { return nil }
                scene = parsed
            }
        }
    }

    mutating func accept(at time: TimeInterval, visitActive: Bool) -> Bool {
        guard !visitActive, time >= nextCallAt else { return false }
        nextCallAt = time + 2
        return true
    }
}

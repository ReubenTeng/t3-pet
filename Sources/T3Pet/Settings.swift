import AppKit

@MainActor
enum Settings {
    enum PetSize: String, CaseIterable {
        case small, medium, large

        var scale: CGFloat {
            switch self {
            case .small: 1
            case .medium: 1.5
            case .large: 2
            }
        }
    }

    static var petID: String {
        get { UserDefaults.standard.string(forKey: "petId") ?? "byte" }
        set { UserDefaults.standard.set(newValue, forKey: "petId") }
    }

    static var petSize: PetSize {
        get { PetSize(rawValue: UserDefaults.standard.string(forKey: "petSize") ?? "") ?? .small }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "petSize") }
    }

    static var hidden: Bool {
        get { UserDefaults.standard.bool(forKey: "petHidden") }
        set { UserDefaults.standard.set(newValue, forKey: "petHidden") }
    }

    static var wander: Bool {
        get { UserDefaults.standard.object(forKey: "wander") as? Bool ?? !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        set { UserDefaults.standard.set(newValue, forKey: "wander") }
    }

    static var friendVisits: Bool {
        get { UserDefaults.standard.object(forKey: "friendVisits") as? Bool ?? !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        set { UserDefaults.standard.set(newValue, forKey: "friendVisits") }
    }

    static var notifyNeedsInput: Bool {
        get { UserDefaults.standard.bool(forKey: "notifyNeedsInput") }
        set { UserDefaults.standard.set(newValue, forKey: "notifyNeedsInput") }
    }

    static var notifyHighLimits: Bool {
        get { UserDefaults.standard.object(forKey: "notifyHighLimits") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notifyHighLimits") }
    }

    static var notifyRunsFinish: Bool {
        get { UserDefaults.standard.bool(forKey: "notifyRunsFinish") }
        set { UserDefaults.standard.set(newValue, forKey: "notifyRunsFinish") }
    }

    static var origin: CGPoint? {
        get { UserDefaults.standard.string(forKey: "petOrigin").map(NSPointFromString) }
        set { UserDefaults.standard.set(newValue.map(NSStringFromPoint), forKey: "petOrigin") }
    }
}

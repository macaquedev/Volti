import Foundation

enum PencilPreferences {
    struct Choice<Value: RawRepresentable & Sendable>: Sendable where Value.RawValue == String {
        let key: String
        let fallback: Value

        func resolve(_ raw: String?) -> Value {
            raw.flatMap(Value.init(rawValue:)) ?? fallback
        }

        var current: Value { resolve(UserDefaults.standard.string(forKey: key)) }
    }

    static let exit = Choice(key: "setting.pencilAutoExit", fallback: Exit.never)
    static let tilt = "setting.pencilTilt"
    static let pressure = "setting.pencilPressure"
    static let anyTime = "setting.pencilSwitchAnyTime"
    static let hover = "setting.pencilHover"
    static let tap = Choice(key: "setting.pencilHoverTap", fallback: Tap.presets)
    static let pinch = "setting.pencilHoverPinch"
    static let swipe = Choice(key: "setting.pencilHoverSwipe", fallback: Swipe.history)

    enum Exit: String, CaseIterable {
        case short = "Short", long = "Long", never = "Never"
    }

    enum Tap: String, CaseIterable {
        case presets = "Preset picker", undo = "Undo", off = "Off"
    }

    enum Swipe: String, CaseIterable {
        case history = "Undo/redo", presets = "Previous/next preset", off = "Off"
    }

    static func enabled(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}

/// Session-local. Enabling the preference alone is not evidence of Pencil use.
enum PencilProtection {
    case disabled, waiting, pending, restricted, manualFingers

    // Idle release is documented, but the interval has not been measured.
    static let idleDelay = Duration.seconds(60)

    init(enabled: Bool, pencilStart: Bool) {
        self = enabled ? (pencilStart ? .restricted : .waiting) : .disabled
    }

    var showsHand: Bool { self == .restricted || self == .manualFingers }
    var monitorsIdle: Bool { self == .pending || self == .restricted }

    mutating func pencilContact() {
        if self == .waiting { self = .pending }
    }

    mutating func toggleHand() {
        guard showsHand else { return }
        self = self == .restricted ? .manualFingers : .restricted
    }

    /// Wait for the last touch to lift before reconfiguring a live canvas.
    mutating func settle(_ activity: PencilActivity) {
        if self == .pending && !activity.touching { self = .restricted }
    }

    mutating func releaseIfIdle(_ activity: PencilActivity, scheduled: PencilActivity) {
        guard self == .restricted, activity == scheduled, activity.isIdle else { return }
        self = .waiting
    }
}

/// Contact revisions invalidate both auto-exit and idle-release deadlines.
struct PencilActivity: Equatable {
    static let shortDelay = Duration.milliseconds(500)
    static let longDelay = Duration.seconds(2)
    // A contact can begin and end within one SwiftUI update. Distinguish
    // those two idle states so the original deadline cannot finish new work.
    private var revision = UUID()
    var exit = PencilPreferences.Exit.never {
        // Re-entering with the same delay is still a new session.
        didSet { revision = UUID() }
    }
    var touching = false {
        didSet { if touching != oldValue { revision = UUID() } }
    }
    var hovering = false {
        didSet { if hovering != oldValue { revision = UUID() } }
    }

    /// Disarm before attempting a save. A failure leaves the toolbar available.
    mutating func claimExit(for scheduled: Self) -> Bool {
        guard self == scheduled, delay != nil else { return false }
        exit = .never
        return true
    }

    var isIdle: Bool { !touching && !hovering }

    var delay: Duration? {
        guard isIdle else { return nil }
        switch exit {
        case .short: return Self.shortDelay
        case .long: return Self.longDelay
        case .never: return nil
        }
    }
}

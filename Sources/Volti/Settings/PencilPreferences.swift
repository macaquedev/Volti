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

/// A toolbar task sleeps only in a Pencil-started session between contacts.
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

    var delay: Duration? {
        guard !touching, !hovering else { return nil }
        switch exit {
        case .short: return Self.shortDelay
        case .long: return Self.longDelay
        case .never: return nil
        }
    }
}

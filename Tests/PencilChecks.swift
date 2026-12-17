import Foundation

@main
struct PencilChecks {
    static func main() {
        typealias Pref = PencilPreferences
        precondition(Pref.Exit.allCases.map(\.rawValue) == ["Short", "Long", "Never"])
        precondition(Pref.Tap.allCases.map(\.rawValue) == ["Preset picker", "Undo", "Off"])
        precondition(Pref.Swipe.allCases.map(\.rawValue) == ["Undo/redo", "Previous/next preset", "Off"])
        precondition(Pref.exit.key == "setting.pencilAutoExit")
        precondition(Pref.tap.key == "setting.pencilHoverTap")
        precondition(Pref.swipe.key == "setting.pencilHoverSwipe")
        for raw in [nil, "", "unknown"] as [String?] {
            precondition(Pref.exit.resolve(raw) == .never)
            precondition(Pref.tap.resolve(raw) == .presets)
            precondition(Pref.swipe.resolve(raw) == .history)
        }
        precondition(Pref.exit.resolve("Short") == .short)
        precondition(Pref.tap.resolve("Off") == .off)
        precondition(Pref.swipe.resolve("Off") == .off)
        var session = PencilActivity()
        precondition(session.delay == nil)
        for mode in Pref.Exit.allCases {
            session.exit = mode
            let expected: Duration? = switch mode {
            case .short: .milliseconds(500)
            case .long: .seconds(2)
            case .never: nil
            }
            for touching in [false, true] {
                for hovering in [false, true] {
                    session.touching = touching
                    session.hovering = hovering
                    precondition(session.delay == (touching || hovering ? nil : expected))
                }
            }
        }
        for mode in [Pref.Exit.short, .long] {
            var activity = PencilActivity()
            activity.exit = mode
            let pending = activity
            activity.touching = true
            precondition(!activity.claimExit(for: pending))
            activity.touching = false
            precondition(activity != pending && !activity.claimExit(for: pending))
            let afterContact = activity
            activity.hovering = true
            activity.hovering = false
            precondition(activity != afterContact && !activity.claimExit(for: afterContact))
            let beforeCancel = activity
            activity.exit = .never
            activity.exit = mode
            precondition(!activity.claimExit(for: beforeCancel))
            let beforeReentry = activity
            activity.exit = mode
            precondition(!activity.claimExit(for: beforeReentry))
            let beforeSwitch = activity
            activity = PencilActivity()
            activity.exit = mode
            precondition(!activity.claimExit(for: beforeSwitch))
            let current = activity
            precondition(activity.claimExit(for: current))
            precondition(activity.exit == .never && !activity.claimExit(for: current))
        }
        print("Pencil menus, idle delays, interrupted deadlines and single save attempts passed")
    }
}

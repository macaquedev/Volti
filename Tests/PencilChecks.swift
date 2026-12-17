import Foundation

@main
struct PencilChecks {
    static func main() {
        checkProtection()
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

    private static func checkProtection() {
        var activity = PencilActivity()
        var off = PencilProtection(enabled: false, pencilStart: true)
        off.pencilContact()
        off.settle(activity)
        precondition(off == .disabled && !off.showsHand)

        var manual = PencilProtection(enabled: true, pencilStart: false)
        activity.hovering = true
        manual.settle(activity)
        precondition(manual == .waiting && !manual.showsHand)
        activity.hovering = false
        activity.touching = true
        manual.pencilContact()
        manual.settle(activity)
        precondition(manual == .pending && !manual.showsHand)
        activity.touching = false
        manual.settle(activity)
        precondition(manual == .restricted && manual.showsHand && activity.delay == nil)

        let deadline = activity
        activity.touching = true
        activity.touching = false
        manual.releaseIfIdle(activity, scheduled: deadline)
        precondition(manual == .restricted)
        activity.hovering = true
        manual.releaseIfIdle(activity, scheduled: activity)
        precondition(manual == .restricted)
        activity.hovering = false
        manual.toggleHand()
        manual.pencilContact()
        manual.settle(activity)
        manual.releaseIfIdle(activity, scheduled: activity)
        precondition(manual == .manualFingers && manual.showsHand)
        manual.toggleHand()
        precondition(manual == .restricted)
        manual.releaseIfIdle(activity, scheduled: activity)
        precondition(manual == .waiting && !manual.showsHand)

        let oldSession = activity
        activity.exit = .never
        var started = PencilProtection(enabled: true, pencilStart: true)
        started.releaseIfIdle(activity, scheduled: oldSession)
        precondition(started == .restricted && started.showsHand)
        print("Pencil protection, manual entry, hand override and idle release passed")
    }
}

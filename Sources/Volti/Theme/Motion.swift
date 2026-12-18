import SwiftUI
import UIKit

// Every animation timing lives here, fitted frame-by-frame to forScore recordings (docs/ANIMATIONS.md).
// `nil` means forScore changes the state with no animation.
enum Motion {
    // Reader chrome
    static let chromeDuration: TimeInterval = 0.2
    static let chrome: Animation = .easeInOut(duration: chromeDuration)
    static let chromeCurve: UIView.AnimationOptions = .curveEaseInOut
    static let annotateEnter: Animation = .easeInOut(duration: 0.15)
    static let annotateExit: Animation? = nil
    static let utilityPanelOpen: Animation? = nil
    static let utilityPanelClose: Animation = .easeInOut(duration: 0.21)

    // Sidebars (Scores, Bookmarks, Setlists, Tools) and their dimming scrim
    static let sidebarOpen: Animation = .spring(response: 0.34, dampingFraction: 1)
    static let sidebarClose: Animation = .spring(response: 0.42, dampingFraction: 1)
    static let sidebarDock: Animation = sidebarOpen

    // Search, Settings-style cards and Services rise from the bottom edge
    static let sheetOpen: Animation = .timingCurve(0.27, 1, 0.41, 0.98, duration: 0.45)
    static let sheetClose: Animation = .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.32)

    // Metadata enters more gradually than the smaller cards.
    static let metadataOpen: Animation = .timingCurve(0.58, 0, 0.28, 1, duration: 0.47)
    static let metadataClose: Animation = .timingCurve(0.42, 0, 0.25, 1, duration: 0.42)
    static let coverReveal: Animation = .easeOut(duration: 0.2)

    // Display Options
    static let displayOptionsOpen: Animation = .easeOut(duration: 0.28)
    static let displayOptionsClose: Animation = .easeInOut(duration: 0.18)

    // Page turns
    static let pageTurnDuration: TimeInterval = 0.16
    static let pageSlideDuration: TimeInterval = 0.215

    /// The sheet is opaque once at least half its width is on screen.
    static func pageSlide(offset: CGFloat, entering: Bool) -> CAAnimation {
        let travel = CABasicAnimation(keyPath: "transform.translation.x")
        travel.fromValue = entering ? offset : 0
        travel.toValue = entering ? 0 : offset
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = entering ? [0, 1, 1] : [1, 1, 0]
        let group = CAAnimationGroup()
        group.duration = pageSlideDuration
        travel.duration = group.duration
        fade.duration = group.duration
        group.animations = [travel, fade]
        group.timingFunction = CAMediaTimingFunction(name: .default)
        return group
    }

    static let pageCurlEasing: UnitCurve = .easeOut
    static let pageCurlCommitProgress: CGFloat = 0.3
    static let pageCurlCommitVelocity: CGFloat = 600

    static func pageCurlSettle(remaining fraction: CGFloat) -> TimeInterval {
        max(0.06, pageTurnDuration * Double(min(1, max(0, fraction))))
    }

    // In-panel details
    static let editToggle: Animation = .easeInOut(duration: 0.2)
    static let layersPanel: Animation = .easeInOut(duration: 0.25)
    static let disclosure: Animation = .snappy
    static let reorder: Animation = .snappy
    static func beatFlash(tempo: Double) -> LinearKeyframe<Double> {
        LinearKeyframe(0, duration: 60 / max(1, tempo), timingCurve: .easeInOut)
    }
    static let metronomeFlash: Animation = .easeOut(duration: 0.18)
    static let tunerNeedle: Animation = .easeOut(duration: 0.12)
    static let pitchNote: Animation = .spring(duration: 0.3)
    static let faceTracking: Animation = .linear(duration: 0.08)
    static let faceIndicator: Animation = .easeOut(duration: 0.15)

    static func sidebar(opening: Bool) -> Animation { opening ? sidebarOpen : sidebarClose }
    static func sheet(opening: Bool) -> Animation { opening ? sheetOpen : sheetClose }
    static func displayOptions(opening: Bool) -> Animation { opening ? displayOptionsOpen : displayOptionsClose }

    static func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }
}

import Foundation

@main
enum ScoreNoteSessionChecks {
    static func main() {
        var origin = ScoreNoteSession(), sibling = ScoreNoteSession()
        let initial = ScoreNote(text: "Cue", remind: true)
        let revised = ScoreNote(text: "Wait", remind: true)
        let quiet = ScoreNote(text: "Wait", remind: false)
        sibling.visit(1) { _ in initial }
        origin.apply(revised, page: 1, present: true)
        sibling.apply(revised, page: 1, present: false)
        precondition(origin.visible?.text == "Wait" && sibling.visible?.text == "Wait")

        sibling.dismiss()
        sibling.apply(initial, page: 1, present: false)
        sibling.visit(1) { _ in preconditionFailure("Text edits must not re-arm a reminder") }
        precondition(sibling.visible == nil)

        sibling.visit(2) { _ in initial }
        sibling.apply(quiet, page: 1, present: false)
        sibling.apply(revised, page: 1, present: false)
        precondition(sibling.visible?.page == 2)
        sibling.visit(1) { _ in revised }
        precondition(sibling.visible?.text == "Wait")
        sibling.apply(ScoreNote(), page: 1, present: false)
        precondition(sibling.visible == nil)
        sibling.apply(initial, page: 1, present: false)
        precondition(sibling.visible == nil)
        sibling.visit(1) { _ in initial }
        precondition(sibling.visible?.text == "Cue")
        var item = ScoreNoteSession()
        sibling.visit(2) { _ in initial }
        sibling.showButton("Pause", page: 1)
        item.continueVisit(to: 1, from: sibling)
        precondition(item.visible == nil && sibling.visible?.text == "Pause")
        item.visit(1) { _ in preconditionFailure("Replayed the parent reminder in an Item") }
        item.visit(2) { _ in revised }
        precondition(item.visible?.text == "Wait")
        item.apply(quiet, page: 1, present: false)
        item.visit(1) { _ in initial }
        precondition(item.visible?.text == "Cue")
        var unseen = ScoreNoteSession()
        unseen.continueVisit(to: 3, from: sibling)
        unseen.visit(3) { _ in revised }
        precondition(unseen.visible?.text == "Wait")

        var buttons = ScoreNoteSession()
        buttons.showButton("Take repeat", page: 1)
        let first = buttons.visible!
        precondition(first.text == "Take repeat" && first.duration == .seconds(8))
        buttons.showButton("Take repeat", page: 1)
        precondition(buttons.visible != first, "A second tap must restart the timeout")
        buttons.apply(quiet, page: 1, present: false)
        precondition(buttons.visible?.text == "Take repeat")
        buttons.visit(2) { _ in ScoreNote() }
        precondition(buttons.visible == nil)
        buttons.visit(1) { _ in initial }
        precondition(buttons.visible?.text == initial.text && buttons.visible?.duration == .seconds(5))
        buttons.showButton("Coda", page: 1)
        buttons.dismiss()
        buttons.visit(1) { _ in preconditionFailure("Button note re-armed a page reminder") }
        precondition(buttons.visible == nil)
        print("PASS: independent, repeatable page button messages and page transitions")
        print("PASS: page-local reminder updates, dismissal, deletion and cross-window re-arming")
    }
}

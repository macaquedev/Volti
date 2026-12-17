struct ExampleScore: Identifiable {
    var id: Int64?
    var title: String = ""
}

let scores = [1, 2, 3, 1, nil].map { ExampleScore(id: $0) }
struct UnreadScore: Identifiable {
    var id: Int64? { preconditionFailure("Empty selections should not scan visible scores") }
}
var images = OrderedSelection(["green", "pink", "green"])
precondition(images.order == ["green", "pink"])
images.toggle("green")
images.toggle("green")
precondition(images.order == ["pink", "green"])
images.subtract(["pink"])
precondition(images.order == ["green"] && !images.contains("pink"))

var selection = ScoreSelection()
selection.toggle(nil)
precondition(!selection.contains(nil) && selection.isEmpty)
precondition(selection.selected(in: [UnreadScore()]).isEmpty)

selection.toggle(3)
selection.toggle(1)
selection.toggle(2)
precondition(selection.selected(in: scores).map(\.id) == [3, 1, 2])
selection.toggle(1)
selection.toggle(1)
precondition(selection.selected(in: scores).map(\.id) == [3, 2, 1])
precondition(selection.selected(in: [scores[0], scores[2]]).map(\.id) == [3, 1])
selection.selectAll(scores)
precondition(selection.selected(in: scores).map(\.id) == [1, 2, 3])

// Select All replaces prior taps. A repeated ID keeps its first position and latest visible row.
let recent = [ExampleScore(id: 2, title: "First"), ExampleScore(id: nil, title: "Draft"),
              ExampleScore(id: 3, title: "Other"), ExampleScore(id: 2, title: "Latest")]
selection.selectAll(recent)
precondition(!selection.contains(1) && selection.contains(2) && selection.contains(3))
precondition(selection.selected(in: recent).map(\.title) == ["Latest", "Other"])
selection.toggle(3)
precondition(selection.selected(in: recent).map(\.title) == ["Latest"])
selection.selectAll([scores[4]])
precondition(selection.isEmpty)

precondition(MetadataLists.adding(["BACH", "Vivaldi", "Vivaldi"], to: ["Bach"]) == "Bach, Vivaldi")
precondition(MetadataLists.adding([], to: ["Organ"]) == "Organ")
precondition(MetadataLists.adding([], to: []) == nil)
print("Passed ordered selection, filtered rows, repeated recents and additive metadata")

// Simulate jumping to S, returning to #, then pulling the title back into view.
for (offset, pinned) in [(0, false), (4300, true), (58, true), (52, true), (51, false), (0, false), (-20, false)] {
    let header = ScoreListLayout.headerOffset(CGFloat(offset))
    precondition(ScoreListLayout.pinsSegments(at: header, showingFind: false) == pinned)
    precondition(header >= 0)
}
precondition(ScoreListLayout.pinnedTop + 38 < ScoreListLayout.topInset)
precondition(!ScoreListLayout.pinsSegments(at: 58, showingFind: true))
precondition(ScoreListLayout.pinsSegments(at: ScoreListLayout.headerOffset(4300), showingFind: true))
print("Passed All Scores index clearance, title restoration and Find offset")

// Compact Rearrange picker and the existing full-height score / setlist lists.
for hasHash in [true, false] {
    let alphabet = (hasHash ? ["#"] : []) + "ABCDEFGHIJKLMNOPQRSTUVWXY".map(String.init)
    for capacity in [nil, 16, 9, 2] as [Int?] {
        let strip = AlphabetIndexLayout(alphabet, capacity: capacity)
        let labels = (0..<strip.count).map { strip.label(at: $0) }
        precondition(labels.first == alphabet.first && labels.last == alphabet.last)
        if capacity == nil { precondition(labels == alphabet) }
        else { precondition(labels.contains("•")) }
        let reached = stride(from: CGFloat(-1), through: CGFloat(strip.count + 1), by: 0.01)
            .compactMap { strip.letter(at: $0) }
        precondition(Set(reached) == Set(alphabet))
        for (slot, text) in labels.enumerated() where text != "•" {
            precondition(strip.letter(at: CGFloat(slot) + 0.5) == text)
        }
    }
}
precondition(AlphabetIndexLayout([]).letter(at: 0) == nil)
precondition(AlphabetIndexLayout(["A"]).letter(at: 99) == "A")
let ratings = AlphabetIndexLayout(["★★★★", "★★", "×"])
precondition((0..<ratings.count).map { ratings.label(at: $0, dots: true) } == ["•", "•", "×"])
precondition(ratings.letter(at: 0.5) == "★★★★" && ratings.letter(at: 1.5) == "★★")
precondition(ratings.letter(at: 2.5) == "×")
precondition(AlphabetIndexLayout.isVisible(sectionCount: 2, dots: true, searching: true))
precondition(!AlphabetIndexLayout.isVisible(sectionCount: 1, dots: true, searching: false))
precondition(!AlphabetIndexLayout.isVisible(sectionCount: 4, dots: false, searching: false))
precondition(AlphabetIndexLayout.isVisible(sectionCount: 24, dots: false, searching: false))
print("Passed compact picker index, all drag targets, full lists, empty and single-letter sections")

// Rearrange inserts scores in tap order even after sorting the library.
// A score that is no longer available must not be inserted.
let available = [Int64(1): scores[0], Int64(3): scores[2]]
selection = ScoreSelection()
selection.toggle(3)
selection.toggle(1)
selection.toggle(2)
precondition(selection.selected(byID: available).map(\.id) == [3, 1])
selection.selectAll([scores[0], scores[2], scores[3]])
precondition(selection.selected(byID: available).map(\.id) == [1, 3])
selection = ScoreSelection()
precondition(selection.selected(byID: available).isEmpty)


precondition(PaperTemplate.builtIn == [.blank, .staves8, .staves10, .doubleStaff, .tripleStaff, .piano])
var selected: PaperTemplate?
PaperTemplate.blank.toggle(&selected)
PaperTemplate.staves8.toggle(&selected)
precondition(selected == .staves8)
PaperTemplate.staves8.toggle(&selected)
precondition(selected == nil)
let paper = PaperTemplate.bounds.size
precondition(paper == CGSize(width: 612, height: 792))
let eight = PaperTemplate.staves8.layout!
precondition(eight.systems.flatMap { $0 } == [81, 167.6, 254.1, 340.7, 427.3, 513.9, 600.4, 687])
precondition(eight.left == 49 && eight.right == 576 && eight.gap == 6 && eight.weight == 0.7)
for option in PaperTemplate.builtIn {
    guard let layout = option.layout else {
        precondition(option == .blank)
        continue
    }
    precondition(layout.lines == 5)
    let tops = layout.systems.flatMap { $0 }
    precondition(tops.first! >= 0 && tops.last! + layout.staffHeight <= paper.height)
    for (a, b) in zip(tops, tops.dropFirst()) { precondition(a + layout.staffHeight < b) }
}
print("Passed ordered Rearrange insert, template switching and deselection, staff geometry and paper bounds")

precondition(ScoreDotIndex.target(at: 0, itemCount: 0) == nil)
for count in [1, 3, 21, 541] {
    let targets = stride(from: CGFloat(-1), through: CGFloat(ScoreDotIndex.count + 1), by: 0.01)
        .compactMap { ScoreDotIndex.target(at: $0, itemCount: count) }
    precondition(targets == targets.sorted() && Set(targets) == Set(0..<count))
}
precondition(ScoreDotIndex.target(at: 10.5, itemCount: 101) == 50)
print("Passed flat score index endpoints, midpoint and continuous drag")

// The cached order and its section headings must use the same preference.
struct Score: Identifiable {
    let id: Int
    let title: String
}
let sample = ["Arthur Milner", "The Anglican Hymn Book", "Andrew Carter", "3 Songs", "A Étude", "An ÉTUDE"]
    .enumerated().map { Score(id: $0.offset, title: $0.element) }
for smart in [true, false] {
    let sorted = SortKey.ordered(sample, ignoreArticles: smart)
    let sections = SectionBuilder.sections(from: sorted, ignoreArticles: smart)
    precondition(sections.map(\.letter) == (smart ? ["#", "A", "E"] : ["#", "A", "T"]))
    precondition(sections.flatMap(\.rows).map(\.id) == sorted.map(\.id))
    precondition(sorted.filter { $0.id < 3 }.map(\.id) == (smart ? [2, 1, 0] : [2, 0, 1]))
    let single = SectionBuilder.sections(from: [sample[1]], ignoreArticles: smart)
    precondition(single.first?.letter == (smart ? "A" : "T"))
}
precondition(SortKey.title("  tHe Work  ", ignoreArticles: true) == "Work")
precondition(SortKey.title("  Theme  ", ignoreArticles: true) == "Theme")
precondition(SortKey.title("  An   Anthem  ", ignoreArticles: true) == "Anthem")
let ties = ["The Aria", "Aria", "A Aria", "Aria"].enumerated().map { Score(id: $0.offset, title: $0.element) }
var keyReads = 0
let sortedTies = SortKey.ordered(ties, ignoreArticles: true, by: { keyReads += 1; return $0.title })
precondition(sortedTies.map(\.id) == [2, 1, 3, 0] && keyReads == ties.count)
print("Passed article sorting, section changes with stable IDs, accents and numeric headings")

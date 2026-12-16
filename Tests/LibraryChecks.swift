struct ExampleScore: Identifiable {
    var id: Int64?
}

let scores = [1, 2, 3, 1, nil].map { ExampleScore(id: $0) }
var selection = ScoreSelection()
selection.toggle(3)
selection.toggle(1)
selection.toggle(2)
precondition(selection.selected(in: scores).map(\.id) == [3, 1, 2])
selection.toggle(1)
selection.toggle(1)
precondition(selection.selected(in: scores).map(\.id) == [3, 2, 1])
precondition(selection.selected(in: [scores[0], scores[2]]).map(\.id) == [3, 1])
selection.selectAll(scores.compactMap(\.id))
precondition(selection.selected(in: scores).map(\.id) == [1, 2, 3])
precondition(MetadataLists.adding(["BACH", "Vivaldi", "Vivaldi"], to: ["Bach"]) == "Bach, Vivaldi")
precondition(MetadataLists.adding([], to: ["Organ"]) == "Organ")
precondition(MetadataLists.adding([], to: []) == nil)
print("Passed ordered selection, filtered rows, repeated recents and additive metadata")

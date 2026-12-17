import SwiftUI

/// Present only changes in the validated plan, including Items whose parent did not change.
struct CSVPreviewDetails: View {
    let plan: MetadataCSV.Plan
    let originals: [Score]

    var body: some View {
        let names = files
        let before = Dictionary(originals.lazy.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
        let edits = Dictionary(grouping: plan.edits, by: \.documentFilename)
        let additions = Dictionary(grouping: plan.additions, by: \.documentFilename)
        let removals = Dictionary(grouping: plan.removals, by: \.documentFilename)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if names.isEmpty { Text("No usable data found") }
                ForEach(names, id: \.self) { name in
                    let lines = details(edits: edits[name] ?? [], added: additions[name] ?? [],
                                        removed: removals[name] ?? [], before: before)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: name + ":")
                        ForEach(lines.indices, id: \.self) { index in
                            let line = lines[index]
                            line.text
                                .font(.system(size: 13))
                                .frame(minHeight: 18)
                                .padding(.leading, 24 + CGFloat(line.depth) * 28)
                        }
                    }
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.panel.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
        }
    }

    private var files: [String] {
        var seen = Set<String>()
        return [plan.edits, plan.additions, plan.removals].flatMap { scores in
            scores.compactMap { seen.insert($0.documentFilename).inserted ? $0.documentFilename : nil }
        }
    }

    private typealias Line = (depth: Int, text: Text)

    private func details(edits: [Score], added: [Score], removed: [Score], before: [String: Score]) -> [Line] {
        let accent = Theme.panel.accent
        let muted = accent.opacity(0.5)
        var lines: [Line] = []

        func page(_ index: Int?) -> String? {
            guard let index, (0..<Int.max).contains(index) else { return nil }
            return String(index + 1)
        }

        func changes(_ score: Score, depth: Int) {
            guard let original = before[score.filename], original.id == score.id else {
                lines.append((depth, Text("Original unavailable")))
                return
            }
            func change(_ label: String, _ old: String?, _ new: String?) {
                guard old != new else { return }
                let previous = Text(verbatim: old ?? "None").foregroundColor(depth == 0 ? muted : accent)
                let next = Text(verbatim: new ?? "None").foregroundColor(accent)
                let line = Text("\(label): \(previous) › \(next)")
                lines.append((depth, depth == 0 ? line : line.foregroundColor(accent)))
            }
            func duration(_ seconds: Int?) -> String? {
                // Keep a change between missing and explicit zero visible.
                if seconds == nil && (original.durationSeconds == 0 || score.durationSeconds == 0) { return nil }
                return Duration.seconds(seconds ?? 0).formatted(.time(pattern: .minuteSecond))
            }
            change("Title", original.title, score.title)
            change("Start Page", page(original.bookmarkStart), page(score.bookmarkStart))
            change("End Page", page(original.bookmarkEnd), page(score.bookmarkEnd))
            change("Composers", original.composer, score.composer)
            change("Genres", original.genres, score.genres)
            change("Tags", original.tags, score.tags)
            change("Labels", original.labels, score.labels)
            change("Reference", original.reference, score.reference)
            change("Rating", String(original.rating), String(score.rating))
            change("Difficulty", String(original.difficulty), String(score.difficulty))
            change("Duration", duration(original.durationSeconds), duration(score.durationSeconds))
            change("Tempo", original.tempo.map(String.init), score.tempo.map(String.init))
            change("Key", original.musicalKey, score.musicalKey)
        }

        func group(_ title: String, _ items: [Score], updating: Bool = false) {
            guard !items.isEmpty else { return }
            lines.append((1, Text(verbatim: title + ": {").foregroundColor(muted)))
            for item in items {
                var name = item.title
                if !updating, let start = page(item.bookmarkStart), let end = page(item.bookmarkEnd) {
                    name += " (\(start)–\(end))"
                }
                lines.append((2, Text(verbatim: name).foregroundColor(accent)))
                if updating { changes(item, depth: 3) }
            }
            lines.append((1, Text(verbatim: "}").foregroundColor(muted)))
        }

        let updated = edits.filter(\.isItemBookmark)
        if let parent = edits.first(where: { !$0.isBookmark }) { changes(parent, depth: 0) }
        if !added.isEmpty || !removed.isEmpty || !updated.isEmpty {
            lines.append((0, Text("Bookmarks:")))
            group("Added", added)
            group("Removed", removed)
            group("Updated", updated, updating: true)
        }
        return lines
    }
}

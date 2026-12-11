import SwiftUI

struct PropertiesSheet: View {
    let score: Score
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    private static let fields: [(symbol: String, label: String)] = [
        ("music.note", "Title"), ("person", "Composers"), ("theatermasks", "Genres"), ("tag", "Tags"),
        ("oval", "Labels"), ("number", "Reference"), ("star", "Rating"), ("gauge.with.dots.needle.33percent", "Difficulty"),
        ("timer", "Duration"), ("metronome", "Tempo"), ("music.quarternote.3", "Key"),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("File", value: score.filename)
                    LabeledContent("Pages", value: "\(score.pageCount)")
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: score.fileSize, countStyle: .file))
                    LabeledContent("Modified", value: score.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                }
                Section("Properties") {
                    ForEach(Self.fields, id: \.label) { field in
                        HStack {
                            Label(field.label, systemImage: field.symbol).foregroundStyle(.secondary)
                            Spacer()
                            Text(value(for: field.label)).foregroundStyle(.primary).lineLimit(1)
                        }
                    }
                }
                Section {
                    Text("Editing properties is not available yet.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Properties")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", systemImage: "checkmark.circle.fill") { dismiss() }.labelStyle(.iconOnly)
                }
            }
        }
    }

    private func value(for label: String) -> String {
        switch label {
        case "Title": score.title
        case "Composers": score.composer ?? ""
        default: ""
        }
    }
}

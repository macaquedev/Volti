import Foundation

/// Properties confirms all fields together, including values that already match.
/// Bulk Fetch uses only the title and composer.
struct PDFDocumentInfo: Sendable {
    struct Change: Identifiable, Sendable {
        let field: MetadataField
        let value: String
        var id: MetadataField { field }

        func apply(to values: inout MetadataValues) {
            guard case .text(let path) = field.property else { return }
            values[keyPath: path] = value
        }
    }

    let changes: [Change]

    init(title: String?, author: String?, subject: String?, keywords: String?) {
        let fields: [(MetadataField, String?)] = [
            (.title, title), (.composers, author), (.genres, subject), (.tags, keywords)
        ]
        changes = fields.compactMap { field, value in value.map { Change(field: field, value: $0) } }
    }

    var confirmation: String {
        (["Fetch will make the following changes:"] + changes.map { "\($0.field.label): \($0.value)" })
            .joined(separator: "\n")
    }

    func apply(to values: inout MetadataValues) {
        for change in changes { change.apply(to: &values) }
    }

    func applyingBulkFetch(to score: Score) -> Score {
        var result = score
        var values = MetadataValues()
        let bulk = changes.filter { $0.field == .title || $0.field == .composers }
        for change in bulk { change.apply(to: &values) }
        values.apply(Set(bulk.map(\.field)), adding: [], to: &result)
        return result
    }
}

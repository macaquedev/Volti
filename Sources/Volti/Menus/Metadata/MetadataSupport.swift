import Foundation
@preconcurrency import PDFKit

extension PDFDocumentInfo {
    static func properties(of document: PDFDocument?) -> ScannedFile.PDFProperties {
        let attributes = document?.documentAttributes
        func text(_ key: PDFDocumentAttribute) -> String? {
            (attributes?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
        let keywords = (attributes?[PDFDocumentAttribute.keywordsAttribute] as? [String])?.joined(separator: ", ").nilIfEmpty
        return (text(.titleAttribute), text(.authorAttribute), text(.subjectAttribute), keywords ?? text(.keywordsAttribute))
    }

    static func load(_ url: URL) async -> Self {
        await Task.detached(priority: .userInitiated) {
            let fields = Self.properties(of: PDFDocument(url: url))
            return Self(title: fields.title, author: fields.author, subject: fields.subject, keywords: fields.keywords)
        }.value
    }
}

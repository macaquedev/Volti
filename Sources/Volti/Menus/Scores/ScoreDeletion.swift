/// A bookmark is recoverable only if its own PDF is moved to the trash with it.
/// Use the same pending selection as the Delete button, even if the list changes.
struct ScoreDeletion {
    let fileCount: Int
    let permanentCount: Int

    init(_ selection: [Score]) {
        let files = selection.filter { !$0.isBookmark }
        let parents = Set(files.compactMap(\.id))
        fileCount = files.count
        permanentCount = selection.lazy.filter { entry in
            entry.isBookmark && entry.parentScoreID.map(parents.contains) != true
        }.count
    }

    var message: String {
        let recoverable = fileCount == 1
            ? "The selected PDF and its bookmarks stay in Recently Deleted for 7 days."
            : "The \(fileCount) selected PDFs and their bookmarks stay in Recently Deleted for 7 days."
        guard permanentCount > 0 else { return recoverable + " Find them in Tools ▸ Backup." }
        let permanent = permanentCount == 1
            ? "This permanently deletes one bookmark and its setlist entries."
            : "This permanently deletes \(permanentCount) bookmarks and their setlist entries."
        if fileCount == 0 {
            return permanent + " All PDFs stay in your library."
        }
        return permanent + "\n\n" + recoverable
    }
}

import Foundation

struct DropboxAccount: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var displayName: String
    var email: String
}

struct DropboxEntry: Identifiable, Hashable, Sendable {
    enum Kind: Sendable { case file, folder }

    let kind: Kind
    let id: String
    let name: String
    let pathLower: String
    let pathDisplay: String
    let rev: String?
    let size: Int64?
    let serverModified: Date?
    let contentHash: String?

    var isPDF: Bool { kind == .file && name.lowercased().hasSuffix(".pdf") }
}

enum DropboxChange: Sendable {
    case entry(DropboxEntry)
    case deleted(pathLower: String)
}

struct DropboxPage: Sendable {
    let changes: [DropboxChange]
    let cursor: String
    let hasMore: Bool
}

enum ConflictPolicy: Sendable {
    case duplicate, overwrite, cancel
}

enum TransferDirection: Sendable {
    case download, upload
}

enum DropboxError: LocalizedError {
    case notConfigured
    case reauthRequired
    case authCancelled
    case invalidCode
    case notFound
    case cursorReset
    case tooLarge
    case hashMismatch
    case invalidResponse
    case keychain(OSStatus)
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "The Dropbox app key isn't configured yet."
        case .reauthRequired: "Dropbox sign-in expired. Please sign in again."
        case .authCancelled: "Sign-in was cancelled."
        case .invalidCode: "That authorization code wasn't accepted."
        case .notFound: "The file or folder no longer exists on Dropbox."
        case .cursorReset: "Dropbox asked for a full resync."
        case .tooLarge: "Files over 150 MB can't be uploaded."
        case .hashMismatch: "The downloaded file was corrupted. Try again."
        case .invalidResponse: "Dropbox returned an unexpected response."
        case .keychain(let status): "Keychain error \(status)."
        case .http(let code, let message): "Dropbox error \(code): \(message)"
        }
    }
}

struct DropboxRawEntry: Decodable {
    let tag: String
    let id: String?
    let name: String
    let pathLower: String?
    let pathDisplay: String?
    let rev: String?
    let size: Int64?
    let serverModified: String?
    let contentHash: String?

    enum CodingKeys: String, CodingKey {
        case tag = ".tag"
        case id, name, pathLower, pathDisplay, rev, size, serverModified, contentHash
    }

    var change: DropboxChange? {
        if tag == "deleted" { return pathLower.map { .deleted(pathLower: $0) } }
        guard let id, let pathLower else { return nil }
        return .entry(DropboxEntry(
            kind: tag == "folder" ? .folder : .file, id: id, name: name,
            pathLower: pathLower, pathDisplay: pathDisplay ?? pathLower, rev: rev, size: size,
            serverModified: serverModified.flatMap { try? Date.ISO8601FormatStyle().parse($0) },
            contentHash: contentHash))
    }
}

struct DropboxRawPage: Decodable {
    let entries: [DropboxRawEntry]
    let cursor: String
    let hasMore: Bool
}

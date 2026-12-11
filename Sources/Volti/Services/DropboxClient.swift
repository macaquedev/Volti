import Foundation

final class ProgressReporter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let report = onProgress
        observation = task.progress.observe(\.fractionCompleted) { progress, _ in
            report(progress.fractionCompleted)
        }
    }
}

actor DropboxClient {
    static let maximumUploadSize: Int64 = 150 * 1024 * 1024

    private let appKey: String
    private let refreshToken: String
    private let session = URLSession(configuration: .default)
    private var accessToken: String?
    private var accessTokenExpiry = Date.distantPast
    private var refreshTask: Task<DropboxTokenGrant, Error>?

    init(appKey: String, refreshToken: String) {
        self.appKey = appKey
        self.refreshToken = refreshToken
    }

    // MARK: Listing

    func listFolder(path: String, recursive: Bool, includeDeleted: Bool = false) async throws -> DropboxPage {
        struct Body: Encodable { let path: String; let recursive: Bool; let includeDeleted: Bool; let limit: Int }
        return try await page("files/list_folder", Body(path: path, recursive: recursive, includeDeleted: includeDeleted, limit: 2000))
    }

    func listFolderContinue(cursor: String) async throws -> DropboxPage {
        struct Body: Encodable { let cursor: String }
        return try await page("files/list_folder/continue", Body(cursor: cursor))
    }

    func listFolderEntirely(path: String, recursive: Bool) async throws -> (entries: [DropboxEntry], cursor: String) {
        var current = try await listFolder(path: path, recursive: recursive)
        var entries = current.changes.compactMap(Self.entry)
        while current.hasMore {
            try Task.checkCancellation()
            current = try await listFolderContinue(cursor: current.cursor)
            entries += current.changes.compactMap(Self.entry)
        }
        return (entries, current.cursor)
    }

    func metadata(fileID: String) async throws -> DropboxEntry {
        struct Body: Encodable { let path: String }
        let raw: DropboxRawEntry = try await rpc("files/get_metadata", Body(path: fileID))
        guard case .entry(let entry)? = raw.change else { throw DropboxError.invalidResponse }
        return entry
    }

    func createFolder(path: String) async throws {
        struct Body: Encodable { let path: String; let autorename: Bool }
        struct Created: Decodable {}
        let _: Created = try await rpc("files/create_folder_v2", Body(path: path, autorename: true))
    }

    // MARK: Transfers

    func download(fileID: String, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> DropboxEntry {
        var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/download")!)
        request.httpMethod = "POST"
        request.setValue(Self.asciiJSON(["path": fileID]), forHTTPHeaderField: "Dropbox-API-Arg")
        let (temporary, http) = try await authorized(request) { request in
            let (url, response) = try await session.download(for: request, delegate: ProgressReporter(onProgress: progress))
            return (url, response as? HTTPURLResponse)
        }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let result = http.value(forHTTPHeaderField: "Dropbox-API-Result")?.data(using: .utf8) else {
            throw DropboxError.invalidResponse
        }
        let raw = try Self.decoder.decode(DropboxRawEntry.self, from: result)
        guard case .entry(let entry)? = raw.change else { throw DropboxError.invalidResponse }
        if let expected = entry.contentHash, try DropboxContentHash.of(temporary) != expected {
            throw DropboxError.hashMismatch
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return entry
    }

    func upload(fileURL: URL, to path: String, overwrite: Bool, progress: @escaping @Sendable (Double) -> Void) async throws -> DropboxEntry {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard size <= Self.maximumUploadSize else { throw DropboxError.tooLarge }
        var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/upload")!)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let arguments: [String: Any] = ["path": path, "mode": overwrite ? "overwrite" : "add", "autorename": !overwrite, "mute": true]
        request.setValue(Self.asciiJSON(arguments), forHTTPHeaderField: "Dropbox-API-Arg")
        let (data, _) = try await authorized(request) { request in
            let (data, response) = try await session.upload(for: request, fromFile: fileURL, delegate: ProgressReporter(onProgress: progress))
            return (data, response as? HTTPURLResponse)
        }
        let raw = try Self.decoder.decode(DropboxRawEntry.self, from: data)
        guard case .entry(let entry)? = raw.change else { throw DropboxError.invalidResponse }
        return entry
    }

    func revokeToken() async {
        if let token = try? await validAccessToken() { await DropboxAuth.revoke(accessToken: token) }
    }

    // MARK: Plumbing

    private func page(_ endpoint: String, _ body: some Encodable) async throws -> DropboxPage {
        let raw: DropboxRawPage = try await rpc(endpoint, body)
        return DropboxPage(changes: raw.entries.compactMap(\.change), cursor: raw.cursor, hasMore: raw.hasMore)
    }

    private func rpc<T: Decodable>(_ endpoint: String, _ body: some Encodable) async throws -> T {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/\(endpoint)")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.encoder.encode(body)
        let (data, _) = try await authorized(request) { request in
            let (data, response) = try await session.data(for: request)
            return (data, response as? HTTPURLResponse)
        }
        return try Self.decoder.decode(T.self, from: data)
    }

    /// Runs the request, refreshing the token once on 401 and honouring 429 back-off.
    private func authorized<Payload: Sendable>(
        _ base: URLRequest,
        send: (URLRequest) async throws -> (Payload, HTTPURLResponse?)
    ) async throws -> (Payload, HTTPURLResponse) {
        var refreshedAfter401 = false
        var attempts = 0
        while true {
            try Task.checkCancellation()
            var request = base
            request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
            let (payload, response) = try await send(request)
            guard let response else { throw DropboxError.invalidResponse }
            DebugLog.write("dropbox \(base.url?.path ?? "?") -> \(response.statusCode)")
            switch response.statusCode {
            case 200..<300:
                return (payload, response)
            case 401 where !refreshedAfter401:
                refreshedAfter401 = true
                accessToken = nil
            case 429 where attempts < 3:
                attempts += 1
                let delay = Double(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
                try await Task.sleep(for: .seconds(delay))
            default:
                throw Self.error(status: response.statusCode, payload: payload)
            }
        }
    }

    private static func error(status: Int, payload: Any) -> DropboxError {
        var body = ""
        if let data = payload as? Data { body = String(data: data, encoding: .utf8) ?? "" }
        if let url = payload as? URL { body = (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        if status == 401 { return .reauthRequired }
        if body.contains("not_found") { return .notFound }
        if body.contains("\"reset\"") { return .cursorReset }
        return .http(status, String(body.prefix(200)))
    }

    private func validAccessToken() async throws -> String {
        if let accessToken, accessTokenExpiry > Date().addingTimeInterval(60) { return accessToken }
        if let refreshTask { return try await refreshTask.value.accessToken }
        let task = Task { [appKey, refreshToken] in
            try await DropboxAuth.refresh(appKey: appKey, refreshToken: refreshToken)
        }
        refreshTask = task
        defer { refreshTask = nil }
        let grant = try await task.value
        accessToken = grant.accessToken
        accessTokenExpiry = Date().addingTimeInterval(grant.expiresIn)
        return grant.accessToken
    }

    private static func entry(_ change: DropboxChange) -> DropboxEntry? {
        if case .entry(let entry) = change { entry } else { nil }
    }

    private static func asciiJSON(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])) ?? Data()
        return (String(data: data, encoding: .utf8) ?? "{}").unicodeScalars.map { scalar -> String in
            guard scalar.value > 127 else { return String(scalar) }
            return String(scalar).utf16.map { String(format: "\\u%04x", $0) }.joined()
        }.joined()
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }
}

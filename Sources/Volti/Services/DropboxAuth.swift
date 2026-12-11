import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

struct DropboxPKCE: Sendable {
    let verifier: String
    let challenge: String
    let state: String

    init() {
        verifier = Self.randomToken(byteCount: 48)
        challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        state = Self.randomToken(byteCount: 16)
    }

    private static func randomToken(byteCount: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<byteCount).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

struct DropboxTokenGrant: Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: TimeInterval
    let accountID: String?
}

enum DropboxAuth {
    static let callbackScheme = "volti"
    static let redirectURI = "volti://dropbox-auth"
    private static let tokenURL = URL(string: "https://api.dropboxapi.com/oauth2/token")!

    static var appKey: String {
        (Bundle.main.object(forInfoDictionaryKey: "DropboxAppKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func authorizeURL(appKey: String, pkce: DropboxPKCE, usingRedirect: Bool) -> URL {
        var components = URLComponents(string: "https://www.dropbox.com/oauth2/authorize")!
        var items = [
            URLQueryItem(name: "client_id", value: appKey),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "token_access_type", value: "offline"),
            URLQueryItem(name: "state", value: pkce.state),
        ]
        if usingRedirect { items.append(URLQueryItem(name: "redirect_uri", value: redirectURI)) }
        components.queryItems = items
        return components.url!
    }

    @MainActor
    static func signInWithBrowser(appKey: String, pkce: DropboxPKCE) async throws -> DropboxTokenGrant {
        let url = authorizeURL(appKey: appKey, pkce: pkce, usingRedirect: true)
        let callback = try await WebAuthRunner().run(url: url)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == pkce.state,
              let code = items.first(where: { $0.name == "code" })?.value else {
            throw DropboxError.invalidCode
        }
        return try await exchange(appKey: appKey, code: code, verifier: pkce.verifier, usingRedirect: true)
    }

    static func exchange(appKey: String, code: String, verifier: String, usingRedirect: Bool) async throws -> DropboxTokenGrant {
        var fields = [
            "code": code.trimmingCharacters(in: .whitespacesAndNewlines),
            "grant_type": "authorization_code",
            "code_verifier": verifier,
            "client_id": appKey,
        ]
        if usingRedirect { fields["redirect_uri"] = redirectURI }
        return try await tokenRequest(fields, invalid: .invalidCode)
    }

    static func refresh(appKey: String, refreshToken: String) async throws -> DropboxTokenGrant {
        try await tokenRequest(
            ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": appKey],
            invalid: .reauthRequired)
    }

    static func revoke(accessToken: String) async {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/auth/token/revoke")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: request)
    }

    static func accountInfo(accessToken: String) async throws -> DropboxAccount {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/users/get_current_account")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DropboxError.invalidResponse }
        struct Info: Decodable {
            struct Name: Decodable { let displayName: String }
            let accountId: String
            let name: Name
            let email: String
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let info = try decoder.decode(Info.self, from: data)
        return DropboxAccount(id: info.accountId, displayName: info.name.displayName, email: info.email)
    }

    private static func tokenRequest(_ fields: [String: String], invalid: DropboxError) async throws -> DropboxTokenGrant {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw DropboxError.invalidResponse }
        if http.statusCode == 400 || http.statusCode == 401 { throw invalid }
        guard http.statusCode == 200 else {
            throw DropboxError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        struct Body: Decodable {
            let accessToken: String
            let refreshToken: String?
            let expiresIn: TimeInterval?
            let accountId: String?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let body = try decoder.decode(Body.self, from: data)
        return DropboxTokenGrant(
            accessToken: body.accessToken, refreshToken: body.refreshToken,
            expiresIn: body.expiresIn ?? 14400, accountID: body.accountId)
    }
}

@MainActor
private final class WebAuthRunner: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func run(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: DropboxAuth.callbackScheme) { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing: DropboxError.authCancelled)
                } else {
                    continuation.resume(throwing: error ?? DropboxError.invalidResponse)
                }
            }
            session.presentationContextProvider = self
            self.session = session
            if !session.start() { continuation.resume(throwing: DropboxError.authCancelled) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first ?? ASPresentationAnchor()
    }
}

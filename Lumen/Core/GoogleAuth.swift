import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import SwiftUI

struct GoogleAccount: Codable, Hashable, Sendable {
    var name: String
    var email: String?
    var picture: URL?
}

/// Google Sign-In with OAuth 2.0 and PKCE, the way Google documents it for
/// iOS apps. Tokens live in the Keychain. The account is only ever used
/// with Google's official YouTube Data API.
@MainActor @Observable
final class GoogleAuth {
    static let scopes = ["openid", "email", "profile", "https://www.googleapis.com/auth/youtube"]

    private(set) var account: GoogleAccount?
    var isSignedIn: Bool { account != nil }
    var isWorking = false
    var lastError: String?

    /// From the build (GOOGLE_CLIENT_ID repository variable) or pasted in Settings.
    var clientID: String {
        get {
            let built = (Bundle.main.object(forInfoDictionaryKey: "LumenGoogleClientID") as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !built.isEmpty, !built.hasPrefix("$(") { return built }
            return UserDefaults.standard.string(forKey: "google.clientID") ?? ""
        }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "google.clientID")
            clientIDRevision += 1
        }
    }

    /// Bumped when the client ID changes so views refresh.
    private(set) var clientIDRevision = 0

    var isConfigured: Bool {
        _ = clientIDRevision
        return clientID.hasSuffix(".apps.googleusercontent.com")
    }

    var builtInClientID: Bool {
        let built = Bundle.main.object(forInfoDictionaryKey: "LumenGoogleClientID") as? String ?? ""
        return !built.isEmpty && !built.hasPrefix("$(")
    }

    /// "com.googleusercontent.apps.<id>", Google's redirect scheme for iOS clients.
    var redirectScheme: String {
        "com.googleusercontent.apps." + clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
    }

    private var redirectURI: String { redirectScheme + ":/oauth2redirect" }

    private var accessToken: String?
    private var accessExpiry = Date.distantPast
    private var refreshTask: Task<String, Error>?

    init() {
        if let data = Keychain.read("account"), let account = try? JSONDecoder().decode(GoogleAccount.self, from: data) {
            self.account = account
        }
        if let token = Keychain.read("access").flatMap({ String(data: $0, encoding: .utf8) }),
           let expiry = Keychain.read("expiry").flatMap({ String(data: $0, encoding: .utf8) }).flatMap(Double.init) {
            accessToken = token
            accessExpiry = Date(timeIntervalSince1970: expiry)
        }
    }

    func signIn(with session: WebAuthenticationSession) async {
        guard isConfigured else {
            lastError = "Add your Google client ID first."
            return
        }
        isWorking = true
        lastError = nil
        defer { isWorking = false }
        do {
            let verifier = Self.randomString(64)
            let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
            let state = Self.randomString(24)
            var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
            components.queryItems = [
                .init(name: "client_id", value: clientID),
                .init(name: "redirect_uri", value: redirectURI),
                .init(name: "response_type", value: "code"),
                .init(name: "scope", value: Self.scopes.joined(separator: " ")),
                .init(name: "code_challenge", value: challenge),
                .init(name: "code_challenge_method", value: "S256"),
                .init(name: "state", value: state),
                .init(name: "access_type", value: "offline"),
                .init(name: "prompt", value: "consent select_account"),
            ]
            let callback = try await session.authenticate(using: components.url!, callbackURLScheme: redirectScheme)
            let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let error = query.first(where: { $0.name == "error" })?.value { throw LumenError.message("Google said: \(error)") }
            guard query.first(where: { $0.name == "state" })?.value == state,
                  let code = query.first(where: { $0.name == "code" })?.value else {
                throw LumenError.message("Google didn't send a sign-in code back.")
            }
            let tokens = try await tokenRequest([
                "code": code, "client_id": clientID, "redirect_uri": redirectURI,
                "grant_type": "authorization_code", "code_verifier": verifier,
            ])
            guard let refresh = tokens["refresh_token"].string else {
                throw LumenError.message("Google didn't send a refresh token. Try signing in again.")
            }
            Keychain.write(Data(refresh.utf8), for: "refresh")
            store(tokens)
            account = try await fetchAccount()
            if let account, let data = try? JSONEncoder().encode(account) { Keychain.write(data, for: "account") }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // The user closed the sheet.
        } catch {
            lastError = error.localizedDescription
        }
    }

    func signOut() {
        if let refresh = Keychain.read("refresh").flatMap({ String(data: $0, encoding: .utf8) }) {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("token=\(refresh)".utf8)
            Task.detached { _ = try? await URLSession.shared.data(for: request) }
        }
        for key in ["refresh", "access", "expiry", "account"] { Keychain.delete(key) }
        account = nil
        accessToken = nil
        accessExpiry = .distantPast
    }

    /// A valid access token, refreshed when it's about to expire.
    func token() async throws -> String {
        guard isSignedIn else { throw LumenError.notSignedIn }
        if let accessToken, accessExpiry.timeIntervalSinceNow > 60 { return accessToken }
        if let refreshTask { return try await refreshTask.value }
        let task = Task<String, Error> { @MainActor in
            defer { self.refreshTask = nil }
            guard let refresh = Keychain.read("refresh").flatMap({ String(data: $0, encoding: .utf8) }) else {
                self.signOut()
                throw LumenError.notSignedIn
            }
            do {
                let tokens = try await self.tokenRequest([
                    "refresh_token": refresh, "client_id": self.clientID, "grant_type": "refresh_token",
                ])
                self.store(tokens)
                guard let token = self.accessToken else { throw LumenError.notSignedIn }
                return token
            } catch LumenError.http(let code) where code == 400 || code == 401 {
                // The refresh token was revoked or expired.
                self.signOut()
                self.lastError = "Your Google session ended. Sign in again."
                throw LumenError.notSignedIn
            }
        }
        refreshTask = task
        return try await task.value
    }

    private func store(_ tokens: JSON) {
        guard let token = tokens["access_token"].string else { return }
        accessToken = token
        accessExpiry = Date().addingTimeInterval(tokens["expires_in"].double ?? 3600)
        Keychain.write(Data(token.utf8), for: "access")
        Keychain.write(Data(String(accessExpiry.timeIntervalSince1970).utf8), for: "expiry")
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> JSON {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        request.httpBody = Data(fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LumenError.http(http.statusCode)
        }
        return try JSON(data: data)
    }

    private func fetchAccount() async throws -> GoogleAccount {
        var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        request.setValue("Bearer \(try await token())", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        let json = try JSON(data: data)
        return GoogleAccount(name: json["name"].string ?? json["email"].string ?? "Google account",
                             email: json["email"].string,
                             picture: json["picture"].string.flatMap(URL.init(string:)))
    }

    private static func randomString(_ length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}

private extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

enum Keychain {
    private static let service = "io.github.kingbennet800.lumen.google"

    static func read(_ key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: key, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func write(_ data: Data, for key: String) {
        delete(key)
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: key, kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

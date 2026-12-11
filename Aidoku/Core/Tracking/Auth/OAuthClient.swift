//
//  OAuthClient.swift
//  Aidoku
//
//  Created by Koding Dev on 19/7/2022.
//

import CryptoKit
import UIKit

actor OAuthClient {
    let id: String
    let clientId: String
    let clientSecret: String?
    let baseUrl: String
    let challengeMethod: OAuthCodeChallengeMethod

    enum OAuthCodeChallengeMethod: String {
        case none
        case plain
        case s256 = "S256"
    }

    var codeVerifier = ""
    private(set) var tokens: OAuthResponse?
    private(set) var sessionGeneration = UUID()
    private var refreshTask: (id: UUID, task: Task<OAuthResponse?, Never>)?

    init(
        id: String,
        clientId: String,
        clientSecret: String? = nil,
        baseUrl: String,
        challengeMethod: OAuthCodeChallengeMethod = .plain
    ) {
        self.id = id
        self.clientId = clientId
        self.clientSecret = clientSecret
        self.baseUrl = baseUrl
        self.challengeMethod = challengeMethod
    }

    func getAuthenticationUrl(
        responseType: String = "code",
        path: String = "/authorize",
        redirectUri: String? = nil,
        extraQueryItems: [String: String]? = nil
    ) -> URL? {
        guard let url = URL(string: baseUrl + path) else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        var queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "response_type", value: responseType)
        ]
        if let redirectUri {
            queryItems.append(URLQueryItem(name: "redirect_uri", value: redirectUri))
        }
        if challengeMethod != .none {
            queryItems.append(URLQueryItem(name: "code_challenge", value: generatePkceChallenge(method: challengeMethod)))
            queryItems.append(URLQueryItem(name: "code_challenge_method", value: challengeMethod.rawValue))
        }
        if let extraQueryItems {
            for (key, value) in extraQueryItems {
                queryItems.append(URLQueryItem(name: key, value: value))
            }
        }
        components?.queryItems = queryItems
        return components?.url
    }
}

// MARK: - Tokens
extension OAuthClient {
    func getAccessToken(authCode: String, redirectUri: String? = nil) async -> OAuthResponse? {
        guard let url = URL(string: baseUrl + "/token") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        var body = [
            "grant_type": "authorization_code",
            "client_id": clientId,
            "code": authCode
        ]
        if challengeMethod != .none {
            body["code_verifier"] = codeVerifier
        }
        if let redirectUri {
            body["redirect_uri"] = redirectUri
        }
        request.httpBody = body.percentEncoded()
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        return await exchangeTokens(request: request)
    }

    /// Installs a login only if logout/account replacement has not invalidated the exchange.
    func exchangeTokens(request: URLRequest, session: URLSession = .shared) async -> OAuthResponse? {
        let generation = sessionGeneration
        guard let (data, response) = try? await session.data(for: request),
              (try? TrackingRequestError.validate(response)) != nil,
              let result = try? JSONDecoder().decode(OAuthResponse.self, from: data),
              let accessToken = result.accessToken, !accessToken.isEmpty,
              sessionGeneration == generation
        else { return nil }
        setTokens(result)
        return result
    }

    func loadTokens() {
        let loaded = UserDefaults.standard.data(forKey: "Tracker.\(id).oauth")
            .flatMap { try? JSONDecoder().decode(OAuthResponse.self, from: $0) }
        if tokens?.accessToken != loaded?.accessToken || tokens?.refreshToken != loaded?.refreshToken {
            invalidateSession()
        }
        tokens = loaded
    }

    private func saveTokens() {
        UserDefaults.standard.set(try? JSONEncoder().encode(tokens), forKey: "Tracker.\(id).oauth")
    }

    private func invalidateSession() {
        sessionGeneration = UUID()
        refreshTask?.task.cancel()
        refreshTask = nil
    }

    func clearTokens() {
        invalidateSession()
        tokens = nil
        codeVerifier = ""
        for suffix in ["oauth", "token", "user_id"] {
            UserDefaults.standard.removeObject(forKey: "Tracker.\(id).\(suffix)")
        }
    }

    /// Used for a new login, never for refresh or alert bookkeeping.
    func setTokens(_ response: OAuthResponse?) {
        clearTokens()
        guard let response else { return }
        tokens = response
        saveTokens()
        UserDefaults.standard.set(response.accessToken, forKey: "Tracker.\(id).token")
    }

    func currentSessionGeneration() -> UUID {
        if tokens == nil { loadTokens() }
        return sessionGeneration
    }

    func validateSession(_ generation: UUID) throws {
        guard generation == sessionGeneration else { throw CancellationError() }
    }

    func generation(for request: URLRequest) throws -> UUID {
        if tokens == nil { loadTokens() }
        guard request.value(forHTTPHeaderField: "Authorization") == authorization else {
            throw CancellationError()
        }
        return sessionGeneration
    }

    private var authorization: String {
        "\(tokens?.tokenType ?? "Bearer") \(tokens?.accessToken ?? "")"
    }

    /// One refresh per client. A delayed 401 reuses an already refreshed token in the same session.
    func refreshTokens(
        session: URLSession = .shared,
        path: String = "/token",
        parameters: [String: String] = [:],
        headers: [String: String] = [:],
        multipart: Bool = false,
        rejectedAuthorization: String? = nil,
        generation: UUID? = nil
    ) async -> OAuthResponse? {
        if tokens == nil { loadTokens() }
        let expectedGeneration = generation ?? sessionGeneration
        guard expectedGeneration == sessionGeneration else { return nil }
        if let rejectedAuthorization, rejectedAuthorization != authorization { return tokens }
        guard let refreshToken = tokens?.refreshToken, !refreshToken.isEmpty else { return nil }
        let flight: (id: UUID, task: Task<OAuthResponse?, Never>)
        if let refreshTask {
            flight = refreshTask
        } else {
            guard let url = URL(string: baseUrl + path) else { return nil }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            var body = parameters
            body["client_id"] = clientId
            body["grant_type"] = "refresh_token"
            body["refresh_token"] = refreshToken
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            if multipart {
                let boundary = UUID().uuidString
                request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
                let parts = body.map { key, value in
                    "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n"
                }.joined() + "--\(boundary)--\r\n"
                request.httpBody = Data(parts.utf8)
            } else {
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.httpBody = body.percentEncoded()
            }
            let refreshRequest = request
            flight = (UUID(), Task<OAuthResponse?, Never> {
                guard !Task.isCancelled else { return nil }
                guard let (data, response) = try? await session.data(for: refreshRequest),
                      !Task.isCancelled,
                      (try? TrackingRequestError.validate(response)) != nil,
                      var result = try? JSONDecoder().decode(OAuthResponse.self, from: data),
                      let accessToken = result.accessToken, !accessToken.isEmpty
                else { return nil }
                result.refreshToken = result.refreshToken ?? refreshToken
                return result
            })
            refreshTask = flight
        }
        let result = await flight.task.value
        guard expectedGeneration == sessionGeneration else { return nil }
        if refreshTask?.id == flight.id {
            refreshTask = nil
            if let result {
                tokens = result
                saveTokens()
                UserDefaults.standard.set(result.accessToken, forKey: "Tracker.\(id).token")
            }
        }
        return result
    }

    func authorizedRequest(for url: URL, additionalHeaders: [String: String]? = nil) -> URLRequest {
        if tokens == nil { loadTokens() }

        var request = URLRequest(url: url)
        request.addValue(
            "\(tokens?.tokenType ?? "Bearer") \(tokens?.accessToken ?? "")",
            forHTTPHeaderField: "Authorization"
        )

        // Add any additional headers
        if let additionalHeaders {
            for (key, value) in additionalHeaders {
                request.addValue(value, forHTTPHeaderField: key)
            }
        }

        return request
    }
}

// MARK: - PKCE
extension OAuthClient {
    func generatePkceVerifier() -> String {
        var octets = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, octets.count, &octets) == errSecSuccess else {
            return ""
        }
        codeVerifier = base64(octets)
        return codeVerifier
    }

    func generatePkceChallenge(method: OAuthCodeChallengeMethod) -> String {
        switch method {
            case .plain:
                return generatePkceVerifier()
            case .s256:
                return generatePkceVerifier()
                   .data(using: .ascii)
                   .map { SHA256.hash(data: $0) }
                   .map { base64($0) } ?? ""
            case .none:
                return ""
        }
    }

    private func base64<S>(_ octets: S) -> String where S: Sequence, UInt8 == S.Element {
        let data = Data(octets)
        return data
            .base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: .whitespaces)
    }
}

extension OAuthClient {
    func checkIfReloginNeeded(trackerName: String) async -> Bool {
        if tokens == nil {
            loadTokens()
        }
        guard tokens?.refreshToken != nil else {
            await showReloginAlert(trackerName: trackerName)
            return true
        }
        return false
    }

    func showReloginAlert(trackerName: String) async {
        if tokens == nil {
            loadTokens()
        }
        guard var tokens else { return }
        if !tokens.askedForRefresh {
            tokens.askedForRefresh = true
            self.tokens = tokens
            saveTokens()
            await MainActor.run {
                UIApplication.shared.appDelegate?.presentAlert(
                    title: String(format: NSLocalizedString("%@_TRACKER_LOGIN_NEEDED"), trackerName),
                    message: String(format: NSLocalizedString("%@_TRACKER_LOGIN_NEEDED_TEXT"), trackerName)
                )
            }
        }
    }
}

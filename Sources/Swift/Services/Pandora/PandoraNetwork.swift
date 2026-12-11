//
//  PandoraNetwork.swift
//  Hermes
//
//  Network layer and request infrastructure extracted from PandoraClient
//

import Foundation
import OSLog

private let networkLogger = Logger(subsystem: "com.alexcrichton.Hermes", category: "pandora-network")

private enum CredentialRecoveryResult {
    case authenticationStarted
    case unavailable
    case superseded
}

// MARK: - PandoraNetwork

/// Handles Pandora API network requests and infrastructure
extension PandoraClient {
    
    // MARK: - Request Infrastructure
    
    /// Create default request dictionary with auth token and sync time
    internal func defaultRequestDictionary() -> [String: Any] {
        var dict: [String: Any] = [:]
        if let token = userAuthToken {
            dict["userAuthToken"] = token
        }
        dict["syncTime"] = syncTimeNumber
        return dict
    }
    
    /// Create a default request with the specified method
    internal func defaultRequest(method: String) -> PandoraRequest {
        let request = PandoraRequest()
        request.userId = userId ?? ""
        request.authToken = userAuthToken ?? ""
        request.method = method
        request.partnerId = partnerId ?? ""
        return request
    }
    
    /// Send a request that requires authentication
    internal func sendAuthenticatedRequest(_ request: PandoraRequest) -> Bool {
        if isAuthenticated() {
            return sendRequest(request)
        }

        guard let username = savedUsername else {
            return false
        }
        guard let token = beginAutomaticCredentialRecovery() else {
            return true
        }

        Task { [weak self] in
            guard let self else { return }
            switch await self.recoverCredentialsAndRetry(
                request,
                username: username,
                token: token
            ) {
            case .authenticationStarted, .superseded:
                break
            case .unavailable:
                self.postCredentialRecoveryFailure(for: request, token: token)
            }
        }
        return true
    }
    
    /// Send a request to the Pandora API
    @discardableResult
    func sendRequest(_ request: PandoraRequest) -> Bool {
        if request.authenticationGeneration == nil {
            request.authenticationGeneration = currentAuthenticationGeneration()
        }
        guard let deviceDict = device,
              let apiHost = deviceDict["apihost"] as? String else {
            return false
        }
        
        // Build URL
        // Use strict query-value encoding: + and = must be percent-encoded so base64 tokens
        // in auth_token are not misread by Pandora's server (+ decoded as space, = as separator).
        var queryValueAllowed = CharacterSet.urlQueryAllowed
        queryValueAllowed.remove(charactersIn: "+&=?/")
        let scheme = request.tls ? "https" : "http"
        let authToken = request.authToken.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? ""
        let urlString = "\(scheme)://\(apiHost)\(pandoraAPIPath)?method=\(request.method)&partner_id=\(request.partnerId)&auth_token=\(authToken)&user_id=\(request.userId)"

        networkLogger.info("Sending request: method=\(request.method, privacy: .public)")

        guard let url = URL(string: urlString) else { return false }

        // Prepare the request
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.addValue("application/json", forHTTPHeaderField: "Content-Type")

        // Create the body — use withoutEscapingSlashes so tokens containing '/' are
        // sent as literal '/' rather than '\/' in the JSON, which Pandora's parser rejects.
        guard let jsonData = try? JSONSerialization.data(withJSONObject: request.request, options: [.withoutEscapingSlashes]) else {
            return false
        }

        if request.encrypted {
            guard let encryptedData = encryptData(jsonData) else { return false }
            urlRequest.httpBody = encryptedData
        } else {
            urlRequest.httpBody = jsonData
        }
        
        // Perform the request
        httpClient.performRequest(urlRequest) { [weak self] data, error in
            guard let self = self else { return }
            if let authenticationGeneration = request.authenticationGeneration,
               !self.isAuthenticationGenerationCurrent(authenticationGeneration) {
                return
            }
            
            var dict: [String: Any]?
            var errorMessage: String?
            var pandoraCode: Int?
            
            // Parse the JSON if we don't have an error
            if let data = data, error == nil {
                dict = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any]
            } else if let error = error {
                errorMessage = error.localizedDescription
            }
            
            // Check for API error in response
            if errorMessage == nil, let dict = dict {
                if let stat = dict["stat"] as? String, stat == "fail" {
                    errorMessage = dict["message"] as? String
                    pandoraCode = dict["code"] as? Int
                    networkLogger.error("Pandora API error: method=\(request.method, privacy: .public) code=\(pandoraCode ?? -1, privacy: .public) message=\(errorMessage ?? "unknown", privacy: .public)")
                    // Pandora's text for a rejected sign-in is often vague
                    // ("An unexpected error occurred"), so say what happened.
                    if request.method == "auth.userLogin",
                       let code = pandoraCode,
                       [invalidAuthToken, invalidPartnerLogin, invalidUsername, invalidPassword].contains(code) {
                        errorMessage = "Incorrect email or password."
                    }
                }
            }
            
            // If no error, invoke the callback
            if errorMessage == nil, let dict = dict {
                guard let authenticationGeneration = request.authenticationGeneration else {
                    return
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          self.isAuthenticationGenerationCurrent(authenticationGeneration) else {
                        return
                    }
                    // Keep the retry counter across auth.* successes so a re-auth
                    // loop stays capped; only real API successes reset it.
                    if self.shouldResetRetryCounter(afterSuccessful: request) {
                        self.retries = 0
                    }
                    request.callback?(dict)
                }
                return
            }
            
            // Check for auth token expiration - automatically re-authenticate and retry
            if let code = pandoraCode {
                if self.shouldRetryAuthFailure(code: code, for: request),
                   let authenticationGeneration = request.authenticationGeneration {
                    var attempt = 0
                    guard self.invalidateAuthenticationIfCurrent(
                        authenticationGeneration,
                        operation: {
                            self.retries += 1
                            attempt = self.retries
                            self.resetAuthenticationState()
                        }
                    ) else {
                        return
                    }
                    NSLog("Auth token expired (code \(code)), re-authenticating (attempt \(attempt))...")

                    guard let token = self.beginAutomaticCredentialRecovery() else {
                        return
                    }

                    Task { [weak self] in
                        guard let self else { return }
                        switch await self.recoverCredentialsAndRetry(
                            request,
                            token: token
                        ) {
                        case .authenticationStarted, .superseded:
                            break
                        case .unavailable:
                            self.postRequestFailure(
                                request,
                                errorMessage: errorMessage,
                                error: error,
                                pandoraCode: pandoraCode,
                                credentialRecoveryToken: token
                            )
                        }
                    }
                    return
                }
            }

            if request.method == "auth.partnerLogin" ||
                request.method == "auth.userLogin",
               let authenticationGeneration = request.authenticationGeneration {
                self.finishCredentialAuthentication(authenticationGeneration)
            }
            self.postRequestFailure(
                request,
                errorMessage: errorMessage,
                error: error,
                pandoraCode: pandoraCode
            )
        }
        
        return true
    }

    internal func shouldResetRetryCounter(afterSuccessful request: PandoraRequest) -> Bool {
        request.method != "auth.partnerLogin" && request.method != "auth.userLogin"
    }

    /// Auth failures on login methods are never retried (that replays stale
    /// credentials); non-auth requests with expired tokens retry up to the limit.
    internal func shouldRetryAuthFailure(code: Int, for request: PandoraRequest) -> Bool {
        guard code == invalidAuthToken || code == invalidSyncTime else {
            return false
        }

        guard request.method != "auth.partnerLogin",
              request.method != "auth.userLogin" else {
            return false
        }

        return retries < 3
    }

    internal func retryRequestAfterAuthenticationFailure(_ request: PandoraRequest) async -> Bool {
        guard let username = savedUsername else {
            return false
        }
        guard let token = beginAutomaticCredentialRecovery() else {
            return false
        }
        return await recoverCredentialsAndRetry(
            request,
            username: username,
            token: token
        ) == .authenticationStarted
    }

    private var savedUsername: String? {
        guard let username = userDefaults.string(forKey: UserDefaultsKeys.username),
              !username.isEmpty else {
            return nil
        }
        return username
    }

    private func recoverCredentialsAndRetry(
        _ request: PandoraRequest,
        token: PandoraCredentialRecoveryToken
    ) async -> CredentialRecoveryResult {
        guard let username = savedUsername else {
            return .unavailable
        }
        return await recoverCredentialsAndRetry(
            request,
            username: username,
            token: token
        )
    }

    private func recoverCredentialsAndRetry(
        _ request: PandoraRequest,
        username: String,
        token: PandoraCredentialRecoveryToken
    ) async -> CredentialRecoveryResult {
        do {
            let result = try await credentialStore.retrievePassword(username: username)
            guard isCredentialRecoveryTokenCurrent(token) else {
                return .superseded
            }
            switch result {
            case .found(let password) where !password.isEmpty:
                guard let started = authenticateRecoveredCredentials(
                    username,
                    password: password,
                    request: request,
                    token: token
                ) else {
                    return .superseded
                }
                return started ? .authenticationStarted : .unavailable
            case .found, .absent, .temporarilyUnavailable:
                return .unavailable
            }
        } catch {
            guard isCredentialRecoveryTokenCurrent(token) else {
                return .superseded
            }
            NSLog("Credential recovery failed: \(error.localizedDescription)")
            return .unavailable
        }
    }

    private func postCredentialRecoveryFailure(
        for request: PandoraRequest,
        token: PandoraCredentialRecoveryToken
    ) {
        postNotification(
            "PandoraDidErrorNotification",
            object: self,
            userInfo: [
                "request": request,
                "err": "Saved credentials are unavailable"
            ],
            credentialRecoveryToken: token
        )
    }

    private func postRequestFailure(
        _ request: PandoraRequest,
        errorMessage: String?,
        error: Error?,
        pandoraCode: Int?,
        credentialRecoveryToken: PandoraCredentialRecoveryToken? = nil
    ) {
        var info: [String: Any] = ["request": request]
        info["err"] = errorMessage ?? "Unknown error"

        if let error {
            let nsError = error as NSError
            if nsError.code != 0 {
                info["nsErrorCode"] = nsError.code
            }
        } else if let pandoraCode {
            info["code"] = pandoraCode
        }

        postNotification(
            "PandoraDidErrorNotification",
            object: self,
            userInfo: info,
            authenticationGeneration: credentialRecoveryToken == nil
                ? request.authenticationGeneration
                : nil,
            credentialRecoveryToken: credentialRecoveryToken
        )
    }
    
    // MARK: - Search
    
    /// Search for songs and artists
    func search(_ searchQuery: String!) -> Bool {
        guard let searchQuery = searchQuery else { return false }
        
        NSLog("Searching for \(searchQuery)...")
        
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSearch.isEmpty {
            postNotification("PandoraDidLoadSearchResultsNotification", object: searchQuery, userInfo: [:])
            return true
        }
        
        var dict = defaultRequestDictionary()
        dict["searchText"] = trimmedSearch
        
        let request = defaultRequest(method: "music.search")
        request.request = dict
        request.tls = false
        
        request.callback = { [weak self] d in
            guard let self = self,
                  let result = d["result"] as? [String: Any] else { return }
            
            NSLog("\(result)")
            
            var searchSongs: [PandoraSearchResult] = []
            var searchArtists: [PandoraSearchResult] = []
            
            // Parse songs
            if let songs = result["songs"] as? [[String: Any]] {
                for s in songs {
                    let r = PandoraSearchResult()
                    let songName = s["songName"] as? String ?? ""
                    let artistName = s["artistName"] as? String ?? ""
                    r.name = "\(songName) - \(artistName)"
                    r.value = s["musicToken"] as? String ?? ""
                    searchSongs.append(r)
                }
            }
            
            // Parse artists
            if let artists = result["artists"] as? [[String: Any]] {
                for a in artists {
                    let r = PandoraSearchResult()
                    r.name = a["artistName"] as? String ?? ""
                    r.value = a["musicToken"] as? String ?? ""
                    searchArtists.append(r)
                }
            }
            
            let searchResults: [String: Any] = [
                "Songs": searchSongs,
                "Artists": searchArtists
            ]
            
            self.postNotification("PandoraDidLoadSearchResultsNotification", object: searchQuery, userInfo: searchResults)
        }
        
        return sendAuthenticatedRequest(request)
    }
    
    // MARK: - Async/Await Search
    
    /// Search for music using async/await
    /// - Parameter query: Search query
    /// - Returns: Dictionary with "Songs" and "Artists" arrays of PandoraSearchResult
    /// - Throws: PandoraError on failure
    func searchAsync(_ query: String) async throws -> [String: [PandoraSearchResult]] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: [PandoraSearchResult]], Error>) in
            // Use a class box so mutable observer references are Sendable-safe
            final class ObserverBox: @unchecked Sendable {
                var observer: NSObjectProtocol?
                var errorObserver: NSObjectProtocol?
            }
            let box = ObserverBox()
            
            box.observer = NotificationCenter.default.addObserver(
                forName: .pandoraDidLoadSearchResults,
                object: nil,
                queue: .main
            ) { notification in
                if let obs = box.observer { NotificationCenter.default.removeObserver(obs) }
                if let obs = box.errorObserver { NotificationCenter.default.removeObserver(obs) }
                
                var results: [String: [PandoraSearchResult]] = [:]
                if let songs = notification.userInfo?["Songs"] as? [PandoraSearchResult] {
                    results["Songs"] = songs
                }
                if let artists = notification.userInfo?["Artists"] as? [PandoraSearchResult] {
                    results["Artists"] = artists
                }
                continuation.resume(returning: results)
            }
            
            box.errorObserver = NotificationCenter.default.addObserver(
                forName: .pandoraDidError,
                object: nil,
                queue: .main
            ) { notification in
                if let obs = box.observer { NotificationCenter.default.removeObserver(obs) }
                if let obs = box.errorObserver { NotificationCenter.default.removeObserver(obs) }
                
                let errorMessage = notification.userInfo?["err"] as? String ?? "Search failed"
                continuation.resume(throwing: PandoraError.apiError(code: 0, message: errorMessage))
            }
            
            if !self.search(query) {
                if let obs = box.observer { NotificationCenter.default.removeObserver(obs) }
                if let obs = box.errorObserver { NotificationCenter.default.removeObserver(obs) }
                continuation.resume(throwing: PandoraError.notAuthenticated)
            }
        }
    }
}

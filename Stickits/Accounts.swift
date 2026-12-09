import AppKit
import CryptoKit
import Network
import Security

struct CloudAccount: Codable, Identifiable, Equatable {
    var id: String
    var service: Service
    var label: String
    var clientID: String
}

struct Tokens: Codable {
    var access: String
    var refresh: String
    var expires: Date
    var desktopKey: String?
}
enum Vault {
    private static func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "org.stickits.desktop.oauth", kSecAttrAccount as String: id]
    }
    static func read(_ id: String) throws -> Tokens {
        var q = query(id)
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { throw StickitsError.message("Reconnect this account in Settings to resume sync.") }
        return try JSONDecoder().decode(Tokens.self, from: data)
    }
    static func write(_ tokens: Tokens, _ id: String) throws {
        let data = try JSONEncoder().encode(tokens)
        let attrs = [kSecValueData as String: data]
        var status = SecItemUpdate(query(id) as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(id); q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StickitsError.message("Keychain could not save the account (\(status)).") }
    }
    static func remove(_ id: String) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw StickitsError.message("Keychain could not disconnect the account.") }
    }
}

private extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}

// The listener binds only to loopback. A wrong-state request is ignored so a
// stray browser request cannot terminate the legitimate sign-in.
@MainActor private final class Loopback {
    private var listener: NWListener?
    private var startup: CheckedContinuation<UInt16, Error>?
    private var finish: CheckedContinuation<String, Error>?
    private var result: Result<String, Error>?
    private var timeout: Task<Void, Never>?
    func start(state: String) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        listener = server
        server.newConnectionHandler = { [weak self] c in
            MainActor.assumeIsolated {
                c.start(queue: .main)
                self?.read(c, state: state, buffer: Data())
            }
        }
        server.stateUpdateHandler = { [weak self] status in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch status {
                case .ready:
                    if let port = server.port { self.startup?.resume(returning: port.rawValue); self.startup = nil }
                case .failed(let error): self.end(.failure(error))
                default: break
                }
            }
        }
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            if !Task.isCancelled { self?.end(.failure(StickitsError.message("Sign-in timed out. Connect again to retry."))) }
        }
        return try await withCheckedThrowingContinuation { startup = $0; server.start(queue: .main) }
    }
    private func read(_ c: NWConnection, state: String, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, ended, error in
            MainActor.assumeIsolated {
                guard let self, let chunk, error == nil else { c.cancel(); return }
                var data = buffer; data.append(chunk)
                if data.count > 16384 { c.cancel(); return }
                guard let request = String(data: data, encoding: .utf8), request.contains("\r\n\r\n") else {
                    if ended { c.cancel() } else { self.read(c, state: state, buffer: data) }; return
                }
                let parts = request.components(separatedBy: "\r\n")[0].split(separator: " ")
                let url = parts.count == 3 ? URLComponents(string: String(parts[1])) : nil
                func item(_ key: String) -> String? { url?.queryItems?.first { $0.name == key }?.value }
                let valid = parts.first == "GET" && url?.path == "/" && item("state") == state
                let body = valid ? "You can return to Stickits." : "Unrecognized request."
                let response = "HTTP/1.1 \(valid ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/plain\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
                c.send(content: Data(response.utf8), completion: .contentProcessed { _ in c.cancel() })
                guard valid else { return }
                if let code = item("code") { self.end(.success(code)) }
                else { self.end(.failure(StickitsError.message("Sign-in was declined. You can try again in Settings."))) }
            }
        }
    }
    func end(_ value: Result<String, Error>) {
        guard result == nil else { return }
        result = value; timeout?.cancel()
        listener?.stateUpdateHandler = nil; listener?.cancel(); listener = nil
        if case .failure(let error) = value { startup?.resume(throwing: error); startup = nil }
        finish?.resume(with: value); finish = nil
    }
    func code() async throws -> String {
        if let result { return try result.get() }
        return try await withCheckedThrowingContinuation { finish = $0 }
    }
}

@MainActor enum OAuth {
    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URL
    }
    private static func tokenURL(_ service: Service) -> URL {
        URL(string: service == .google ? "https://oauth2.googleapis.com/token" : "https://login.microsoftonline.com/common/oauth2/v2.0/token")!
    }
    private static func exchange(_ fields: [String: String], account: CloudAccount, old: Tokens?, desktopKey: String?) async throws -> Tokens {
        var values = fields; values["client_id"] = account.clientID
        if account.service == .google, let desktopKey, !desktopKey.isEmpty { values["client_secret"] = desktopKey }
        func escape(_ text: String) -> String {
            text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~")))!
        }
        var req = URLRequest(url: tokenURL(account.service))
        req.httpMethod = "POST"; req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(values.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (response as? HTTPURLResponse)?.statusCode == 200, let access = obj?["access_token"] as? String,
              let refresh = obj?["refresh_token"] as? String ?? old?.refresh else {
            throw StickitsError.message("\(account.service.rawValue) sign-in needs attention (\(obj?["error"] as? String ?? "token unavailable")). Reconnect in Settings.")
        }
        let tokens = Tokens(access: access, refresh: refresh, expires: Date().addingTimeInterval(obj?["expires_in"] as? Double ?? 3600), desktopKey: desktopKey)
        try Vault.write(tokens, account.id)
        return tokens
    }
    static func connect(_ account: CloudAccount, desktopKey: String?) async throws {
        let google = account.service == .google
        let verifier = random(), state = random(), callback = Loopback()
        let port = try await callback.start(state: state)
        let redirect = "http://\(google ? "127.0.0.1" : "localhost"):\(port)/"
        var url = URLComponents(string: google ? "https://accounts.google.com/o/oauth2/v2/auth" : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize")!
        var fields = ["client_id": account.clientID, "response_type": "code", "redirect_uri": redirect,
                      "state": state, "scope": google ? "https://www.googleapis.com/auth/tasks" : "offline_access Tasks.ReadWrite",
                      "code_challenge_method": "S256", "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL]
        fields["prompt"] = google ? "consent" : "select_account"
        if google { fields["access_type"] = "offline" }
        url.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let authURL = url.url, NSWorkspace.shared.open(authURL) else {
            let error = StickitsError.message("Could not open the sign-in page."); callback.end(.failure(error)); throw error
        }
        let code = try await callback.code()
        _ = try await exchange(["grant_type":"authorization_code","code":code,"code_verifier":verifier,"redirect_uri":redirect], account: account, old: nil, desktopKey: desktopKey)
    }
    static func token(_ account: CloudAccount, refresh: Bool = false) async throws -> String {
        let old = try Vault.read(account.id)
        if !refresh && old.expires.timeIntervalSinceNow > 90 { return old.access }
        return try await exchange(["grant_type":"refresh_token","refresh_token":old.refresh], account: account, old: old, desktopKey: old.desktopKey).access
    }
}


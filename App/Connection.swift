import CryptoKit
import Foundation
import Security

struct PairingLink {
    let endpoint: Endpoint
    let code: String

    init(_ text: String) throws {
        guard let url = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "tvremote", url.host == "pair", url.path.isEmpty,
              let items = url.queryItems, items.count == 4 else { throw BridgeError.invalidPairing }
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let host = item("host"), Endpoint.localIPv4(host),
              let port = item("port").flatMap(Int.init), port >= 1024, port <= 65535,
              let pin = item("pin"), pin.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
              let code = item("code"), Endpoint.validToken(code)
        else { throw BridgeError.invalidPairing }
        endpoint = Endpoint(host: host, port: port, pin: pin)
        self.code = code
    }
}

struct Endpoint: Codable, Equatable, Sendable {
    let host: String
    let port: Int
    let pin: String

    static func validToken(_ text: String) -> Bool {
        text.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil
    }

    static func localIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 4, zip(parts, numbers).allSatisfy({ (0...255).contains($0.1) && $0.0 == String($0.1) })
        else { return false }
        return numbers[0] == 10 || (numbers[0] == 172 && (16...31).contains(numbers[1]))
            || (numbers[0] == 192 && numbers[1] == 168)
    }
}

struct Pairing: Codable {
    let endpoint: Endpoint
    let token: String

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: Bundle.main.bundleIdentifier ?? "org.example.tvremote",
        kSecAttrAccount as String: "mac-bridge",
    ]

    static func load() -> Pairing? {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        let bytes = try JSONEncoder().encode(self)
        var request = Self.query
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        request[kSecValueData as String] = bytes
        var status = SecItemAdd(request as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        }
        guard status == errSecSuccess else { throw BridgeError.keychain }
    }

    static func remove() { SecItemDelete(query as CFDictionary) }
}

struct EmulatorTarget: Decodable, Hashable, Identifiable, Sendable {
    let serial: String
    let name: String
    let transport: Int
    var id: String { "\(serial):\(transport)" }
}

struct EmulatorInventory: Decodable {
    let emulators: [EmulatorTarget]
}

enum BridgeError: LocalizedError {
    case invalidPairing, denied, busy, unavailable, targetUnavailable, keychain
    var errorDescription: String? {
        switch self {
        case .invalidPairing: return "Bu kod geçerli bir TV kumandası eşleştirmesi değil."
        case .denied: return "Mac eşleştirmeyi kabul etmedi. Güncel QR kodunu okut."
        case .busy: return "Köprü meşgul. Tekrar dene."
        case .unavailable: return "Emülatöre erişilemiyor."
        case .targetUnavailable: return "Emülatör bağlantısı değişti. Bir emülatör seç."
        case .keychain: return "Eşleştirme iPhone’a kaydedilemedi."
        }
    }
}

final class PinnedConnection: Sendable {
    private let endpoint: Endpoint
    private let token: String?
    private let session: URLSession

    init(endpoint: Endpoint, token: String? = nil) {
        self.endpoint = endpoint
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 14
        session = URLSession(configuration: config, delegate: TrustPin(endpoint: endpoint), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func perform(_ path: String, body: [String: String]? = nil, target: EmulatorTarget? = nil) async throws -> Data {
        var address = URLComponents()
        address.scheme = "https"
        address.host = endpoint.host
        address.port = endpoint.port
        address.path = path
        guard let url = address.url else { throw BridgeError.invalidPairing }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: path == "/frame" ? 13 : 5)
        if let target {
            request.setValue(target.serial, forHTTPHeaderField: "X-Emulator-Serial")
            request.setValue(target.name, forHTTPHeaderField: "X-Emulator-Name")
            request.setValue(String(target.transport), forHTTPHeaderField: "X-Emulator-Transport")
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BridgeError.unavailable }
        switch http.statusCode {
        case 200: return data
        case 403: throw BridgeError.denied
        case 409: throw BridgeError.targetUnavailable
        case 429: throw BridgeError.busy
        default: throw BridgeError.unavailable
        }
    }
}

private final class TrustPin: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let endpoint: Endpoint
    init(endpoint: Endpoint) { self.endpoint = endpoint }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              challenge.protectionSpace.host == endpoint.host,
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map({ String(format: "%02x", $0) }).joined() == endpoint.pin,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

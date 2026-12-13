import Foundation
import Security

/// What a receiver that wants pairing knows this Mac by: one identity for the app, and the keys
/// each receiver handed out. The keys are in the login keychain.
enum AirPlayCredentials {
    private static let service = "net.gerdan.Pegel.airplay"
    private static var cache: [String: String?] = [:]

    /// The identity used when pairing and again when connecting (the sender's `--dacp`).
    static var clientID: String {
        let key = "airPlayClientID"
        if let known = UserDefaults.standard.string(forKey: key) { return known }
        let fresh = (0..<8).map { _ in String(format: "%02X", UInt8.random(in: 0...255)) }.joined()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }

    static func load(_ receiverID: String) -> String? {
        if let known = cache[receiverID] { return known }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: receiverID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        var result: String?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
            result = String(data: data, encoding: .utf8)
        }
        cache[receiverID] = .some(result)
        return result
    }

    static func save(_ receiverID: String, _ credentials: String) {
        remove(receiverID)
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: receiverID,
            kSecAttrLabel as String: "Pegel AirPlay",
            kSecValueData as String: Data(credentials.utf8),
        ]
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { NSLog("Pegel: pairing could not be stored (\(status))") }
        cache[receiverID] = .some(status == errSecSuccess ? credentials : nil)
    }

    static func remove(_ receiverID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: receiverID,
        ]
        SecItemDelete(query as CFDictionary)
        cache[receiverID] = .some(nil)
    }
}

/// Pairs with a receiver that shows a code on its screen (Apple TV, a Mac that allows it):
/// `cliairplay --pair-setup` makes the receiver show the code, asks for it and prints the keys.
final class AirPlayPairing {
    enum Failure: Error {
        /// The receiver turned pairing down before showing a code.
        case refused
        case cancelled
        case failed
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private var collectedOutput = Data()
    private var collectedErrors = Data()
    private var asked = false

    /// - Parameters:
    ///   - askCode: called on the main thread once the receiver shows its code; answer with the
    ///     code, or nil to give up.
    ///   - completion: called on the main thread with the keys.
    func run(receiver: AirPlayReceiver, binary: URL, localAddress: String,
             askCode: @escaping (@escaping (String?) -> Void) -> Void,
             completion: @escaping (Result<String, Failure>) -> Void) {
        process.executableURL = binary
        process.arguments = ["--pair-setup", "--port", String(receiver.port), "--dacp", AirPlayCredentials.clientID,
                             "--if", localAddress, "--client-name", "Pegel", receiver.address]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        var cancelled = false

        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                self.collectedErrors.append(data)
                let text = String(decoding: self.collectedErrors, as: UTF8.self)
                guard !self.asked, text.contains("Enter the PIN") else { return }
                self.asked = true
                askCode { code in
                    if let code, !code.isEmpty {
                        self.input.fileHandleForWriting.write(Data((code + "\n").utf8))
                    } else {
                        cancelled = true
                        self.process.terminate()
                    }
                }
            }
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async { self.collectedOutput.append(data) }
        }
        process.terminationHandler = { [self] finished in
            // After the pipes have been read to their end.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                let text = String(decoding: self.collectedOutput, as: UTF8.self)
                if let range = text.range(of: "CREDENTIALS: ") {
                    let keys = text[range.upperBound...].prefix { $0.isHexDigit }
                    completion(.success(String(keys)))
                } else if cancelled {
                    completion(.failure(.cancelled))
                } else {
                    completion(.failure(self.asked ? .failed : .refused))
                }
            }
        }
        do {
            try process.run()
        } catch {
            completion(.failure(.failed))
        }
    }
}

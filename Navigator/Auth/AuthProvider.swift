import Foundation

/// Manages API authentication. Phase 1 supports API key only.
/// Vertex AI (gcloud ADC) will be added in Phase 4.
@Observable
final class AuthProvider {

    private static let apiKeyKeychainKey = "gemini-api-key"

    var isAuthenticated: Bool {
        apiKey != nil && !apiKey!.isEmpty
    }

    /// The stored API key (loaded from Keychain).
    private(set) var apiKey: String?

    init() {
        apiKey = KeychainHelper.load(key: Self.apiKeyKeychainKey)
    }

    /// Save an API key to the Keychain.
    func setAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if KeychainHelper.save(key: Self.apiKeyKeychainKey, value: trimmed) {
            apiKey = trimmed
        }
    }

    /// Remove the stored API key.
    func clearAPIKey() {
        KeychainHelper.delete(key: Self.apiKeyKeychainKey)
        apiKey = nil
    }
}

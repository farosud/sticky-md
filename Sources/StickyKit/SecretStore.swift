/// Where API keys and other secrets live. StickyKit only asks for a secret by name; the app provides the store
/// (the macOS Keychain) and tests provide a fake. A secret is read right before it is used and is never stored.
public protocol SecretStore: Sendable {
    /// The secret saved under `name`, or nil when there is none.
    func secret(named name: String) throws -> String?
}

/// Why a provider's key could not be read. Carries names, never a key.
public enum ProviderKeyError: Error, Sendable, Equatable {
    /// The secret store has no item with the name in `api_key_ref`.
    case secretNotFound(name: String)
    /// The variable named by `api_key_env` is not set or is empty.
    case environmentVariableNotSet(String)
}

extension ProviderConfig {
    /// The provider's API key: from `secrets` when `api_key_ref` is set, else from `environment` when
    /// `api_key_env` is set. Nil when the provider needs no key (a local server).
    ///
    /// `environment` is empty by default, so an app never reads keys from its environment; a headless tool passes
    /// `ProcessInfo.processInfo.environment`. Errors thrown by the store pass through.
    public func apiKey(from secrets: any SecretStore, environment: [String: String] = [:]) throws -> String? {
        if let apiKeyRef {
            guard let key = try secrets.secret(named: apiKeyRef.name), !key.isEmpty else {
                throw ProviderKeyError.secretNotFound(name: apiKeyRef.name)
            }
            return key
        }
        if let apiKeyEnv {
            guard let key = environment[apiKeyEnv], !key.isEmpty else {
                throw ProviderKeyError.environmentVariableNotSet(apiKeyEnv)
            }
            return key
        }
        return nil
    }
}

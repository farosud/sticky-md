import Foundation

/// A reference to a secret kept outside the files, written `keychain:<name>`. Never the secret itself.
public struct SecretReference: Sendable, Equatable {
    /// The name of the item in the secret store.
    public let name: String

    /// Reads `keychain:<name>`; nil for anything else.
    public init?(_ text: String) {
        guard let match = text.wholeMatch(of: #/keychain:([A-Za-z0-9][A-Za-z0-9._-]*)/#) else { return nil }
        name = String(match.1)
    }

    /// The reference as written in the config.
    public var text: String { "keychain:\(name)" }
}

/// One entry of the config's `providers:` list: an endpoint that answers `@ai` and `/do` lines.
public struct ProviderConfig: Sendable, Equatable {
    /// The provider types this version reads. Spec 0.2 defines one.
    public enum Kind: String, Sendable, Equatable {
        case openAICompatible = "openai-compatible"
    }

    /// The name notes and `default_provider` use for this provider.
    public let name: String
    public let type: Kind
    /// The endpoint's base URL, for example `http://localhost:11434/v1`.
    public let baseURL: URL
    /// The provider's default model id.
    public let model: String?
    /// `api_key_ref`: where the key lives in the secret store.
    public let apiKeyRef: SecretReference?
    /// `api_key_env`: the environment variable that holds the key; for headless tools only.
    public let apiKeyEnv: String?

    /// Creates a provider.
    public init(
        name: String, type: Kind = .openAICompatible, baseURL: URL, model: String? = nil,
        apiKeyRef: SecretReference? = nil, apiKeyEnv: String? = nil
    ) {
        self.name = name
        self.type = type
        self.baseURL = baseURL
        self.model = model
        self.apiKeyRef = apiKeyRef
        self.apiKeyEnv = apiKeyEnv
    }
}

/// Why a `providers:` entry was skipped. Carries field names, never field values that could be a secret.
public enum ProviderProblem: Error, Sendable, Equatable {
    /// The entry is not a mapping.
    case notAMap
    /// A required field (`name`, `type` or `base_url`) is missing or not a string.
    case missingField(String)
    /// The name is not `[a-z0-9][a-z0-9-]*`.
    case invalidName
    /// The name is `ai`, which is reserved.
    case reservedName
    /// An earlier provider already has this name; the first one wins.
    case duplicateName(String)
    /// A type this version does not know (`anthropic` and `apple-on-device` are reserved, not valid yet).
    case unknownType(String)
    /// `base_url` is not an `http://` or `https://` URL.
    case invalidBaseURL
    /// `model` is not a non-empty string.
    case invalidModel
    /// `api_key_ref` is not `keychain:<name>`.
    case invalidAPIKeyRef
    /// `api_key_env` is not an environment variable name.
    case invalidAPIKeyEnv
    /// A field whose name would hold a secret (`api_key`, `token`...). Keys never live in files.
    case secretField(String)
}

/// Something wrong in a folder config. The rest of the config is still read.
public enum ConfigProblem: Error, Sendable, Equatable {
    /// A top-level line (1-based) that is not a `key: value` line, a continuation, a comment or blank.
    case malformedLine(Int)
    /// A top-level key whose value is not YAML that StickyKit reads.
    case unreadableValue(key: String)
    /// A top-level key that appears twice; readers see the last one.
    case duplicateKey(String)
    /// A top-level field whose name would hold a secret.
    case secretField(String)
    /// A known top-level field with the wrong type.
    case invalidField(String)
    /// The provider at this 0-based index of `providers:` was skipped.
    case skippedProvider(index: Int, ProviderProblem)
    /// `default_provider` names no usable provider.
    case unknownDefaultProvider(String)
}

/// A failure reading the config file.
public enum FolderConfigError: Error, Sendable {
    case readFailed(URL, underlying: any Error)
    case notUTF8(URL)
}

/// Why no provider or model could be chosen for an action.
public enum ProviderResolutionError: Error, Sendable, Equatable {
    /// No provider was asked for, the note names none and the config has no `default_provider`.
    case noProvider
    /// The chosen name is not a usable provider of the config.
    case unknownProvider(String)
    /// No model was asked for, the note names none and the provider has no `model`.
    case noModel(provider: String)
}

/// A provider together with the model an action will use.
public struct ResolvedProvider: Sendable, Equatable {
    public let provider: ProviderConfig
    public let model: String

    /// Creates a resolved provider.
    public init(provider: ProviderConfig, model: String) {
        self.provider = provider
        self.model = model
    }
}

/// The read-only view of `sticky.config.yml` that the AI runner needs: providers and the defaults.
///
/// Reading never fails on content: entries that cannot be used are skipped and listed in `problems`.
public struct FolderConfig: Sendable, Equatable {
    /// The config file names, in order of preference: `sticky.config.yml` wins and the two are never merged.
    public static let fileNames = ["sticky.config.yml", ".sticky.yml"]

    /// Field names that are refused because they would put a secret in a file.
    static let secretFieldNames: Set<String> = [
        "api_key", "apikey", "key", "secret", "token", "password", "bearer", "authorization", "client_secret",
        "access_token",
    ]

    /// `spec_version`: the default for new notes.
    public let specVersion: String?
    /// `default_provider`, as written (it may name a provider that was skipped; see `problems`).
    public let defaultProvider: String?
    /// The usable providers, in file order.
    public let providers: [ProviderConfig]
    /// Everything that was skipped or looks wrong.
    public let problems: [ConfigProblem]

    /// Creates a config from values, for callers that do not read a file.
    public init(specVersion: String? = nil, defaultProvider: String? = nil, providers: [ProviderConfig] = []) {
        self.specVersion = specVersion
        self.defaultProvider = defaultProvider
        self.providers = providers
        problems = []
    }

    /// Reads a config from its text.
    public init(contents: String) {
        var text = contents
        if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
        var lines = TextLine.split(text).map(\.text)
        // A YAML document start marker is allowed; blanking it keeps the line numbers.
        if let first = lines.firstIndex(where: { YAMLReader.isContent(Array($0.unicodeScalars)) }),
            lines[first].wholeMatch(of: #/---[ \t]*/#) != nil
        {
            lines[first] = ""
        }
        let map = FrontMatter(lines: lines)
        var problems: [ConfigProblem] = map.errors.compactMap { error in
            switch error {
            // Front matter lines are numbered from 2 (line 1 is the opening `---`); config lines from 1.
            case .malformedFrontMatterLine(let line): return .malformedLine(line - 1)
            case .unreadableValue(let key, _): return .unreadableValue(key: key)
            case .duplicateKey(let key, _): return .duplicateKey(key)
            case .invalidField, .unclosedResultBlock: return nil
            }
        }
        for key in map.keys where Self.secretFieldNames.contains(key.lowercased()) {
            problems.append(.secretField(key))
        }

        func string(_ key: String) -> String? {
            guard let value = map.value(key) else { return nil }
            if let string = value.stringValue { return string }
            problems.append(.invalidField(key))
            return nil
        }
        specVersion = string("spec_version")
        defaultProvider = string("default_provider")

        var providers: [ProviderConfig] = []
        switch map.value("providers") {
        case .list(let items)?:
            for (index, item) in items.enumerated() {
                do {
                    let provider = try Self.provider(item)
                    guard !providers.contains(where: { $0.name == provider.name }) else {
                        throw ProviderProblem.duplicateName(provider.name)
                    }
                    providers.append(provider)
                } catch let problem as ProviderProblem {
                    problems.append(.skippedProvider(index: index, problem))
                } catch {
                    problems.append(.skippedProvider(index: index, .notAMap))
                }
            }
        case nil, .null?: break
        default: problems.append(.invalidField("providers"))
        }
        self.providers = providers
        if let name = defaultProvider, !providers.contains(where: { $0.name == name }) {
            problems.append(.unknownDefaultProvider(name))
        }
        self.problems = problems
    }

    /// Reads the folder's config: `sticky.config.yml`, or else `.sticky.yml`. Nil when the folder has neither.
    public static func load(from folder: URL) throws -> FolderConfig? {
        for name in fileNames {
            let url = folder.appendingPathComponent(name)
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch {
                throw FolderConfigError.readFailed(url, underlying: error)
            }
            guard let contents = String(validating: data, as: UTF8.self) else {
                throw FolderConfigError.notUTF8(url)
            }
            return FolderConfig(contents: contents)
        }
        return nil
    }

    /// The usable provider with this name.
    public func provider(named name: String) -> ProviderConfig? {
        providers.first { $0.name == name }
    }

    /// Picks the provider and the model for an action (spec 4.2).
    ///
    /// Provider: the `provider` argument, else the note's `ai.provider`, else `default_provider`. Model: the
    /// `model` argument, else the note's `ai.model`, else the provider's `model`.
    public func resolve(
        provider: String? = nil, model: String? = nil, note: AIOverride? = nil
    ) throws -> ResolvedProvider {
        guard let name = provider ?? note?.provider ?? defaultProvider else {
            throw ProviderResolutionError.noProvider
        }
        guard let chosen = self.provider(named: name) else { throw ProviderResolutionError.unknownProvider(name) }
        guard let model = model ?? note?.model ?? chosen.model, !model.isEmpty else {
            throw ProviderResolutionError.noModel(provider: name)
        }
        return ResolvedProvider(provider: chosen, model: model)
    }

    /// Reads one `providers:` entry, or throws the `ProviderProblem` that makes it unusable.
    private static func provider(_ value: FrontMatterValue) throws -> ProviderConfig {
        guard case .map(let members) = value else { throw ProviderProblem.notAMap }
        if let secret = members.first(where: { secretFieldNames.contains($0.key.lowercased()) }) {
            throw ProviderProblem.secretField(secret.key)
        }
        func required(_ key: String) throws -> String {
            guard let text = value[key]?.stringValue else { throw ProviderProblem.missingField(key) }
            return text
        }
        func optional(_ key: String, or problem: ProviderProblem) throws -> String? {
            guard let field = value[key], field != .null else { return nil }
            guard let text = field.stringValue, !text.isEmpty else { throw problem }
            return text
        }

        let name = try required("name")
        guard name.wholeMatch(of: #/[a-z0-9][a-z0-9-]*/#) != nil else { throw ProviderProblem.invalidName }
        guard name != "ai" else { throw ProviderProblem.reservedName }
        let typeName = try required("type")
        guard let type = ProviderConfig.Kind(rawValue: typeName) else { throw ProviderProblem.unknownType(typeName) }
        let base = try required("base_url")
        guard base.wholeMatch(of: #/https?://[^\s]+/#) != nil, let baseURL = URL(string: base), baseURL.host != nil
        else { throw ProviderProblem.invalidBaseURL }
        let model = try optional("model", or: .invalidModel)
        let reference = try optional("api_key_ref", or: .invalidAPIKeyRef).map { text in
            guard let reference = SecretReference(text) else { throw ProviderProblem.invalidAPIKeyRef }
            return reference
        }
        let environment = try optional("api_key_env", or: .invalidAPIKeyEnv)
        if let environment, environment.wholeMatch(of: #/[A-Za-z_][A-Za-z0-9_]*/#) == nil {
            throw ProviderProblem.invalidAPIKeyEnv
        }
        return ProviderConfig(
            name: name, type: type, baseURL: baseURL, model: model, apiKeyRef: reference, apiKeyEnv: environment)
    }
}

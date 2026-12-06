import CmuxTrace

/// A session's provider and model as a person says them: "Claude Opus 5.5", "Codex GPT-6.1 Sol";
/// the model's raw id only where no name is known for it.
enum HubDetailsModelName {
    /// The names Codex gives the models of his teams (his table, 6 Oct 12:07 and 12:40), known
    /// here so that every screen says them as the start window does, also before the app read
    /// Codex's own list.
    static let codexNames = ["gpt-6-astra": "GPT-6 Astra", "gpt-6.1-sol": "GPT-6.1 Sol"]

    /// The provider's name, then the model's when the app knows it, then the effort a hire was
    /// started with: "Claude Opus 5.5 · high".
    /// - Parameters:
    ///   - modelID: The raw id the session's transcript carries, or the one the app started a
    ///     hire with; nil while there is none.
    ///   - effort: The effort the app started a hire with; nil for a session the person linked.
    ///   - known: The name the app knows for the model (Codex's own list), nil for none.
    static func text(provider: SessionProvider, modelID: String?, effort: String? = nil, known: String? = nil) -> String {
        let model = name(provider: provider, modelID: modelID, known: known)
        guard let effort, !effort.isEmpty else { return model }
        return model + " · " + effort
    }

    /// The model's name alone, "Opus 5.5", "GPT-6 Astra": the app's, else the hub's own; nil
    /// when neither knows the id.
    static func modelName(provider: SessionProvider, modelID: String, known: String? = nil) -> String? {
        if let known = known?.trimmingCharacters(in: .whitespacesAndNewlines), !known.isEmpty, known != modelID { return known }
        switch provider {
        case .claude: return claudeName(modelID)
        case .codex: return codexNames[modelID]
        }
    }

    /// The provider's name, then the model's when it is known, else its id.
    private static func name(provider: SessionProvider, modelID: String?, known: String?) -> String {
        guard let modelID, !modelID.isEmpty else { return provider.displayName }
        let name = modelName(provider: provider, modelID: modelID, known: known) ?? modelID
        // A name that already starts with the provider's is not prefixed with it again.
        if name.lowercased().hasPrefix(provider.rawValue) { return name }
        return "\(provider.displayName) \(name)"
    }

    /// "Opus 5.5" for `claude-opus-5-5`: the name the app's pickers give the model, else the one
    /// its id spells (family and version, in either order, without a release date or a
    /// context-window mark). Nil for an id of another form.
    static func claudeName(_ modelID: String) -> String? {
        if let listed = AgentModelOption.claudeModels.first(where: { $0.modelID == modelID })?.displayName {
            return listed
        }
        // "claude-opus-5-5[1m]" is the same model with a larger window.
        let base = modelID.split(separator: "[", maxSplits: 1).first.map(String.init) ?? modelID
        var parts = base.lowercased().split(separator: "-").map(String.init)
        guard parts.first == "claude" else { return nil }
        parts.removeFirst()
        // A release suffix ends the name: "-latest", "-20251001", "-2025-10-01".
        if let release = parts.firstIndex(where: { $0 == "latest" || ($0.count >= 4 && $0.allSatisfy(\.isNumber)) }) {
            parts.removeSubrange(release...)
        }
        let family = parts.filter { $0.allSatisfy(\.isLetter) }
        let version = parts.filter { $0.allSatisfy(\.isNumber) }
        guard !family.isEmpty, family.count + version.count == parts.count else { return nil }
        let name = family.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return version.isEmpty ? name : "\(name) \(version.joined(separator: "."))"
    }
}

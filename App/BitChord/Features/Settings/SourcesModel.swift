import BitChordCore
import Foundation
import Observation
import Sources

extension AddonAddress.Failure {
    @MainActor var settingsMessage: String {
        switch self {
        case .invalid: return L10n.tr("addon_invalid_url")
        case .httpsRequired: return L10n.tr("addon_https_required")
        }
    }
}

// The state and rules of ui/screens/SourcesScreen.kt and its editors (SourceEditorAlert,
// apart from the views.

/// The Sources screen's list: the order sources are tried in, their switches, and what each row's
/// second line says.
@MainActor
@Observable
final class SourcesModel {
    let registry: SourceRegistry
    /// Last known reachability per source, filled in as the probes come back.
    private(set) var health: [String: SourceHealth] = [:]

    init(registry: SourceRegistry) {
        self.registry = registry
    }

    /// Addons first, in the user's drag order: they are the only rows whose order is theirs.
    var addons: [SourceConfig] { registry.configs.filter { $0.kind.isUserAdded } }

    /// Everything else, ranked by kind, which is fixed and not something a drag should argue with.
    var fixed: [SourceConfig] {
        registry.configs.filter { !$0.kind.isUserAdded }.sorted { $0.kind.rank < $1.kind.rank }
    }

    /// Probes every server-backed source so an addon gets a reachability line (the only feedback
    /// that a pasted URL was any good) and takes its manifest's own name.
    func refreshHealth() async {
        let results = await registry.refreshHealth()
        health.merge(results) { _, new in new }
    }

    /// The ceiling in force right now: the only one this screen can speak for.
    static func ceiling(settings: AppSettings, metered: Bool?) -> AudioQuality {
        metered == true ? settings.audioQualityCellular : settings.audioQualityWifi
    }

    /// Switched on, but not reached on this connection. Said on the row rather than by moving the
    /// switch, so the switch keeps meaning "I want this source".
    static func skippedByQuality(_ config: SourceConfig, ceiling: AudioQuality) -> Bool {
        config.enabled && !ceiling.permits(config.kind)
    }

    /// The group's footer: the order rule, then what caps lossless today if anything does.
    func footer(ceiling: AudioQuality) -> String {
        var text = L10n.sourcesOrderFooter
        let anyLosslessSource = registry.configs.contains { $0.enabled && $0.isComplete && $0.kind.canServeLossless }
        if ceiling != .lossless {
            text += "\n\n" + L10n.sourcesQualityCapped
        } else if !anyLosslessSource {
            text += "\n\n" + L10n.sourcesNoLossless
        }
        return text
    }

    /// An address that needs editing takes priority over the current quality limit.
    func statusLine(_ config: SourceConfig, ceiling: AudioQuality, metered: Bool) -> String {
        if case .addressBlocked(let failure) = health[config.id] { return failure.settingsMessage }
        if Self.skippedByQuality(config, ceiling: ceiling) {
            return L10n.sourceSkippedByQuality(metered ? L10n.mobileData : L10n.wifi, ceiling.settingsLabel)
        }
        return Self.statusLine(config, health: health[config.id])
    }

    static func statusLine(_ config: SourceConfig, health: SourceHealth?) -> String {
        let labels = config.kind.labels.prefix(3).joined(separator: " · ")
        if !config.isComplete { return L10n.sourceSetupRequired }
        if config.kind == .jioSaavn { return L10n.jiosaavnMismatchWarning }
        switch health {
        case .ok(let detail): return ([detail].compactMap { $0 } + [labels]).joined(separator: " · ")
        case .rejected(let reason): return reason
        case .addressBlocked(let failure): return failure.settingsMessage
        case .unreachable(let reason): return L10n.sourceUnreachable(reason)
        case nil: return config.kind.needsServer ? L10n.checking : labels
        }
    }

    /// Only a rejection is coloured: a server that is merely down will be up again on its own.
    func isRejected(_ config: SourceConfig) -> Bool {
        if case .addressBlocked = health[config.id] { return true }
        if case .rejected = health[config.id] { return true }
        return false
    }

    /// YouTube gets no switch at all: it can't be switched off.
    static func hasSwitch(_ config: SourceConfig) -> Bool { config.kind != .youtube }

    /// Anything the user configured is theirs to edit; JioSaavn and YouTube have no address.
    static func isEditable(_ config: SourceConfig) -> Bool { config.kind.needsServer }

    /// Flips a source. Returns true instead when turning JioSaavn on needs the mismatch warning
    /// confirmed first (then call ``confirmJioSaavn()``).
    func setEnabled(_ config: SourceConfig, _ on: Bool) -> Bool {
        if config.kind == .jioSaavn && on && !config.enabled { return true }
        registry.setEnabled(config.id, on)
        return false
    }

    func confirmJioSaavn() {
        if let jioSaavn = registry.configs.first(where: { $0.kind == .jioSaavn }) {
            registry.setEnabled(jioSaavn.id, true)
        }
    }

    /// A drag within the addons.
    func moveAddons(from source: IndexSet, to destination: Int) {
        var ids = addons.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        registry.reorderAddons(ids)
    }

    /// Removes a user-added source by config.
    func removeAddon(_ config: SourceConfig) {
        guard config.kind.isUserAdded else { return }
        registry.remove(config.id)
    }
}

/// Add or edit a source that has an address (SourcesScreen.kt `SourceEditorAlert`).
///
/// Test is offered rather than required: a server that happens to be asleep is still worth saving.
/// Both buttons identify what is at the URL, refuse a duplicate and probe it; Save then stores a
/// success even when the probe was unhappy, but never a URL nothing can be made of.
@MainActor
@Observable
final class AddonEditorModel {
    let registry: SourceRegistry
    let original: SourceConfig
    let isNew: Bool
    /// Changing the address clears the result: it described the address it was run against.
    var url: String { didSet { if url != oldValue { status = nil } } }
    private(set) var busy = false
    private(set) var status: String?
    private(set) var statusIsGood = false

    init(registry: SourceRegistry, config: SourceConfig) {
        self.registry = registry
        original = config
        isNew = registry.config(config.id) == nil
        url = config.baseUrl
    }

    var title: String { isNew ? L10n.addAddon : original.displayName }
    private var address: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    var addressError: String? {
        // Give guidance on public HTTP immediately. Wait for submission to flag incomplete input.
        guard AddonAddress.issue(for: URL(string: address)) == .httpsRequired else { return nil }
        return AddonAddress.Failure.httpsRequired.settingsMessage
    }
    var canSubmit: Bool { !busy && !address.isEmpty && addressError == nil }

    func proxyChanged() {
        status = nil
        if !isNew { registry.reloadAddonRoutes() }
    }

    func discardUnusedProxy() {
        guard isNew, original.kind == .addon, registry.config(original.id) == nil else { return }
        do { try AddonProxyStore.shared.save(AddonProxy(mode: .inherit), for: original.id) }
        catch { DebugLog.w("Sources", "Could not remove the draft proxy") }
    }

    /// Runs the check; returns true when the source was stored.
    @discardableResult
    func run(save: Bool) async -> Bool {
        guard canSubmit else { return false }
        busy = true
        status = nil
        defer { busy = false }
        let editing = isNew ? nil : original
        let found: SourceConfig
        do {
            found = try await registry.identify(address, editing: editing, newAddonID: original.id)
        } catch {
            statusIsGood = false
            let message = (error as? AddonAddress.Failure)?.settingsMessage ?? error.localizedDescription
            status = message.isEmpty ? L10n.sourceUnrecognised : message
            return false
        }
        // Checked against the identified base rather than the typed text, so an addon's root and
        // its manifest.json are recognised as the one source they are.
        if let existing = registry.duplicateOf(found.baseUrl, exceptId: editing?.id) {
            statusIsGood = false
            status = L10n.sourceAlreadyAdded(existing.displayName)
            return false
        }
        let health = await registry.probeCandidate(found)
        statusIsGood = health.isOk
        switch health {
        case .ok(let detail): status = ([L10n.connected, found.kind.label] + [detail].compactMap { $0 }).joined(separator: " · ")
        case .rejected(let reason), .unreachable(let reason): status = reason
        case .addressBlocked(let failure):
            status = failure.settingsMessage
            return false
        }
        guard save else { return false }
        if isNew { registry.add(found) } else { registry.update(found) }
        return true
    }

    func remove() {
        registry.remove(original.id)
    }
}

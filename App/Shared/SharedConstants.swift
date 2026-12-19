// Shared constants and dynamic App Group resolution across the app and extensions (AltStore/SideStore, LC+SideStore, and mobileprovision fallback).

import Foundation

/// Code compiled into the app, the widget extension and the Share Extension.
enum SharedConstants {
    /// Default Xcode / TrollStore App Group identifier.
    static let defaultAppGroup = "group.com.music.bitchord"
    private static let baseBundleIdentifier = "com.music.bitchord"

    /// Containing host `.app` bundle (resolves two levels up from `.appex` extensions).
    static var hostAppBundle: Bundle {
        let main = Bundle.main
        guard main.bundleURL.pathExtension == "appex" else { return main }
        let appURL = main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        return Bundle(url: appURL) ?? main
    }

    private static var widgetExtensionBundle: Bundle? {
        guard let pluginsURL = hostAppBundle.builtInPlugInsURL else { return nil }
        let exactURL = pluginsURL.appending(path: "BitChordWidgetExtension.appex", directoryHint: .isDirectory)
        if let bundle = Bundle(url: exactURL) {
            return bundle
        }
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: pluginsURL,
            includingPropertiesForKeys: nil
        ) else {
            return nil
        }
        for url in entries where url.pathExtension == "appex" && url.lastPathComponent.localizedCaseInsensitiveContains("widget") {
            if let bundle = Bundle(url: url) { return bundle }
        }
        return nil
    }

    /// App Groups actually granted in this process's code signature (what Feather/zsign
    /// really signed, after Merge Entitlements rewrote the profile's wildcards).
    // csops(CS_OPS_ENTITLEMENTS_BLOB) — SecTask is macOS-only, so read the
    // signed entitlements blob of our own process directly.
    @_silgen_name("csops")
    private static func csops(_ pid: Int32, _ ops: UInt32, _ buffer: UnsafeMutableRawPointer?, _ size: Int) -> Int32

    static var signedAppGroups: [String] {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let result = buffer.withUnsafeMutableBytes { raw in
            csops(getpid(), 7, raw.baseAddress, raw.count)
        }
        guard result == 0 else { return [] }
        // Blob: uint32 magic, uint32 length (big-endian), then entitlements plist XML.
        let length = buffer.withUnsafeBytes { raw -> Int in
            Int(UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
        }
        guard length > 8, length <= buffer.count,
              let plist = try? PropertyListSerialization.propertyList(
                from: Data(buffer[8..<length]), options: [], format: nil
              ) as? [String: Any],
              let groups = plist["com.apple.security.application-groups"] as? [String]
        else { return [] }
        return groups
    }

    /// Every plausible spelling of a granted group: verbatim, `*` expanded to the
    /// host bundle ID (Feather replaces `*` with the bundle ID, so a profile group
    /// of `*` is signed as just the bundle ID and `group.*` as `group.<bundleID>`),
    /// and a `group.`-prefixed variant when the granted string lacks it.
    private static func appendExpanded(_ group: String, to list: inout [String]) {
        let hostID = hostAppBundle.bundleIdentifier ?? baseBundleIdentifier
        var variants = [group]
        if group.contains("*") {
            variants.append(group.replacingOccurrences(of: "*", with: hostID))
        }
        for variant in variants {
            appendUnique(variant, to: &list)
            if !variant.hasPrefix("group.") {
                appendUnique("group.\(variant)", to: &list)
            }
        }
    }

    /// Human-readable diagnostics for the Widgets screen.
    static var appGroupDiagnostics: String {
        let profile = provisioningMetadata(for: hostAppBundle).applicationGroups
        return "bundle: \(hostAppBundle.bundleIdentifier ?? "?") · signed groups: "
            + (signedAppGroups.isEmpty ? "none" : signedAppGroups.joined(separator: ", "))
            + " · profile groups: "
            + (profile.isEmpty ? "none" : profile.joined(separator: ", "))
    }

    /// Candidate App Group IDs in priority order: signed entitlements, `ALTAppGroups`, `embedded.mobileprovision`, derived bundle/team IDs, then `defaultAppGroup`.
    static var candidateAppGroups: [String] {
        var candidates: [String] = []

        // 0. Groups the signature actually grants (paid-cert/Feather case: the
        // profile's generic/wildcard group, rewritten at signing time).
        for group in signedAppGroups {
            appendExpanded(group, to: &candidates)
        }
        let bundles = uniqueBundles([Bundle.main, hostAppBundle, widgetExtensionBundle].compactMap { $0 })

        // 1. Explicit AltStore / SideStore ALTAppGroups overrides from Info.plist.
        for bundle in bundles {
            if let altGroups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
                for group in altGroups {
                    appendUnique(group, to: &candidates)
                }
            }
        }

        // 2. Provisioned App Groups extracted from embedded.mobileprovision (shared app+widget intersection first).
        let mainProvision = provisioningMetadata(for: Bundle.main)
        let hostProvision = Bundle.main.bundleURL == hostAppBundle.bundleURL
            ? mainProvision
            : provisioningMetadata(for: hostAppBundle)
        let widgetProvision = widgetExtensionBundle.map(provisioningMetadata(for:))

        let commonGroups: [String]
        if let widgetGroups = widgetProvision?.applicationGroups, !widgetGroups.isEmpty {
            let widgetSet = Set(widgetGroups)
            commonGroups = hostProvision.applicationGroups.filter { widgetSet.contains($0) }
        } else {
            commonGroups = hostProvision.applicationGroups
        }

        // Prefer BitChord-scoped provisioned groups before any shared host/LiveContainer group.
        for group in commonGroups where isBitChordGroup(group) {
            appendExpanded(group, to: &candidates)
        }
        for group in hostProvision.applicationGroups + mainProvision.applicationGroups where isBitChordGroup(group) {
            appendExpanded(group, to: &candidates)
        }

        // 3. Derived candidates when a signer omits ALTAppGroups (e.g., LC+SideStore / Sideloadly).
        if let hostID = hostAppBundle.bundleIdentifier, !hostID.isEmpty {
            appendUnique("group.\(hostID)", to: &candidates)
        }
        let teamIDs = (hostProvision.teamIdentifiers + mainProvision.teamIdentifiers + (widgetProvision?.teamIdentifiers ?? []))
        for teamID in teamIDs where !teamID.isEmpty {
            appendUnique("\(defaultAppGroup).\(teamID)", to: &candidates)
        }

        // 4. Remaining provisioned groups (shared intersection first, then individual bundle entitlements).
        for group in commonGroups {
            appendExpanded(group, to: &candidates)
        }
        for group in hostProvision.applicationGroups + mainProvision.applicationGroups + (widgetProvision?.applicationGroups ?? []) {
            appendExpanded(group, to: &candidates)
        }

        // 5. Default Xcode / TrollStore App Group fallback.
        appendUnique(defaultAppGroup, to: &candidates)
        return candidates
    }

    /// Active App Group shared by the app and its extensions (the now-playing snapshot, the share inbox).
    /// Resolves `ALTAppGroups`, signed `embedded.mobileprovision` entitlements, and `group.<bundleID>` dynamically, falling back to `defaultAppGroup`.
    static let appGroup: String = resolveAppGroup()

    /// True when the active App Group container and shared UserDefaults are accessible at runtime.
    static var isAppGroupAvailable: Bool {
        isContainerAccessible(for: appGroup)
    }

    private struct ProvisioningMetadata {
        var applicationGroups: [String] = []
        var teamIdentifiers: [String] = []
    }

    private static func isContainerAccessible(for group: String) -> Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil &&
        UserDefaults(suiteName: group) != nil
    }

    private static func resolveAppGroup() -> String {
        for group in candidateAppGroups {
            if isContainerAccessible(for: group) {
                return group
            }
        }
        return candidateAppGroups.first ?? defaultAppGroup
    }

    private static func appendUnique(_ group: String, to list: inout [String]) {
        let trimmed = group.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !list.contains(trimmed) else { return }
        list.append(trimmed)
    }

    private static func isBitChordGroup(_ group: String) -> Bool {
        group == defaultAppGroup || group.localizedCaseInsensitiveContains("bitchord")
    }

    private static func uniqueBundles(_ bundles: [Bundle]) -> [Bundle] {
        var seen: Set<URL> = []
        var unique: [Bundle] = []
        for bundle in bundles where seen.insert(bundle.bundleURL).inserted {
            unique.append(bundle)
        }
        return unique
    }

    private static func provisioningMetadata(for bundle: Bundle) -> ProvisioningMetadata {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            return ProvisioningMetadata()
        }
        let startTag = Data("<plist".utf8)
        let endTag = Data("</plist>".utf8)
        guard let startRange = data.range(of: startTag),
              let endRange = data.range(of: endTag, in: startRange.lowerBound..<data.endIndex) else {
            return ProvisioningMetadata()
        }
        let plistData = data[startRange.lowerBound..<endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(
            from: plistData,
            options: [],
            format: nil
        ) as? [String: Any] else {
            return ProvisioningMetadata()
        }
        let entitlements = plist["Entitlements"] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        let teams = (plist["TeamIdentifier"] as? [String] ?? []) +
            (plist["ApplicationIdentifierPrefix"] as? [String] ?? [])
        return ProvisioningMetadata(applicationGroups: groups, teamIdentifiers: teams)
    }

    /// The app's own URL scheme (`CFBundleURLSchemes` in BitChord-Info.plist).
    static let urlScheme = "bitchord"

    /// Opens the full player: the widget's tap target (Android's `PlayerDeepLink.EXTRA_OPEN_PLAYER`).
    static let openPlayerURL = URL(string: "bitchord://player")!

    /// Opens the native Audio Output sheet (AirPods, AirPlay, speaker, pipeline) from widget buttons.
    static let audioOutputURL = URL(string: "bitchord://audio-output")!

    /// The class the app registers under this Objective-C name to serve the widget's buttons and
    /// Siri. Looked up at run time because the widget and Share Extension are compiled from the same
    /// Shared sources but don't contain it (see ``SystemIntentBridge``).
    static let intentHandlerClassName = "BitChordSystemIntentHandler"
}

import Foundation

#if DEBUG
/// Debug-build launch arguments that open the account screens for screenshots and manual checks.
/// Release builds ignore them.
///
/// - `-accountOpen account | listenBrainzToken | lastfmLogin | library | spotifyImport` opens
///   that screen (alerts on top of their page; `library` is the Library tab, for its top bar).
enum AccountDebugLaunch {
    enum Target: String {
        case account, library, spotifyImport
        case listenBrainzToken, lastfmLogin
    }

    static var target: Target? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-accountOpen"), index + 1 < arguments.count else { return nil }
        return Target(rawValue: arguments[index + 1])
    }

    @MainActor private static var consumed: Set<Target> = []

    /// Consumed once, by the first screen that acts on it.
    @MainActor static func take(_ wanted: Target) -> Target? {
        guard target == wanted, !consumed.contains(wanted) else { return nil }
        consumed.insert(wanted)
        return wanted
    }

    /// The alert a page should open for `target`, if it names one.
    @MainActor static func takeAlert(_ alert: AccountAlert) -> AccountAlert? {
        guard let wanted = Target(rawValue: alert.rawValue) else { return nil }
        return take(wanted) == nil ? nil : alert
    }
}
#endif

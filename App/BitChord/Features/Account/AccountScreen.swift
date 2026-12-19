import BitChordCore
import SwiftUI

/// Account & integrations: scrobbling only (ListenBrainz and Last.fm). The app is always
/// always signed out, so no account card or sign-in rows remain.
struct AccountScreen: View {
    @Environment(AppSettings.self) private var settings
    @State private var alert: AccountAlert?

    var body: some View {
        List {
            Section {
                EmptyView()
            } header: {
                Text(L10n.accountIntegrations)
                    .font(AppTheme.Typeface.display)
                    .foregroundStyle(Color(.label))
                    .textCase(nil)
                    .accessibilityAddTraits(.isHeader)
                    .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 14, trailing: 4))
            }

            if AppSettings.scrobblingAvailable {
                scrobblingGroups
            } else {
                SettingsGroup(header: L10n.scrobbling, footer: L10n.scrobblingPausedFooter) {
                    SettingsRow(symbol: "cloud.fill", title: "ListenBrainz", subtitle: L10n.backInFutureVersion, enabled: false)
                    SettingsRow(symbol: AppSymbol.history, title: "Last.fm", subtitle: L10n.backInFutureVersion, enabled: false)
                }
            }
        }
        .settingsGroupList()
        .contentMargins(.bottom, 24, for: .scrollContent)
        .navigationTitle(L10n.accountScrobbling)
        .navigationBarTitleDisplayMode(.inline)
        .accountAlert($alert) { which in
            switch which {
            case .lastfmLogin:
                LastfmLoginAlert(onDismiss: closeAlert,
                                 signIn: AccountScrobbling.liveLastfmSignIn(settings: settings),
                                 browserSignIn: AccountScrobbling.liveLastfmBrowserSignIn(settings: settings))
            default:
                ListenBrainzTokenAlert(onDismiss: closeAlert)
            }
        }
        #if DEBUG
        .onAppear {
            if let open = AccountDebugLaunch.takeAlert(.listenBrainzToken) ?? AccountDebugLaunch.takeAlert(.lastfmLogin) {
                present(open)
            }
        }
        #endif
    }

    @ViewBuilder
    private var scrobblingGroups: some View {
        @Bindable var settings = settings
        let lbConnected = AccountScrobbling.listenBrainzConnected(settings)
        let lastfmActive = AccountScrobbling.lastfmActive(settings)
        SettingsGroup(header: L10n.scrobbling, footer: L10n.scrobblingFooter) {
            AccountSwitchRow(symbol: "cloud.fill", title: "ListenBrainz",
                             subtitle: AccountScrobbling.listenBrainzSubtitle(settings),
                             isOn: Binding(get: { settings.listenBrainzEnabled }, set: { checked in
                                 switch AccountScrobbling.listenBrainzSwitch(to: checked, settings: settings) {
                                 case .openLogin: present(.listenBrainzToken)
                                 case .set(let value): settings.listenBrainzEnabled = value
                                 }
                             }),
                             onTap: { present(.listenBrainzToken) })
            if lbConnected {
                SettingsToggleRow(symbol: "waveform", title: L10n.scrobblePrimaryArtistOnly,
                                  subtitle: L10n.scrobblePrimaryArtistOnlySubtitle,
                                  isOn: $settings.listenBrainzPrimaryArtistOnly)
            }
            AccountSwitchRow(symbol: AppSymbol.history, title: "Last.fm",
                             subtitle: AccountScrobbling.lastfmSubtitle(settings),
                             isOn: Binding(get: { settings.lastfmEnabled }, set: { checked in
                                 switch AccountScrobbling.lastfmSwitch(to: checked, settings: settings) {
                                 case .openLogin: present(.lastfmLogin)
                                 case .set(let value): settings.lastfmEnabled = value
                                 }
                             }),
                             onTap: {
                                 if AccountScrobbling.tapLastfmRow(settings: settings) { present(.lastfmLogin) }
                             })
            if lastfmActive {
                SettingsToggleRow(symbol: "waveform", title: L10n.scrobbleTracks,
                                  subtitle: L10n.scrobbleTracksSubtitle, isOn: $settings.lastfmScrobbleEnabled)
                SettingsToggleRow(symbol: "waveform", title: L10n.scrobblePrimaryArtistOnly,
                                  subtitle: L10n.scrobblePrimaryArtistOnlySubtitle, isOn: $settings.lastfmPrimaryArtistOnly)
                SettingsToggleRow(symbol: "waveform", title: L10n.nowPlaying,
                                  subtitle: L10n.lastfmNowPlayingSubtitle, isOn: $settings.lastfmNowPlaying)
            }
        }

        if lastfmActive {
            SettingsGroup(header: L10n.scrobbleTiming) {
                SettingsSliderRow(symbol: "slider.horizontal.3", title: L10n.minSongDuration,
                                  subtitle: L10n.minSongDurationSubtitle,
                                  value: AccountScrobbling.secondsLabel(settings.scrobbleMinDuration),
                                  sliderValue: Binding(get: { Double(settings.scrobbleMinDuration) },
                                                       set: { settings.scrobbleMinDuration = Int($0.rounded()) }),
                                  range: AccountScrobbling.minDurationRange, step: AccountScrobbling.minDurationStep)
                SettingsSliderRow(symbol: "slider.horizontal.3", title: L10n.scrobbleDelay,
                                  subtitle: L10n.scrobbleDelaySubtitle,
                                  value: AccountScrobbling.percentLabel(settings.scrobbleDelayPercent),
                                  sliderValue: Binding(get: { Double(settings.scrobbleDelayPercent) },
                                                       set: { settings.scrobbleDelayPercent = Float($0) }),
                                  range: AccountScrobbling.delayPercentRange, step: AccountScrobbling.delayPercentStep)
                SettingsSliderRow(symbol: "slider.horizontal.3", title: L10n.maxDelay,
                                  subtitle: L10n.maxDelaySubtitle,
                                  value: AccountScrobbling.secondsLabel(settings.scrobbleDelaySeconds),
                                  sliderValue: Binding(get: { Double(settings.scrobbleDelaySeconds) },
                                                       set: { settings.scrobbleDelaySeconds = Int($0.rounded()) }),
                                  range: AccountScrobbling.maxDelayRange, step: AccountScrobbling.maxDelayStep)
            }
        }
    }

    private func present(_ which: AccountAlert) {
        setAccountAlert($alert, which)
    }

    private func closeAlert() {
        setAccountAlert($alert, nil)
    }
}

/// A round account photo with a hairline ring, or a person glyph on a filled circle when there is
/// none (Android's `AsyncImage … thumbnailBorder(CircleShape)` / `Icons.Rounded.Person`).
struct AccountAvatar: View {
    let url: String?
    let size: CGFloat
    var placeholderSymbol = "person.fill"

    var body: some View {
        Group {
            if let url, let parsed = URL(string: url) {
                ArtworkImage(url: parsed, cornerRadius: 0, placeholderSymbol: placeholderSymbol)
            } else {
                ZStack {
                    Color(.systemGray4)
                    Image(systemName: placeholderSymbol)
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// A row with a switch whose body does something else when tapped (Android `SettingsRow` with a
/// `Switch` trailing and its own `onClick`): ListenBrainz opens the token alert, Last.fm signs in or
/// out. The switch stays a separate control for VoiceOver.
struct AccountSwitchRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onTap) {
                HStack(spacing: 0) {
                    SettingsIcon(symbol: symbol)
                    Spacer().frame(width: SettingsMetrics.iconGap)
                    SettingsRowText(title: title, subtitle: subtitle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            Spacer(minLength: 12)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .tint(AppTheme.switchTint)
                .selectionHaptic(trigger: isOn)
        }
        .frame(minHeight: 28)
    }
}

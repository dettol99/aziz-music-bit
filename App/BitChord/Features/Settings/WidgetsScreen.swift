// Widgets settings screen: live visual previews of Artwork, Glass, Vinyl, Minimal, and Lock Screen widgets with App Group diagnostics.

#if canImport(ActivityKit)
import ActivityKit
#endif
import BitChordCore
import os
import PhotosUI
import SwiftUI
import UIKit
import WidgetKit

/// Opened from Settings → Widgets.
/// Shows live visual previews of every widget size/style, App Group status, and a manual reload trigger.
struct WidgetsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(AppRouter.self) private var router
    @Environment(PlayerController.self) private var player

    @State private var selectedStyle: WidgetStyle = WidgetStyle.loadPreferred()
    @State private var selectedLockStyle: LockWidgetStyle = LockWidgetStyle.loadPreferred()
    @State private var liveActivityEnabled: Bool = AppSettings.shared.liveActivityEnabled
    @State private var systemLiveActivitiesAllowed: Bool = true
    @State private var liveSnapshot: NowPlayingSnapshot?
    @State private var liveArt: WidgetArt?
    @State private var playerSnapshot: NowPlayingSnapshot?
    @State private var playerArt: WidgetArt?
    @State private var refreshNotice: String?
    @State private var wallpaperConfig: WidgetWallpaperConfig = WidgetWallpaperConfig.load()
    @State private var hasWallpaper: Bool = WidgetWallpaperStore.hasWallpaper
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var idlePreviewSmall: UIImage?
    @State private var idlePreviewMedium: UIImage?

    private static let logger = Logger(subsystem: "com.music.bitchord", category: "WidgetsScreen")

    private static let fallbackArt: WidgetArt? = WidgetArt.sharedSampleArt

    private static var fallbackSnapshot: NowPlayingSnapshot {
        NowPlayingSnapshot(
            videoId: "preview",
            title: "Starboy",
            artist: "The Weeknd",
            albumName: "After Hours",
            isPlaying: true,
            isLiked: true,
            shuffleEnabled: true,
            repeatMode: "OFF",
            hasNext: true,
            hasPrevious: true,
            positionMs: 88_000,
            durationMs: 248_000,
            updatedAt: .now
        )
    }

    private var activePreviewSnapshot: NowPlayingSnapshot? {
        liveSnapshot ?? WidgetSnapshotObserver.snapshot(of: player) ?? playerSnapshot
    }

    private var previewSnapshot: NowPlayingSnapshot {
        activePreviewSnapshot ?? Self.fallbackSnapshot
    }

    private var previewArt: WidgetArt? {
        guard activePreviewSnapshot != nil else { return Self.fallbackArt }
        if liveSnapshot != nil {
            return liveArt ?? playerArt ?? Self.fallbackArt
        }
        return playerArt ?? Self.fallbackArt
    }

    private var previewHeaderTitle: String {
        if liveSnapshot != nil { return "Live Track Preview" }
        if playerSnapshot != nil { return "Loaded Track Preview" }
        return "Studio Sample Preview"
    }

    private var previewHeaderDetail: String {
        if liveSnapshot != nil { return previewSnapshot.title }
        if playerSnapshot != nil { return "\(previewSnapshot.title) · Press Play to sync Home Screen" }
        return "Play any song to preview with your active cover art"
    }

    var body: some View {
        List {
            // MARK: - Connection status / eSign warning
            if !SharedConstants.isAppGroupAvailable {
                esignWarningSection
            } else {
                connectionStatusSection
            }

            // MARK: - Live Activity & Dynamic Island
            liveActivitySection

            // MARK: - Transparent Idle Background
            transparentIdleSection

            // MARK: - Live Visual Gallery
            Section {
                Picker("Style", selection: $selectedStyle) {
                    ForEach(WidgetStyle.allCases, id: \.self) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 4)

                VStack(spacing: 18) {
                    previewLabel(
                        title: previewHeaderTitle,
                        detail: previewHeaderDetail
                    )

                    HStack(spacing: 12) {
                        widgetPreviewCard("2×2 Small") {
                            CompactWidgetView(snapshot: previewSnapshot, art: previewArt, style: selectedStyle, canvas: .inline)
                                .frame(width: 142, height: 142)
                        }
                        widgetPreviewCard("2×2 Idle") {
                            CompactWidgetView(
                                snapshot: nil,
                                art: nil,
                                style: selectedStyle,
                                canvas: .inline,
                                idleWallpaper: idlePreviewSmall,
                                idleDimOpacity: wallpaperConfig.dimOpacity
                            )
                            .frame(width: 142, height: 142)
                        }
                    }
                    .allowsHitTesting(false)

                    widgetPreviewCard("StandBy") {
                        HStack(spacing: 12) {
                            StandByWidgetContent(face: WidgetFace(previewSnapshot), art: previewArt, style: selectedStyle)
                                .padding(8)
                                .frame(width: 142, height: 142)
                            StandByWidgetContent(face: WidgetFace(nil), art: nil, style: selectedStyle)
                                .padding(8)
                                .frame(width: 142, height: 142)
                        }
                        .background(.black, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .allowsHitTesting(false)

                    widgetPreviewCard("4×2 Wide (Medium)") {
                        WideWidgetView(snapshot: previewSnapshot, art: previewArt, style: selectedStyle, canvas: .inline)
                            .frame(width: 296, height: 140)
                    }
                    .allowsHitTesting(false)

                    LivePillMusicBarPreview(
                        style: selectedStyle,
                        fallbackSnapshot: previewSnapshot,
                        fallbackArt: previewArt,
                        onOpenOutput: { router.present(.audioOutput) }
                    )

                    widgetPreviewCard("4×4 Large Player") {
                        LargeWidgetView(snapshot: previewSnapshot, art: previewArt, style: selectedStyle, canvas: .inline)
                            .frame(width: 296, height: 296)
                    }
                    .allowsHitTesting(false)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.11, blue: 0.19),
                            Color(red: 0.15, green: 0.09, blue: 0.16),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            } header: {
                Label("Home Screen Previews", systemImage: "iphone")
                    .textCase(nil)
                    .font(.subheadline.weight(.semibold))
            } footer: {
                Text("Selecting a style above updates all Home Screen BitChord widgets automatically.")
                    .font(.footnote)
            }

            // MARK: - Lock Screen Previews
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(LockWidgetStyle.allCases, id: \.self) { lockStyle in
                            let selected = selectedLockStyle == lockStyle
                            Button {
                                Haptics.shared.play(.select)
                                selectedLockStyle = lockStyle
                            } label: {
                                Text(lockStyle.displayName)
                                    .font(.subheadline.weight(selected ? .semibold : .medium))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        selected ? Color.accentColor : Color.secondary.opacity(0.14),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(selected ? AppTheme.onAccent : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                VStack(spacing: 14) {
                    VStack(spacing: 5) {
                        LockInlineWidgetView(snapshot: previewSnapshot, lockStyle: selectedLockStyle, canvas: .inline)
                        Text("Above Clock (Inline)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }

                    HStack(spacing: 18) {
                        VStack(spacing: 6) {
                            LockCircularWidgetView(snapshot: previewSnapshot, art: previewArt, lockStyle: selectedLockStyle, canvas: .inline)
                                .frame(width: 58, height: 58)
                            Text("Circular")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        VStack(spacing: 6) {
                            LockRectangularWidgetView(snapshot: previewSnapshot, art: previewArt, lockStyle: selectedLockStyle, canvas: .inline)
                                .frame(width: 214, height: 64)
                            Text("Bar")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.10, green: 0.12, blue: 0.18), Color(red: 0.05, green: 0.06, blue: 0.09)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .allowsHitTesting(false)
            } header: {
                Label("Lock Screen Previews", systemImage: "lock.iphone")
                    .textCase(nil)
                    .font(.subheadline.weight(.semibold))
            } footer: {
                Text("Long-press your Lock Screen → **Customize** → tap above the clock for **Inline**, or below the clock for **Circular** & **Bar**. Selecting a style above updates all Lock Screen BitChord widgets.")
                    .font(.footnote)
            }

            // MARK: - Reload & Diagnostics
            Section {
                Button {
                    syncAndReloadWidgets(reason: "Refreshed all widgets (\(selectedStyle.displayName))")
                } label: {
                    HStack {
                        Label("Refresh all widgets now", systemImage: "arrow.clockwise")
                        Spacer()
                        if refreshNotice != nil {
                            Text("Sent")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                        }
                    }
                }
            } footer: {
                Text(refreshNotice ?? "Widgets refresh automatically when playback changes or BitChord moves to the background.")
                    .font(.footnote)
            }
        }
        .collectionsListBottomInset()
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            selectedStyle = WidgetStyle.loadPreferred()
            selectedLockStyle = LockWidgetStyle.loadPreferred()
            liveActivityEnabled = AppSettings.shared.liveActivityEnabled
            #if canImport(ActivityKit)
            systemLiveActivitiesAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
            #endif
            wallpaperConfig = WidgetWallpaperConfig.load()
            hasWallpaper = WidgetWallpaperStore.hasWallpaper
            loadLiveSnapshot()
            refreshWallpaperPreviews()
        }
        .onChange(of: liveActivityEnabled) { _, next in
            AppSettings.shared.liveActivityEnabled = next
        }
        .onChange(of: selectedStyle) { _, next in
            next.savePreferred()
            syncAndReloadWidgets(reason: "Synced \(next.displayName) style to Home Screen widgets")
        }
        .onChange(of: selectedLockStyle) { _, next in
            next.savePreferred()
            syncAndReloadWidgets(reason: "Synced \(next.displayName) style to Lock Screen widgets")
        }
        .onChange(of: wallpaperConfig) { _, next in
            next.save()
            refreshWallpaperPreviews()
            syncAndReloadWidgets(reason: "Updated transparent idle background")
        }
        .onChange(of: player.isPlaying) { _, _ in
            loadLiveSnapshot()
        }
        .onChange(of: player.shuffleEnabled) { _, _ in
            loadLiveSnapshot()
        }
        .task(id: selectedPhotoItem) {
            guard let item = selectedPhotoItem else { return }
            await importWallpaperScreenshot(from: item)
        }
        .task(id: player.currentSong?.videoId) {
            loadLiveSnapshot()
            await refreshPlayerPreviewArt()
        }
    }

    // MARK: - Sections

    private var liveActivitySection: some View {
        Section {
            Toggle("Custom Playback Live Activity", isOn: $liveActivityEnabled)
                .tint(AppTheme.switchTint)
            if liveActivityEnabled && !systemLiveActivitiesAllowed {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Live Activities are disabled for BitChord in iOS Settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("Open iOS Settings", destination: url)
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Label("Dynamic Island & Live Activity", systemImage: "platter.filled.top.and.arrow.up.iphone")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        } footer: {
            Text("Off by default so iOS uses Apple's built-in Dynamic Island and Lock Screen player. Turn on to show BitChord's custom card with quick Like control.")
                .font(.footnote)
        }
    }

    private var transparentIdleSection: some View {
        Section {
            if hasWallpaper {
                Toggle("Enable when idle", isOn: $wallpaperConfig.isEnabled)
                    .tint(AppTheme.switchTint)

                if wallpaperConfig.isEnabled {
                    VStack(spacing: 12) {
                        widgetPreviewCard("Idle \(wallpaperConfig.defaultRow.displayName) Slot Preview") {
                            WideWidgetView(
                                snapshot: nil,
                                art: nil,
                                style: selectedStyle,
                                canvas: .inline,
                                idleWallpaper: idlePreviewMedium,
                                idleDimOpacity: wallpaperConfig.dimOpacity
                            )
                            .frame(width: 296, height: 140)
                        }
                        .allowsHitTesting(false)
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                }

                HStack {
                    Text("Default row")
                    Spacer()
                    Picker("Default row", selection: $wallpaperConfig.defaultRow) {
                        ForEach(WidgetWallpaperRow.allCases, id: \.self) { row in
                            Text(row.displayName).tag(row)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 210)
                }

                HStack {
                    Text("2×2 column")
                    Spacer()
                    Picker("2×2 column", selection: $wallpaperConfig.defaultColumn) {
                        ForEach(WidgetWallpaperColumn.allCases, id: \.self) { col in
                            Text(col.displayName).tag(col)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 150)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Darkness scrim")
                        Spacer()
                        Text("\(Int((wallpaperConfig.dimOpacity * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $wallpaperConfig.dimOpacity, in: 0...0.45, step: 0.02)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Background blur")
                        Spacer()
                        Text(wallpaperConfig.blurRadius < 0.5 ? "Off" : "\(Int(wallpaperConfig.blurRadius.rounded())) pt")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $wallpaperConfig.blurRadius, in: 0...16, step: 1)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Vertical align nudge")
                        Spacer()
                        Text(String(format: "%+.1f%%", wallpaperConfig.verticalOffsetFraction * 100))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $wallpaperConfig.verticalOffsetFraction, in: -0.05...0.05, step: 0.005)
                }
            }

            PhotosPicker(selection: $selectedPhotoItem, matching: .images, photoLibrary: .shared()) {
                Label(
                    hasWallpaper ? "Replace Home Screen screenshot" : "Upload Home Screen screenshot",
                    systemImage: "photo.on.rectangle.angled"
                )
            }

            if hasWallpaper {
                Button(role: .destructive) {
                    WidgetWallpaperStore.clearWallpaper()
                    hasWallpaper = false
                    idlePreviewSmall = nil
                    idlePreviewMedium = nil
                    syncAndReloadWidgets(reason: "Cleared transparent idle wallpaper")
                } label: {
                    Label("Remove screenshot", systemImage: "trash")
                }
            }
        } header: {
            Label("Transparent Idle Background", systemImage: "rectangle.dashed")
                .textCase(nil)
                .font(.subheadline.weight(.semibold))
        } footer: {
            Text("Long-press your Home Screen until apps jiggle, swipe to an empty page, take a screenshot, and upload it here. Idle widgets automatically blend into your wallpaper using the row and column selected above.")
                .font(.footnote)
        }
    }

    private func refreshWallpaperPreviews() {
        idlePreviewSmall = WidgetWallpaperStore.loadCroppedWallpaper(size: .small, config: wallpaperConfig)
        idlePreviewMedium = WidgetWallpaperStore.loadCroppedWallpaper(size: .medium, config: wallpaperConfig)
    }

    private func importWallpaperScreenshot(from item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                return
            }
            let saved = WidgetWallpaperStore.saveWallpaper(image)
            await MainActor.run {
                selectedPhotoItem = nil
                hasWallpaper = saved
                refreshWallpaperPreviews()
                if saved {
                    syncAndReloadWidgets(reason: "Applied transparent idle wallpaper")
                }
            }
        } catch {
            Self.logger.error("Failed importing transparent idle wallpaper screenshot: \(error.localizedDescription)")
        }
    }

    private var connectionStatusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Widget Data Sync Active")
                        .font(.subheadline.weight(.semibold))
                    Text("App Group: \(SharedConstants.appGroup)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let snap = liveSnapshot {
                        Text("Last synced: \(snap.title) · \(snap.artworkFileName != nil ? "Cover cached" : "Waiting for art")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Ready — start playing any track to sync live cover & controls.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var esignWarningSection: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 6) {
                    Text("App Group container unavailable")
                        .font(.subheadline.weight(.semibold))
                    Text("The signer stripped the App Group entitlement (`\(SharedConstants.appGroup)`), so iOS blocks BitChord from sharing now-playing data with its widget extension.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(SharedConstants.appGroupDiagnostics)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Text("Use **TrollStore**, **AltStore**, or **SideStore** (and keep app extensions enabled when prompted) to preserve widget data sharing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        Link(destination: URL(string: "https://github.com/opa334/TrollStore")!) {
                            Label("TrollStore", systemImage: "arrow.up.right")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                        Text("·").foregroundStyle(.tertiary)
                        Link(destination: URL(string: "https://altstore.io")!) {
                            Label("AltStore", systemImage: "arrow.up.right")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.blue)
                        }
                        Text("·").foregroundStyle(.tertiary)
                        Link(destination: URL(string: "https://sidestore.io")!) {
                            Label("SideStore", systemImage: "arrow.up.right")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.purple)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.vertical, 6)
        }
    }

    // MARK: - Helpers

    private func previewLabel(title: String, detail: String) -> some View {
        VStack(spacing: 2) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.72))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
        }
    }

    private func widgetPreviewCard<Content: View>(_ caption: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 6) {
            content()
                .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
            Text(caption)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func loadLiveSnapshot() {
        let snapshot = NowPlayingSnapshot.load()
        liveSnapshot = snapshot
        liveArt = WidgetArt.load(for: snapshot)
        playerSnapshot = WidgetSnapshotObserver.snapshot(of: player)
    }

    private func refreshPlayerPreviewArt() async {
        guard let song = player.currentSong else {
            playerArt = nil
            return
        }
        if let urlString = song.artworkAt(ArtworkSize.player),
           let url = URL(string: urlString),
           let fetched = await ArtworkImageCache.shared.image(for: url),
           !Task.isCancelled,
           let baked = WidgetArt.make(from: fetched) {
            playerArt = baked
            return
        }
        if !Task.isCancelled {
            playerArt = WidgetArt.load(for: NowPlayingSnapshot.load())
        }
    }

    private func syncAndReloadWidgets(reason: String) {
        selectedStyle.savePreferred()
        selectedLockStyle.savePreferred()
        app.refreshWidgets()
        loadLiveSnapshot()
        refreshNotice = reason
    }
}

/// Interactive 4×1 Music Bar driven live by PlayerController with Dynamic Artwork crossfades, drag-to-seek, and Media output.
private struct LivePillMusicBarPreview: View {
    let style: WidgetStyle
    let fallbackSnapshot: NowPlayingSnapshot
    let fallbackArt: WidgetArt?
    let onOpenOutput: () -> Void

    @Environment(PlayerController.self) private var player
    @State private var cachedArt: WidgetArt?

    var body: some View {
        let liveSnap = WidgetSnapshotObserver.snapshot(of: player) ?? fallbackSnapshot
        let activeArt = (player.currentSong != nil ? (cachedArt ?? WidgetArt.load(for: NowPlayingSnapshot.load())) : nil) ?? fallbackArt
        let hasRealSong = player.currentSong != nil
        let interaction: PillWidgetInteraction? = hasRealSong ? PillWidgetInteraction(
            onTogglePlayPause: { Haptics.shared.play(.select); player.togglePlayPause() },
            onPrevious: { Haptics.shared.play(.select); _ = player.previous() },
            onNext: { Haptics.shared.play(.select); _ = player.next() },
            onToggleLike: {
                Haptics.shared.play(.select)
                _ = player.toggleLike()
            },
            onToggleShuffle: { Haptics.shared.play(.select); player.toggleShuffle() },
            onSeek: { fraction in
                let total = max(player.duration, 0)
                guard total > 0 else { return }
                Haptics.shared.play(.select)
                player.seek(to: fraction * total)
            },
            onOpenOutput: {
                Haptics.shared.play(.select)
                onOpenOutput()
            }
        ) : nil

        VStack(spacing: 6) {
            PillWidgetView(
                snapshot: liveSnap,
                art: activeArt,
                style: style,
                canvas: .inline,
                entryDate: .now,
                interaction: interaction,
                animateTransitions: true
            )
            .frame(width: 296, height: 144)
            .shadow(color: .black.opacity(0.32), radius: 12, y: 6)

            Text(hasRealSong ? "4×1 Music Bar (Interactive)" : "4×1 Music Bar Pill")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
        }
        .task(id: player.currentSong?.videoId) {
            guard let song = player.currentSong else {
                cachedArt = nil
                return
            }
            if let urlString = song.artworkAt(ArtworkSize.player), let url = URL(string: urlString),
               let fetched = await ArtworkImageCache.shared.image(for: url),
               !Task.isCancelled,
               let baked = WidgetArt.make(from: fetched) {
                cachedArt = baked
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled {
                cachedArt = WidgetArt.load(for: NowPlayingSnapshot.load())
            }
        }
    }
}

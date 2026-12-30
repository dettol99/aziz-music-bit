import BitChordCore
import SwiftUI

/// Interactive backdrop theme studio: pick from 5 curated Liquid Silk palettes (Porcelain Rose,
/// Coffee, Ocean Slate, Emerald Mist, Holst) or craft a custom Light + Dark gradient interpolated
/// smoothly across 5 perceptual Oklab stops.
struct BackdropThemeSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    @State private var previewStage: BackdropStage = .home

    private var isArabic: Bool {
        let code = locale.language.languageCode?.identifier ?? LanguageBundle.locale.language.languageCode?.identifier ?? "ar"
        return code.hasPrefix("ar")
    }

    private var lightPickerBinding: Binding<Color> {
        Binding(
            get: { BackdropPalette.color(fromHex: settings.customBackdropLightHex) },
            set: { newColor in
                if let hex = BackdropPalette.hexString(from: newColor) {
                    settings.customBackdropLightHex = hex
                    if settings.backdropThemePreset != .custom {
                        settings.backdropThemePreset = .custom
                    }
                }
            }
        )
    }

    private var darkPickerBinding: Binding<Color> {
        Binding(
            get: { BackdropPalette.color(fromHex: settings.customBackdropDarkHex) },
            set: { newColor in
                if let hex = BackdropPalette.hexString(from: newColor) {
                    settings.customBackdropDarkHex = hex
                    if settings.backdropThemePreset != .custom {
                        settings.backdropThemePreset = .custom
                    }
                }
            }
        )
    }

    var body: some View {
        let activePalette = BackdropPalette.resolve(from: settings)
        let customPalette = BackdropPalette.resolve(
            preset: .custom,
            customLightHex: settings.customBackdropLightHex,
            customDarkHex: settings.customBackdropDarkHex
        )

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    livePreviewCard(palette: activePalette)

                    VStack(alignment: .leading, spacing: 12) {
                        Text(isArabic ? "الثيمات الجاهزة" : "Curated Themes")
                            .font(AppTheme.Typeface.styled(.system(size: 17), .bold))
                            .padding(.horizontal, 4)

                        ForEach(BackdropThemePreset.allCases.filter { $0 != .custom }) { preset in
                            let palette = BackdropPalette.resolve(preset: preset)
                            presetCard(preset: preset, palette: palette, isSelected: settings.backdropThemePreset == preset)
                        }
                    }

                    customDesignerCard(customPalette: customPalette, isSelected: settings.backdropThemePreset == .custom)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .navigationTitle(isArabic ? "ألوان وثيم الخلفية" : "Backdrop Theme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.done) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.large])
    }

    private func livePreviewCard(palette: BackdropPalette) -> some View {
        let stages: [(stage: BackdropStage, title: String)] = [
            (.home, isArabic ? "الرئيسية" : "Home"),
            (.radio, isArabic ? "الراديو" : "Radio"),
            (.explore, isArabic ? "استكشاف" : "Explore"),
            (.libraryLight, isArabic ? "المكتبة" : "Library"),
            (.playlistsFull, isArabic ? "القوائم" : "Playlists")
        ]
        let ink: Color = palette.prefersDarkChrome ? .white : Color.black.opacity(0.85)

        return ZStack(alignment: .bottomLeading) {
            HomeBackdropView(pose: .forStage(previewStage), overridePalette: palette)
                .animation(.spring(duration: 0.65, bounce: 0.0), value: previewStage)
                .animation(.spring(duration: 0.55, bounce: 0.0), value: palette)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    ForEach(Array(stages.enumerated()), id: \.offset) { _, item in
                        let selected = previewStage == item.stage
                        Button {
                            Haptics.shared.play(.select)
                            withAnimation(.spring(duration: 0.62, bounce: 0.0)) {
                                previewStage = item.stage
                            }
                        } label: {
                            Text(item.title)
                                .font(.system(size: 12, weight: selected ? .bold : .medium))
                                .foregroundStyle(selected ? .white : ink.opacity(0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background {
                                    Capsule(style: .continuous)
                                        .fill(selected ? palette.accentColor : Color.white.opacity(palette.prefersDarkChrome ? 0.14 : 0.48))
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(BackdropPalette.title(for: settings.backdropThemePreset, arabic: isArabic))
                        .font(AppTheme.Typeface.styled(.system(size: 18), .bold))
                        .foregroundStyle(ink)
                    Text(isArabic ? "اضغط التبويبات فوق لمعاينة تدرج الخلفية الحية" : "Tap tabs above to preview live gradient stages")
                        .font(.system(size: 12.5))
                        .foregroundStyle(ink.opacity(0.72))
                }
            }
            .padding(16)
        }
        .frame(height: 176)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }

    private func presetCard(preset: BackdropThemePreset, palette: BackdropPalette, isSelected: Bool) -> some View {
        Button {
            Haptics.shared.play(.select)
            withAnimation(.spring(duration: 0.45, bounce: 0.0)) {
                settings.backdropThemePreset = preset
            }
        } label: {
            HStack(spacing: 14) {
                swatchStack(hexes: palette.swatchHexes)
                    .frame(width: 96, height: 52)

                VStack(alignment: .leading, spacing: 3) {
                    Text(BackdropPalette.title(for: preset, arabic: isArabic))
                        .font(AppTheme.Typeface.styled(.system(size: 15.5), .semibold))
                        .foregroundStyle(.primary)
                    Text(BackdropPalette.subtitle(for: preset, arabic: isArabic))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 0)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(isSelected ? palette.accentColor : Color.secondary.opacity(0.38))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(isSelected ? palette.accentColor.opacity(0.85) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.8 : 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("backdropTheme.\(preset.rawValue)")
    }

    private func customDesignerCard(customPalette: BackdropPalette, isSelected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isArabic ? "صمّم لونك بنفسك" : "Custom Color Studio")
                        .font(AppTheme.Typeface.styled(.system(size: 17), .bold))
                    Text(isArabic ? "اختر اللون الفاتح واللون الغامق وسيتم توليد التدرج الحريري تلقائيًا" : "Pick your light and dark colors to generate a 5-stop silk gradient")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    Haptics.shared.play(.select)
                    withAnimation(.spring(duration: 0.45, bounce: 0.0)) {
                        settings.backdropThemePreset = .custom
                    }
                } label: {
                    Text(isSelected ? (isArabic ? "مفعّل" : "Active") : (isArabic ? "تطبيق" : "Apply"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? customPalette.accentColor : Color.primary.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
            }

            // Generated 5-stop Oklab capsule preview strip (mirrors Aziz's palette cards)
            HStack(spacing: -10) {
                ForEach(Array(customPalette.swatchHexes.enumerated()), id: \.offset) { idx, hex in
                    Capsule(style: .continuous)
                        .fill(BackdropPalette.color(fromHex: hex))
                        .frame(height: 36)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
                        )
                        .zIndex(Double(idx))
                }
            }
            .padding(.vertical, 2)

            VStack(spacing: 10) {
                HStack {
                    ColorPicker(
                        isArabic ? "اللون الفاتح (بداية الخلفية)" : "Light Color (Base)",
                        selection: lightPickerBinding,
                        supportsOpacity: false
                    )
                    .font(.system(size: 14.5, weight: .medium))

                    Text(settings.customBackdropLightHex)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack {
                    ColorPicker(
                        isArabic ? "اللون الغامق (عمق التدرج)" : "Dark Color (Depth)",
                        selection: darkPickerBinding,
                        supportsOpacity: false
                    )
                    .font(.system(size: 14.5, weight: .medium))

                    Text(settings.customBackdropDarkHex)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.shared.play(.tap)
                    let oldLight = settings.customBackdropLightHex
                    settings.customBackdropLightHex = settings.customBackdropDarkHex
                    settings.customBackdropDarkHex = oldLight
                    settings.backdropThemePreset = .custom
                } label: {
                    Label(isArabic ? "عكس الفاتح والغامق" : "Swap Light & Dark", systemImage: "arrow.left.arrow.right")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.08), in: Capsule(style: .continuous))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(isSelected ? customPalette.accentColor.opacity(0.85) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.8 : 0.8)
        )
    }

    private func swatchStack(hexes: [String]) -> some View {
        GeometryReader { geo in
            let count = max(hexes.count, 1)
            let pillWidth = geo.size.width * 0.48
            let step = count > 1 ? (geo.size.width - pillWidth) / CGFloat(count - 1) : 0
            ZStack(alignment: .leading) {
                ForEach(Array(hexes.enumerated()), id: \.offset) { idx, hex in
                    Capsule(style: .continuous)
                        .fill(BackdropPalette.color(fromHex: hex))
                        .frame(width: pillWidth, height: geo.size.height)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
                        )
                        .shadow(color: .black.opacity(0.12), radius: 2, x: -1, y: 1)
                        .offset(x: CGFloat(idx) * step)
                }
            }
        }
    }
}
